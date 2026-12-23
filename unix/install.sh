#!/usr/bin/env bash
# ==============================================================================
# Rime-AI-Fluency One-Click Installer for macOS (Squirrel) & Linux (fcitx5 / ibus)
# - Auto-detects Rime user directory on macOS & Linux
# - Backs up existing *.custom.yaml configurations
# - Installs rime-ice, wanxiang-lts-zh-hans.gram, llama.cpp (Metal/Vulkan/CPU),
#   and Qwen3.5-0.8B-Q4_K_M.gguf (with hf-mirror fallback)
# - Registers launchd (macOS) or systemd --user (Linux) lazy 0-VRAM daemon
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

SKIP_MODEL=0
SKIP_GRAM=0
NO_SERVICE=0
RIME_USER_DIR="${RIME_USER_DIR:-}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-model) SKIP_MODEL=1; shift ;;
    --skip-gram)  SKIP_GRAM=1; shift ;;
    --no-service) NO_SERVICE=1; shift ;;
    --rime-dir)   RIME_USER_DIR="$2"; shift 2 ;;
    *) echo "Unknown option: $1"; exit 1 ;;
  esac
done

OS_NAME="$(uname -s)"
ARCH_NAME="$(uname -m)"

echo "==> Detecting Rime user directory ($OS_NAME / $ARCH_NAME)..."
if [[ -z "$RIME_USER_DIR" ]]; then
  if [[ "$OS_NAME" == "Darwin" ]]; then
    RIME_USER_DIR="$HOME/Library/Rime"
  else
    if [[ -d "$HOME/.local/share/fcitx5/rime" ]] || command -v fcitx5 >/dev/null 2>&1; then
      RIME_USER_DIR="$HOME/.local/share/fcitx5/rime"
    elif [[ -d "$HOME/.config/ibus/rime" ]] || command -v ibus >/dev/null 2>&1; then
      RIME_USER_DIR="$HOME/.config/ibus/rime"
    else
      RIME_USER_DIR="$HOME/.local/share/fcitx5/rime"
    fi
  fi
fi
mkdir -p "$RIME_USER_DIR/lua"
echo "  RimeUserDir: $RIME_USER_DIR"

# Locate source data & ai_engine directories (works from both Weasel repo and standalone rime-ai-fluency zip)
if [[ -d "$REPO_ROOT/output/data" ]]; then
  SRC_RIME_DIR="$REPO_ROOT/output/data"
  SRC_AI_DIR="$REPO_ROOT/output/ai_engine"
else
  SRC_RIME_DIR="$REPO_ROOT/rime"
  SRC_AI_DIR="$REPO_ROOT/ai_engine"
fi

# 1. Backup existing custom configs
TS="$(date +%Y%m%d_%H%M%S)"
BACKUP_DIR="$RIME_USER_DIR/backup_rime_ai_$TS"
for f in default.custom.yaml rime_ice.custom.yaml rime_ice_fluency.schema.yaml lua/ai_assistant.lua lua/ai_fluency_processor.lua; do
  if [[ -f "$RIME_USER_DIR/$f" ]]; then
    mkdir -p "$(dirname "$BACKUP_DIR/$f")"
    cp -f "$RIME_USER_DIR/$f" "$BACKUP_DIR/$f"
  fi
done

# 2. Install rime-ice if missing
if [[ ! -f "$RIME_USER_DIR/rime_ice.schema.yaml" ]]; then
  echo "==> Installing iDvel/rime-ice..."
  TMP_ZIP="$(mktemp -t rime_ice_XXXXXX.zip)"
  TMP_DIR="$(mktemp -d -t rime_ice_ext_XXXXXX)"
  curl -L --fail --retry 3 -o "$TMP_ZIP" "https://github.com/iDvel/rime-ice/archive/refs/heads/main.zip"
  unzip -q "$TMP_ZIP" -d "$TMP_DIR"
  cp -Rf "$TMP_DIR/rime-ice-main/"* "$RIME_USER_DIR/"
  rm -rf "$TMP_ZIP" "$TMP_DIR"
else
  echo "  [Skip] rime-ice already installed."
fi

# 3. Download wanxiang LTS grammar model
if [[ "$SKIP_GRAM" -eq 0 && ! -f "$RIME_USER_DIR/wanxiang-lts-zh-hans.gram" ]]; then
  echo "==> Downloading wanxiang-lts-zh-hans.gram (~366 MB)..."
  curl -L --fail --retry 3 -C - -o "$RIME_USER_DIR/wanxiang-lts-zh-hans.gram" \
    "https://github.com/amzxyz/rime-wanxiang-data/releases/download/LTS/wanxiang-lts-zh-hans.gram"
fi

# 4. Copy Rime schemas, Lua plugins, and AI engine
echo "==> Deploying Rime fluency schemas, cross-platform Lua plugins, and POSIX FIFO AI engine..."
cp -f "$SRC_RIME_DIR/default.custom.yaml" "$RIME_USER_DIR/"
cp -f "$SRC_RIME_DIR/rime_ice.custom.yaml" "$RIME_USER_DIR/"
cp -f "$SRC_RIME_DIR/rime_ice_fluency.schema.yaml" "$RIME_USER_DIR/"
cp -f "$SRC_RIME_DIR/lua/ai_assistant.lua" "$RIME_USER_DIR/lua/"
cp -f "$SRC_RIME_DIR/lua/ai_fluency_processor.lua" "$RIME_USER_DIR/lua/"

if [[ "$OS_NAME" == "Darwin" && ! -f "$RIME_USER_DIR/squirrel.custom.yaml" ]]; then
  cat > "$RIME_USER_DIR/squirrel.custom.yaml" <<'EOF'
patch:
  style/color_scheme: wechat_dark
  style/color_scheme_dark: wechat_dark
  style/horizontal: true
  style/corner_radius: 10
  style/hilited_corner_radius: 7
  style/font_point: 14
  preset_color_schemes/wechat_dark:
    name: "微信深色／WeChat Dark"
    back_color: 0x252526
    border_color: 0x3A3A3C
    text_color: 0xCCCCCC
    hilited_text_color: 0xFFFFFF
    hilited_back_color: 0x333337
    candidate_text_color: 0xE8E8E8
    label_color: 0x8E8E93
    comment_text_color: 0x8E8E93
    hilited_candidate_text_color: 0xFFFFFF
    hilited_candidate_back_color: 0x60C107
  app_options:
    com.apple.Terminal: {ascii_mode: true}
    com.googlecode.iterm2: {ascii_mode: true}
    net.kovidgoyal.kitty: {ascii_mode: true}
    com.github.wez.wezterm: {ascii_mode: true}
    com.mitchellh.ghostty: {ascii_mode: true}
EOF
fi

TARGET_AI_DIR="$RIME_USER_DIR/ai_engine"
mkdir -p "$TARGET_AI_DIR/models" "$TARGET_AI_DIR/llama" "$TARGET_AI_DIR/sft" "$TARGET_AI_DIR/sft_dataset"
cp -f "$SRC_AI_DIR/rime_ai_bridge.py" "$TARGET_AI_DIR/"
cp -f "$SRC_AI_DIR/concept_extractor.py" "$TARGET_AI_DIR/"
cp -Rf "$SRC_AI_DIR/sft/"* "$TARGET_AI_DIR/sft/"
if [[ ! -f "$TARGET_AI_DIR/config.json" ]]; then
  if [[ -f "$SRC_AI_DIR/config.json" ]]; then
    cp -f "$SRC_AI_DIR/config.json" "$TARGET_AI_DIR/config.json"
  elif [[ -f "$SRC_AI_DIR/defaults/config.json" ]]; then
    cp -f "$SRC_AI_DIR/defaults/config.json" "$TARGET_AI_DIR/config.json"
  fi
fi

cat > "$TARGET_AI_DIR/start_ai.sh" <<'EOF'
#!/usr/bin/env bash
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
rm -f "$DIR/.stop_bridge"
nohup python3 "$DIR/rime_ai_bridge.py" --lazy >/dev/null 2>&1 &
echo "Rime-AI-Fluency POSIX FIFO daemon started (0 MB idle memory, wakes on '' trigger)."
EOF

cat > "$TARGET_AI_DIR/stop_ai.sh" <<'EOF'
#!/usr/bin/env bash
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
echo "1" > "$DIR/.stop_bridge"
pkill -f "rime_ai_bridge.py" >/dev/null 2>&1 || true
echo "Rime-AI-Fluency daemon stopped."
EOF
chmod +x "$TARGET_AI_DIR/start_ai.sh" "$TARGET_AI_DIR/stop_ai.sh"

# 5. Install llama-server + Qwen3.5-0.8B-Q4_K_M.gguf
if [[ "$SKIP_MODEL" -eq 0 ]]; then
  if ! command -v llama-server >/dev/null 2>&1 && [[ -z "$(find "$TARGET_AI_DIR/llama" -name "llama-server" -type f 2>/dev/null)" ]]; then
    echo "==> Downloading prebuilt llama.cpp for $OS_NAME ($ARCH_NAME)..."
    if [[ "$OS_NAME" == "Darwin" ]] && command -v brew >/dev/null 2>&1 && [[ "${USE_BREW_LLAMA:-0}" == "1" ]]; then
      brew install llama.cpp
    else
      ASSET_PAT=""
      if [[ "$OS_NAME" == "Darwin" ]]; then
        if [[ "$ARCH_NAME" == "arm64" ]]; then
          ASSET_PAT="bin-macos-arm64"
        else
          ASSET_PAT="bin-macos-x64"
        fi
      else
        ASSET_PAT="bin-ubuntu-vulkan-x64"
      fi
      DL_URL="$(python3 -c "
import json, urllib.request
req = urllib.request.Request('https://api.github.com/repos/ggml-org/llama.cpp/releases/latest', headers={'User-Agent': 'Rime-AI'})
assets = json.loads(urllib.request.urlopen(req).read().decode())['assets']
pat = '$ASSET_PAT'
matches = [a['browser_download_url'] for a in assets if pat in a['name']]
if not matches and 'vulkan' in pat:
    matches = [a['browser_download_url'] for a in assets if 'bin-ubuntu-x64' in a['name']]
print(matches[0] if matches else '')
")"
      if [[ -n "$DL_URL" ]]; then
        TMP_ARC="$(mktemp -t llama_bin_XXXXXX)"
        curl -L --fail --retry 3 -o "$TMP_ARC" "$DL_URL"
        if [[ "$DL_URL" == *.tar.gz || "$DL_URL" == *.tgz ]]; then
          tar -xzf "$TMP_ARC" -C "$TARGET_AI_DIR/llama"
        else
          unzip -oq "$TMP_ARC" -d "$TARGET_AI_DIR/llama"
        fi
        find "$TARGET_AI_DIR/llama" -name "llama-*" -type f -exec chmod +x {} +
        rm -f "$TMP_ARC"
      else
        echo "  [Warn] Prebuilt llama.cpp archive not matched; install via 'brew install llama.cpp' or your distro package manager."
      fi
    fi
  fi

  MODEL_FILE="$TARGET_AI_DIR/models/Qwen3.5-0.8B-Q4_K_M.gguf"
  if [[ ! -f "$MODEL_FILE" ]]; then
    echo "==> Downloading Qwen3.5-0.8B-Q4_K_M.gguf (~508 MB)..."
    HF_BASE="${HF_ENDPOINT:-https://huggingface.co}"
    if ! curl -L --fail --retry 2 -C - -o "$MODEL_FILE" "$HF_BASE/unsloth/Qwen3.5-0.8B-GGUF/resolve/main/Qwen3.5-0.8B-Q4_K_M.gguf"; then
      echo "  -> Retrying via hf-mirror.com..."
      curl -L --fail --retry 3 -C - -o "$MODEL_FILE" "https://hf-mirror.com/unsloth/Qwen3.5-0.8B-GGUF/resolve/main/Qwen3.5-0.8B-Q4_K_M.gguf"
    fi
  fi
fi

# 6. Register background login service (launchd on macOS / systemd --user on Linux)
if [[ "$NO_SERVICE" -eq 0 ]]; then
  PY3_BIN="$(command -v python3)"
  if [[ "$OS_NAME" == "Darwin" ]]; then
    PLIST="$HOME/Library/LaunchAgents/com.rime.ai.fluency.plist"
    mkdir -p "$HOME/Library/LaunchAgents"
    cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>com.rime.ai.fluency</string>
  <key>ProgramArguments</key>
  <array>
    <string>$PY3_BIN</string>
    <string>$TARGET_AI_DIR/rime_ai_bridge.py</string>
    <string>--lazy</string>
  </array>
  <key>WorkingDirectory</key>
  <string>$TARGET_AI_DIR</string>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
</dict>
</plist>
EOF
    launchctl unload "$PLIST" >/dev/null 2>&1 || true
    launchctl load "$PLIST"
    echo "  Registered macOS LaunchAgent: $PLIST"
  elif command -v systemctl >/dev/null 2>&1; then
    SVC_DIR="$HOME/.config/systemd/user"
    mkdir -p "$SVC_DIR"
    cat > "$SVC_DIR/rime-ai-fluency.service" <<EOF
[Unit]
Description=Rime-AI-Fluency POSIX FIFO Daemon (0 MB idle VRAM)
After=default.target

[Service]
Type=simple
WorkingDirectory=$TARGET_AI_DIR
ExecStart=$PY3_BIN $TARGET_AI_DIR/rime_ai_bridge.py --lazy
Restart=on-failure

[Install]
WantedBy=default.target
EOF
    systemctl --user daemon-reload >/dev/null 2>&1 || true
    systemctl --user enable --now rime-ai-fluency.service >/dev/null 2>&1 || "$TARGET_AI_DIR/start_ai.sh"
    echo "  Registered systemd user service: rime-ai-fluency.service"
  else
    "$TARGET_AI_DIR/start_ai.sh"
  fi
fi

# 7. Trigger Rime redeploy
echo "==> Triggering Rime deployment..."
if [[ "$OS_NAME" == "Darwin" && -x "/Library/Input Methods/Squirrel.app/Contents/MacOS/Squirrel" ]]; then
  "/Library/Input Methods/Squirrel.app/Contents/MacOS/Squirrel" --reload || true
elif command -v rime_deployer >/dev/null 2>&1; then
  rime_deployer --build "$RIME_USER_DIR" >/dev/null 2>&1 || true
  command -v fcitx5-remote >/dev/null 2>&1 && fcitx5-remote -r || true
  command -v ibus >/dev/null 2>&1 && ibus restart >/dev/null 2>&1 || true
fi

echo "[DONE] Rime-AI-Fluency installed on $OS_NAME! Type pinyin + '' for AI correction, ''fy to translate, ''sh for shell commands, or ''ai for Q&A."
