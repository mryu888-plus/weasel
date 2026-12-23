#!/usr/bin/env bash
# One-click Personal LoRA SFT + Q4_K_M GGUF Export for macOS (Apple Silicon MPS) & Linux (CUDA)
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$DIR"

if [[ ! -x ".venv/bin/python" ]]; then
  echo "[1/3] Creating isolated Python venv for SFT training..."
  python3 -m venv ".venv"
  echo "[2/3] Installing PyTorch + PEFT + TRL + GGUF dependencies..."
  ".venv/bin/python" -m pip install --upgrade pip
  ".venv/bin/pip" install torch "transformers>=4.51.0" peft trl datasets accelerate sentencepiece protobuf gguf
fi

echo "[3/3] Building personal IME dataset and running LoRA SFT + GGUF Q4_K_M export..."
".venv/bin/python" "$DIR/train_sft.py" "$@"
