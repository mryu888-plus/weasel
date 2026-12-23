# -*- coding: utf-8 -*-
"""
Cross-Platform Periodic / One-Click LoRA SFT + GGUF Q4_K_M Export & Hot-Swap for Qwen/Qwen3.5-0.8B.
Supports Windows/Linux NVIDIA CUDA GPUs and macOS Apple Silicon (MPS), exports Q4_K_M GGUF via
local llama-quantize, and atomically upgrades Rime's model.
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
import time
import urllib.request

IS_WINDOWS = sys.platform == "win32"
SFT_DIR = os.path.dirname(os.path.abspath(__file__))
AI_DIR = os.path.dirname(SFT_DIR)
DATA_DIR = os.path.join(AI_DIR, "sft_dataset")
WORK_DIR = os.path.join(SFT_DIR, "work")
MODELS_DIR = os.path.join(AI_DIR, "models")
STATE_FILE = os.path.join(DATA_DIR, "last_train_state.json")
CONVERT_SCRIPT = os.path.join(SFT_DIR, "convert_hf_to_gguf.py")
BASE_HF_ID = "Qwen/Qwen3.5-0.8B"
OUT_GGUF = os.path.join(MODELS_DIR, "Qwen3.5-0.8B-personal-Q4_K_M.gguf")

from build_dataset import build_dataset  # noqa: E402


def check_gpu_idle(max_util: int = 20, min_free_mib: int = 4000) -> bool:
    if sys.platform == "darwin":
        return True
    try:
        out = subprocess.check_output(
            ["nvidia-smi", "--query-gpu=utilization.gpu,memory.free", "--format=csv,noheader,nounits"],
            text=True,
            timeout=5,
        ).strip()
        util_str, free_str = [x.strip() for x in out.splitlines()[0].split(",")]
        util, free_mib = int(util_str), int(free_str)
        print(f"[GPU Check] util={util}%, free={free_mib} MiB")
        return util <= max_util and free_mib >= min_free_mib
    except Exception as e:
        print(f"[GPU Check] failed: {e}")
        return False


def find_quantize_exe() -> str:
    names = {"llama-quantize.exe"} if IS_WINDOWS else {"llama-quantize"}
    for root, _, files in os.walk(os.path.join(AI_DIR, "llama")):
        for f in files:
            if f.lower() in names:
                return os.path.join(root, f)
    if not IS_WINDOWS:
        for cand in (shutil.which("llama-quantize"), "/opt/homebrew/bin/llama-quantize", "/usr/local/bin/llama-quantize"):
            if cand and os.path.exists(cand):
                return cand
    raise FileNotFoundError("llama-quantize not found in ai_engine/llama or PATH")


def ensure_convert_script() -> str:
    if os.path.exists(CONVERT_SCRIPT) and os.path.getsize(CONVERT_SCRIPT) > 50_000:
        return CONVERT_SCRIPT
    for ref in ("b13642", "master"):
        url = f"https://raw.githubusercontent.com/ggml-org/llama.cpp/{ref}/convert_hf_to_gguf.py"
        try:
            print(f"Downloading {url} ...")
            urllib.request.urlretrieve(url, CONVERT_SCRIPT)
            if os.path.getsize(CONVERT_SCRIPT) > 50_000:
                return CONVERT_SCRIPT
        except Exception as e:
            print(f"Fallback from {ref}: {e}")
    raise RuntimeError("Failed to download convert_hf_to_gguf.py from llama.cpp")


def load_last_state() -> dict:
    if os.path.exists(STATE_FILE):
        try:
            with open(STATE_FILE, "r", encoding="utf-8") as f:
                return json.load(f)
        except Exception:
            pass
    return {"trained_raw_count": 0}


def save_state(raw_count: int, exported: int) -> None:
    os.makedirs(DATA_DIR, exist_ok=True)
    with open(STATE_FILE, "w", encoding="utf-8") as f:
        json.dump(
            {
                "trained_raw_count": raw_count,
                "exported_samples": exported,
                "updated_at": time.strftime("%Y-%m-%d %H:%M:%S"),
            },
            f,
            indent=2,
        )


def run_lora_training(train_jsonl: str, merged_dir: str, epochs: int = 3) -> None:
    import torch
    from datasets import load_dataset
    from peft import LoraConfig, get_peft_model
    from transformers import AutoModelForCausalLM, AutoTokenizer
    from trl import SFTConfig, SFTTrainer

    use_cuda = torch.cuda.is_available()
    use_mps = (not use_cuda) and hasattr(torch.backends, "mps") and torch.backends.mps.is_available()
    dev = "cuda:0" if use_cuda else ("mps" if use_mps else "cpu")
    dtype = torch.bfloat16 if use_cuda else (torch.float16 if use_mps else torch.float32)

    print(f"Loading base model {BASE_HF_ID} on {dev} ({dtype})...")
    tokenizer = AutoTokenizer.from_pretrained(BASE_HF_ID, trust_remote_code=True)
    if tokenizer.pad_token is None:
        tokenizer.pad_token = tokenizer.eos_token

    model = AutoModelForCausalLM.from_pretrained(
        BASE_HF_ID,
        torch_dtype=dtype,
        device_map=dev,
        trust_remote_code=True,
    )

    lora_cfg = LoraConfig(
        r=16,
        lora_alpha=32,
        lora_dropout=0.05,
        bias="none",
        task_type="CAUSAL_LM",
        target_modules=["q_proj", "k_proj", "v_proj", "o_proj", "gate_proj", "up_proj", "down_proj"],
    )
    model = get_peft_model(model, lora_cfg)
    model.print_trainable_parameters()

    ds = load_dataset("json", data_files=train_jsonl, split="train")

    def format_row(example):
        text = tokenizer.apply_chat_template(
            example["messages"],
            tokenize=False,
            add_generation_prompt=False,
            enable_thinking=False,
        )
        return {"text": text}

    ds = ds.map(format_row)

    out_ckpt = os.path.join(WORK_DIR, "checkpoints")
    sft_args = SFTConfig(
        output_dir=out_ckpt,
        dataset_text_field="text",
        max_length=256,
        num_train_epochs=epochs,
        per_device_train_batch_size=4,
        gradient_accumulation_steps=4,
        learning_rate=2e-4,
        warmup_ratio=0.08,
        lr_scheduler_type="cosine",
        bf16=use_cuda,
        fp16=use_mps,
        logging_steps=5,
        save_strategy="no",
        report_to="none",
    )

    trainer = SFTTrainer(
        model=model,
        args=sft_args,
        train_dataset=ds,
        processing_class=tokenizer,
    )
    trainer.train()

    print("Merging LoRA weights into base model...")
    merged = model.merge_and_unload()
    if os.path.exists(merged_dir):
        shutil.rmtree(merged_dir)
    os.makedirs(merged_dir, exist_ok=True)
    merged.save_pretrained(merged_dir, safe_serialization=True)
    tokenizer.save_pretrained(merged_dir)

    del trainer, merged, model
    if use_cuda:
        torch.cuda.empty_cache()


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--auto", action="store_true", help="Scheduled background mode: checks sample threshold & GPU idle")
    parser.add_argument("--min-new-samples", type=int, default=40, help="Minimum new raw events required in --auto mode")
    parser.add_argument("--epochs", type=int, default=3)
    args = parser.parse_args()

    stats = build_dataset()
    state = load_last_state()
    new_raw = stats["total_raw"] - state.get("trained_raw_count", 0)

    if stats["exported"] < 8:
        print(f"Only {stats['exported']} unique samples collected so far (need >= 8 to train meaningfully). Keep typing normally!")
        return

    if args.auto:
        if new_raw < args.min_new_samples:
            print(f"[Auto SFT] Only {new_raw} new events (< {args.min_new_samples}); skipping.")
            return
        if not check_gpu_idle():
            print("[Auto SFT] GPU is currently busy with other tasks; postponing SFT.")
            return

    os.makedirs(WORK_DIR, exist_ok=True)
    os.makedirs(MODELS_DIR, exist_ok=True)
    merged_dir = os.path.join(WORK_DIR, "merged_hf")
    f16_gguf = os.path.join(WORK_DIR, "qwen35-0.8b-merged-f16.gguf")
    tmp_q4_gguf = os.path.join(WORK_DIR, "qwen35-0.8b-personal-Q4_K_M.gguf")

    if IS_WINDOWS:
        subprocess.run(["taskkill", "/F", "/IM", "llama-server.exe"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    else:
        subprocess.run(["pkill", "-f", "llama-server"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    time.sleep(0.5)

    try:
        run_lora_training(stats["output"], merged_dir, epochs=args.epochs)
        conv = ensure_convert_script()
        print("Converting merged HF model to FP16 GGUF...")
        subprocess.check_call([sys.executable, conv, merged_dir, "--outfile", f16_gguf, "--outtype", "f16"])

        quant_exe = find_quantize_exe()
        print("Quantizing to Q4_K_M GGUF...")
        subprocess.check_call([quant_exe, f16_gguf, tmp_q4_gguf, "Q4_K_M"])

        if os.path.exists(OUT_GGUF):
            shutil.copy2(OUT_GGUF, OUT_GGUF + ".bak")
        shutil.move(tmp_q4_gguf, OUT_GGUF)
        save_state(stats["total_raw"], stats["exported"])
        print(f"SUCCESS! Personalized model active at: {OUT_GGUF}")
    finally:
        for p in (f16_gguf, tmp_q4_gguf):
            if os.path.exists(p):
                os.remove(p)
        if os.path.exists(merged_dir):
            shutil.rmtree(merged_dir, ignore_errors=True)


if __name__ == "__main__":
    main()
