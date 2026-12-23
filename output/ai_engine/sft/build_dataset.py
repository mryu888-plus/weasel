# -*- coding: utf-8 -*-
"""
Builds deduplicated, zero-skew ChatML SFT dataset from Rime raw_events.jsonl.
Reuses build_messages() directly from rime_ai_bridge.py so train & inference prompts match 100%.
"""
import json
import os
import sys
from collections import Counter

SFT_DIR = os.path.dirname(os.path.abspath(__file__))
AI_DIR = os.path.dirname(SFT_DIR)
DATA_DIR = os.path.join(AI_DIR, "sft_dataset")
RAW_LOG = os.path.join(DATA_DIR, "raw_events.jsonl")
OUT_JSONL = os.path.join(DATA_DIR, "train_chatml.jsonl")

sys.path.insert(0, AI_DIR)
import rime_ai_bridge as bridge  # noqa: E402


def build_dataset() -> dict:
    os.makedirs(DATA_DIR, exist_ok=True)
    if not os.path.exists(RAW_LOG):
        print(f"No raw events yet at {RAW_LOG}")
        return {"total_raw": 0, "exported": 0, "output": OUT_JSONL}

    dedup = {}
    anchors = {}
    raw_count = 0

    with open(RAW_LOG, "r", encoding="utf-8", errors="ignore") as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                rec = json.loads(line)
            except Exception:
                continue
            raw_count += 1
            ev = rec.get("event", "")
            mode = rec.get("mode", "@")
            raw = (rec.get("raw") or "").strip()
            draft = (rec.get("draft") or "").strip()
            target = (rec.get("target") or "").strip()
            if len(raw) < 4 or len(target) < 2:
                continue

            key = (mode, raw.lower())
            if ev == "fluency_anchor":
                anchors[key] = rec
            else:
                # Newer personal correction / accepted choice overrides older entry
                dedup[key] = rec

    # Cap anchors at ~25% of personal correction count to prevent catastrophic forgetting
    max_anchors = max(10, len(dedup) // 3)
    selected_records = list(dedup.values())
    for k, rec in list(anchors.items())[-max_anchors:]:
        if k not in dedup:
            selected_records.append(rec)

    counts = Counter()
    exported = 0
    with open(OUT_JSONL, "w", encoding="utf-8") as out:
        for rec in selected_records:
            mode = rec.get("mode", "@")
            raw = rec["raw"]
            draft = rec.get("draft", "")
            target = rec["target"]

            msgs = bridge.build_messages(mode, raw, draft)
            # Keep system + final user query + ground-truth assistant target for clean LoRA SFT
            sft_msgs = [msgs[0], msgs[-1], {"role": "assistant", "content": target}]
            out.write(json.dumps({"messages": sft_msgs, "event": rec.get("event", "")}, ensure_ascii=False) + "\n")
            counts[rec.get("event", "unknown")] += 1
            exported += 1

    stats = {"total_raw": raw_count, "exported": exported, "by_event": dict(counts), "output": OUT_JSONL}
    print(json.dumps(stats, ensure_ascii=False, indent=2))
    return stats


if __name__ == "__main__":
    build_dataset()
