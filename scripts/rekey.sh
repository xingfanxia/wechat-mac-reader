#!/bin/bash
# Re-extract keys after WeChat restart/update
# Run this when chatlog-bot reports decryption failures
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
KEYS_FILE="$REPO_DIR/wechat_keys.json"
LLDB_PYTHON=$(lldb -P 2>/dev/null)

echo "[*] Re-extracting WeChat database keys..."

if ! pgrep -x WeChat > /dev/null; then
    echo "[✗] WeChat is not running. Open WeChat and log in first."
    exit 1
fi

cd "$REPO_DIR/lib/wechat-db-decrypt-macos"
PYTHONPATH="$LLDB_PYTHON" /usr/bin/python3 find_key_memscan.py

if [[ -f "wechat_keys.json" ]]; then
    mv wechat_keys.json "$KEYS_FILE"
    echo "[✓] Keys extracted"
else
    echo "[✗] Key extraction failed"
    exit 1
fi

cd "$REPO_DIR"
python3 "$REPO_DIR/scripts/generate-config.py" "$KEYS_FILE" "$REPO_DIR/data/config.yaml"

# Restart service if running
if launchctl list 2>/dev/null | grep -q chatlog; then
    PLIST="$HOME/Library/LaunchAgents/com.chatlog-bot.plist"
    launchctl unload "$PLIST" 2>/dev/null
    launchctl load "$PLIST"
    echo "[✓] chatlog-bot service restarted"
else
    echo "[!] No launchd service found. Start manually: chatlog server"
fi

echo "[✓] Done. Keys re-extracted and config regenerated."
