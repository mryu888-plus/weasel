#!/usr/bin/env bash
# Uninstaller for Rime-AI-Fluency on macOS & Linux
set -euo pipefail

OS_NAME="$(uname -s)"
RIME_USER_DIR="${RIME_USER_DIR:-}"
if [[ -z "$RIME_USER_DIR" ]]; then
  if [[ "$OS_NAME" == "Darwin" ]]; then
    RIME_USER_DIR="$HOME/Library/Rime"
  elif [[ -d "$HOME/.local/share/fcitx5/rime" ]]; then
    RIME_USER_DIR="$HOME/.local/share/fcitx5/rime"
  else
    RIME_USER_DIR="$HOME/.config/ibus/rime"
  fi
fi

if [[ "$OS_NAME" == "Darwin" ]]; then
  PLIST="$HOME/Library/LaunchAgents/com.rime.ai.fluency.plist"
  if [[ -f "$PLIST" ]]; then
    launchctl unload "$PLIST" >/dev/null 2>&1 || true
    rm -f "$PLIST"
  fi
elif command -v systemctl >/dev/null 2>&1; then
  systemctl --user disable --now rime-ai-fluency.service >/dev/null 2>&1 || true
  rm -f "$HOME/.config/systemd/user/rime-ai-fluency.service"
fi

if [[ -x "$RIME_USER_DIR/ai_engine/stop_ai.sh" ]]; then
  "$RIME_USER_DIR/ai_engine/stop_ai.sh" || true
fi

rm -f "$RIME_USER_DIR/rime_ice_fluency.schema.yaml" \
      "$RIME_USER_DIR/lua/ai_assistant.lua" \
      "$RIME_USER_DIR/lua/ai_fluency_processor.lua"

LATEST_BAK="$(ls -1dt "$RIME_USER_DIR"/backup_rime_ai_* 2>/dev/null | head -n 1 || true)"
if [[ -n "$LATEST_BAK" && "${1:-}" == "--restore-backup" ]]; then
  cp -Rf "$LATEST_BAK/"* "$RIME_USER_DIR/"
  echo "Restored backup from $LATEST_BAK"
fi

if [[ "$OS_NAME" == "Darwin" && -x "/Library/Input Methods/Squirrel.app/Contents/MacOS/Squirrel" ]]; then
  "/Library/Input Methods/Squirrel.app/Contents/MacOS/Squirrel" --reload || true
elif command -v fcitx5-remote >/dev/null 2>&1; then
  fcitx5-remote -r || true
fi

echo "[DONE] Rime-AI-Fluency uninstalled from $RIME_USER_DIR."
