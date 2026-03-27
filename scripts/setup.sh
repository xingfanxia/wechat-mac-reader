#!/bin/bash
# wechat-mac-reader: Full setup script
# Installs dependencies, extracts keys, generates config, starts server
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DATA_DIR="$REPO_DIR/data"
KEYS_FILE="$REPO_DIR/wechat_keys.json"

GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m'

info() { echo -e "${GREEN}[✓]${NC} $1"; }
warn() { echo -e "${YELLOW}[!]${NC} $1"; }
err()  { echo -e "${RED}[✗]${NC} $1"; }

echo "╔══════════════════════════════════════════════════╗"
echo "║       wechat-mac-reader — Setup                  ║"
echo "╚══════════════════════════════════════════════════╝"
echo ""

# Step 1: Check prerequisites
echo "Step 1: Checking prerequisites..."

if [[ "$(uname -m)" != "arm64" ]]; then
    err "This tool only supports macOS arm64 (Apple Silicon)"
    exit 1
fi
info "macOS arm64 detected"

SIP_STATUS=$(csrutil status 2>&1)
if echo "$SIP_STATUS" | grep -q "disabled"; then
    info "SIP is disabled"
else
    err "SIP is enabled. Disable it first:"
    echo "  1. Shut down Mac"
    echo "  2. Hold power button → Recovery Mode"
    echo "  3. Terminal → csrutil disable"
    echo "  4. Restart"
    exit 1
fi

if ! pgrep -x WeChat > /dev/null; then
    err "WeChat is not running. Open WeChat and log in first."
    exit 1
fi
WECHAT_VER=$(defaults read /Applications/WeChat.app/Contents/Info.plist CFBundleShortVersionString 2>/dev/null || echo "unknown")
info "WeChat $WECHAT_VER is running (PID $(pgrep -x WeChat | head -1))"

if ! command -v sqlcipher &>/dev/null; then
    warn "sqlcipher not found. Installing..."
    brew install sqlcipher
fi
info "sqlcipher: $(sqlcipher --version 2>&1 | head -1)"

if ! command -v go &>/dev/null; then
    err "Go is not installed. Install it: brew install go"
    exit 1
fi
info "Go: $(go version)"

LLDB_PYTHON=$(lldb -P 2>/dev/null || echo "")
if [[ -z "$LLDB_PYTHON" ]]; then
    err "lldb not found. Install Xcode Command Line Tools: xcode-select --install"
    exit 1
fi
info "lldb Python path: $LLDB_PYTHON"

echo ""

# Step 2: Clone key extraction tool
echo "Step 2: Setting up key extraction..."

if [[ ! -f "$REPO_DIR/lib/wechat-db-decrypt-macos/find_key_memscan.py" ]]; then
    mkdir -p "$REPO_DIR/lib"
    git clone https://github.com/Thearas/wechat-db-decrypt-macos.git "$REPO_DIR/lib/wechat-db-decrypt-macos" 2>/dev/null
    info "Cloned wechat-db-decrypt-macos"
else
    info "wechat-db-decrypt-macos already present"
fi

echo ""

# Step 3: Build chatlog-bot
echo "Step 3: Building chatlog-bot..."

if ! command -v chatlog &>/dev/null || ! chatlog version 2>&1 | grep -q "v0.0"; then
    TMPDIR=$(mktemp -d)
    git clone https://github.com/TE0dollary/chatlog-bot.git "$TMPDIR/chatlog-bot" 2>/dev/null
    cd "$TMPDIR/chatlog-bot" && go build -o chatlog-bot . 2>&1
    mkdir -p "$HOME/go/bin"
    cp chatlog-bot "$HOME/go/bin/chatlog"
    rm -rf "$TMPDIR"
    cd "$REPO_DIR"
    info "chatlog-bot built and installed to ~/go/bin/chatlog"
else
    info "chatlog-bot already installed: $(chatlog version 2>&1 | grep -o 'v[0-9.]*')"
fi

echo ""

# Step 4: Extract keys
echo "Step 4: Extracting WeChat database keys..."
echo "  This requires sudo (memory scanning needs elevated privileges)"

cd "$REPO_DIR/lib/wechat-db-decrypt-macos"
PYTHONPATH="$LLDB_PYTHON" /usr/bin/python3 find_key_memscan.py

if [[ -f "wechat_keys.json" ]]; then
    mv wechat_keys.json "$KEYS_FILE"
    KEY_COUNT=$(python3 -c "import json; d=json.load(open('$KEYS_FILE')); print(sum(1 for v in d.values() if isinstance(v, str)))")
    info "Extracted $KEY_COUNT keys → $KEYS_FILE"
else
    err "Key extraction failed. Check that WeChat is running and SIP is disabled."
    exit 1
fi
cd "$REPO_DIR"

echo ""

# Step 5: Generate chatlog-bot config
echo "Step 5: Generating chatlog-bot config..."

python3 "$REPO_DIR/scripts/generate-config.py" "$KEYS_FILE" "$DATA_DIR/config.yaml"
info "Config written to $DATA_DIR/config.yaml"

echo ""

# Step 6: Test server
echo "Step 6: Testing chatlog-bot server..."

cd "$REPO_DIR"
chatlog server &
SERVER_PID=$!
sleep 8

if curl -s http://127.0.0.1:5030/health | grep -q "ok"; then
    info "Server is healthy at http://127.0.0.1:5030"
    SESSION_COUNT=$(curl -s "http://127.0.0.1:5030/api/v1/session" 2>/dev/null | head -5 | wc -l)
    info "API responding with data"
else
    err "Server health check failed"
fi

kill $SERVER_PID 2>/dev/null
wait $SERVER_PID 2>/dev/null

echo ""

# Step 7: Install launchd service (optional)
echo "Step 7: Install as background service?"
read -p "  Install launchd service to auto-start on login? [y/N] " -n 1 -r
echo ""

if [[ $REPLY =~ ^[Yy]$ ]]; then
    PLIST_SRC="$REPO_DIR/service/com.chatlog-bot.plist.template"
    PLIST_DST="$HOME/Library/LaunchAgents/com.chatlog-bot.plist"

    sed "s|{{CHATLOG_BIN}}|$HOME/go/bin/chatlog|g; s|{{WORK_DIR}}|$REPO_DIR|g; s|{{LOG_DIR}}|$REPO_DIR/logs|g; s|{{HOME}}|$HOME|g" \
        "$PLIST_SRC" > "$PLIST_DST"

    mkdir -p "$REPO_DIR/logs"
    launchctl load "$PLIST_DST" 2>/dev/null
    info "launchd service installed and started"
    echo "  Manage with:"
    echo "    launchctl list | grep chatlog"
    echo "    launchctl unload $PLIST_DST  # stop"
    echo "    launchctl load $PLIST_DST    # start"
fi

echo ""
echo "╔══════════════════════════════════════════════════╗"
echo "║  Setup complete!                                  ║"
echo "╠══════════════════════════════════════════════════╣"
echo "║  Server: http://127.0.0.1:5030                   ║"
echo "║  Health: curl http://127.0.0.1:5030/health       ║"
echo "║  API:    /api/v1/{session,chatlog,contact}       ║"
echo "║  MCP:    /mcp                                     ║"
echo "╚══════════════════════════════════════════════════╝"
