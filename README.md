# wechat-mac-reader

Read and interact with WeChat on macOS. Database decryption for bulk history + Accessibility API for sending messages. No cloud API, no protocol simulation, zero detection risk.

Bridges three excellent open-source tools into a single setup:
- **[wechat-db-decrypt-macos](https://github.com/Thearas/wechat-db-decrypt-macos)** — extracts encryption keys via lldb memory scan (works with WeChat 4.1.x)
- **[chatlog-bot](https://github.com/TE0dollary/chatlog-bot)** — HTTP API server with auto-decrypt, real-time file monitoring (fsnotify), webhook, and MCP support
- **[WeChat-MCP](https://github.com/BiboyQG/WeChat-MCP)** — send messages, read visible chat, add contacts, post Moments via macOS Accessibility API

Background: [WeChat Automation Cross-Platform Feasibility Survey](https://yage.ai/share/wechat-uia-platform-feasibility-survey-20260327.html) (Chinese)

## Why This Exists

WeChat 4.1.x changed its encryption scheme to **per-database keys** (each SQLite DB has a unique encryption key). The two best tools handle different parts:

| Tool | Strength | Weakness |
|------|----------|----------|
| wechat-db-decrypt-macos | Key extraction via lldb (works on 4.1.x) | No HTTP API, no real-time monitoring |
| chatlog-bot | HTTP API, webhook, auto-decrypt, MCP | Key extraction fails on 4.1.x (uses vmmap) |

This repo glues them together: extract keys with the first, serve data with the second.

## Architecture

```
WeChat 4.x (native macOS app)
  │
  ├─── Encrypted SQLite DBs ──────────────────────────┐
  │      (SQLCipher 4, per-DB keys)                    │
  │                                                    │
  │    lldb memory scan (wechat-db-decrypt-macos)      │
  │      → Extracts 24 per-DB encryption keys          │
  │      → wechat_keys.json                            │
  │                   │                                │
  │    generate-config.py                              │
  │      → derived_key_map for chatlog-bot             │
  │                   │                                │
  │                   ▼                                │
  │    chatlog-bot server (:5030)       READ PATH      │
  │      → Auto-decrypt via fsnotify   ◄───────────────┘
  │      → HTTP API + webhook + MCP
  │
  ├─── macOS Accessibility API ────────────────────────┐
  │                                                    │
  │    WeChat-MCP (stdio MCP server)    WRITE PATH     │
  │      → Navigate chats via AX tree                  │
  │      → Send messages (type + Enter)                │
  │      → Read visible messages (screenshot heuristic)│
  │      → Add contacts, post Moments                  │
  │                                                    │
  ▼                                                    ▼
Your app / Claude Code / curl
  READ:  GET /api/v1/{session,chatlog,contact,chatroom}
  WRITE: MCP tools (fetch_messages, reply_to_messages, etc.)
```

## Quick Start

### Prerequisites

- macOS arm64 (Apple Silicon)
- [SIP disabled](#disabling-sip)
- WeChat 4.x running and logged in
- Go 1.21+, sqlcipher, Xcode Command Line Tools

```bash
# Install dependencies
brew install sqlcipher
xcode-select --install  # if not already installed
```

### One-Line Setup

```bash
git clone https://github.com/xingfanxia/wechat-mac-reader.git
cd wechat-mac-reader
chmod +x scripts/*.sh
./scripts/setup.sh
```

The setup script will:
1. Check all prerequisites
2. Clone wechat-db-decrypt-macos for key extraction
3. Build chatlog-bot from source
4. Extract encryption keys (requires sudo)
5. Generate chatlog-bot config with per-DB key mapping
6. Test the HTTP API server
7. Optionally install as a launchd background service

### Manual Setup

<details>
<summary>Click to expand manual steps</summary>

```bash
# 1. Clone
git clone https://github.com/xingfanxia/wechat-mac-reader.git
cd wechat-mac-reader

# 2. Clone key extraction tool
mkdir -p lib
git clone https://github.com/Thearas/wechat-db-decrypt-macos.git lib/wechat-db-decrypt-macos

# 3. Build chatlog-bot
git clone https://github.com/TE0dollary/chatlog-bot.git /tmp/chatlog-bot
cd /tmp/chatlog-bot && go build -o ~/go/bin/chatlog . && cd -

# 4. Extract keys (requires sudo for memory scanning)
cd lib/wechat-db-decrypt-macos
PYTHONPATH=$(lldb -P) /usr/bin/python3 find_key_memscan.py
mv wechat_keys.json ../../
cd ../..

# 5. Generate chatlog-bot config
python3 scripts/generate-config.py wechat_keys.json data/config.yaml

# 6. Start server
chatlog server
# → http://127.0.0.1:5030
```

</details>

## Usage

### HTTP API

```bash
# Health check
curl http://127.0.0.1:5030/health

# List recent conversations
curl "http://127.0.0.1:5030/api/v1/session"

# Chat history (fuzzy match by name)
curl "http://127.0.0.1:5030/api/v1/chatlog?keyword=AI训练营&limit=100"

# Search contacts
curl "http://127.0.0.1:5030/api/v1/contact?keyword=张三"

# List group chats
curl "http://127.0.0.1:5030/api/v1/chatroom"
```

### Claude Code Skill

Copy `skill/SKILL.md` to `~/.claude/skills/wechat-reader/SKILL.md`. Then just ask Claude:

- "帮我总结一下今天AI训练营群的聊天"
- "搜一下微信里关于XX的消息"
- "查一下微信联系人张三"

### MCP Integration

chatlog-bot exposes an MCP endpoint at `http://127.0.0.1:5030/mcp`.

### Sending Messages (WeChat-MCP)

The read path (chatlog-bot) is read-only. To **send messages**, use [WeChat-MCP](https://github.com/BiboyQG/WeChat-MCP) which controls WeChat via macOS Accessibility API.

```bash
# Install
pip install wechat-mcp-server
# Or from source:
git clone https://github.com/BiboyQG/WeChat-MCP.git
cd WeChat-MCP && uv sync

# Register with Claude Code
claude mcp add --scope user --transport stdio wechat-mcp -- uv --directory /path/to/WeChat-MCP run wechat-mcp
```

**Required:** Grant Accessibility permission to your terminal app in System Settings → Privacy & Security → Accessibility.

Available MCP tools after restart:

| Tool | What it does |
|------|-------------|
| `fetch_messages_by_chat` | Read visible messages (with sender detection via screenshot) |
| `reply_to_messages_by_chat` | Send a message to any chat |
| `add_contact_by_wechat_id` | Add contact by WeChat ID |
| `publish_moment_without_media` | Post text to Moments |

**Combined capability matrix:**

| Need | Tool | Method | Speed |
|------|------|--------|-------|
| Bulk history (all chats) | chatlog-bot | DB decryption | Fast |
| Current visible messages | WeChat-MCP | Accessibility + screenshot | Slow |
| Send messages | WeChat-MCP | Accessibility API | Real-time |
| Search across chats | chatlog-bot | SQL query | Fast |
| Post Moments | WeChat-MCP | Accessibility API | Real-time |

### Background Service (launchd)

```bash
# Install (done automatically by setup.sh if you choose yes)
launchctl load ~/Library/LaunchAgents/com.chatlog-bot.plist

# Check status
launchctl list | grep chatlog

# View logs
tail -f logs/chatlog-bot.err

# Restart
launchctl unload ~/Library/LaunchAgents/com.chatlog-bot.plist
launchctl load ~/Library/LaunchAgents/com.chatlog-bot.plist
```

## Key Re-extraction

Keys are tied to the WeChat process session. Re-extract when:
- WeChat restarts
- WeChat updates
- macOS updates (may re-enable SIP)

```bash
./scripts/rekey.sh
```

## Pitfalls & Solutions

### 1. `chatlog key` → "no memory regions found"

**Cause:** chatlog-bot uses vmmap/Mach VM API for memory scanning, which doesn't find key regions in WeChat 4.1.x.

**Solution:** Use wechat-db-decrypt-macos's lldb-based scanner instead (what this repo does).

### 2. `ImportError: cannot import name '_lldb'`

**Cause:** lldb Python bindings are compiled for system Python (3.9.6), but your default python3 is a different version (pyenv/homebrew/asdf).

**Solution:** Always use system Python:
```bash
PYTHONPATH=$(lldb -P) /usr/bin/python3 find_key_memscan.py
```

### 3. Per-DB keys vs single key

**Cause:** WeChat 4.1.x derives a unique encryption key per database. chatlog-bot's `--data-key` flag expects one key.

**Solution:** Use `derived_key_map` in chatlog-bot's config. This repo's `generate-config.py` handles the conversion automatically.

### 4. `derived_key_map` config parsing fails

**Cause:** `wechat_keys.json` contains a `__salts__` entry (list type). chatlog-bot's `derived_key_map` expects `map[string]string`.

**Solution:** `generate-config.py` filters out non-string entries automatically.

### 5. API returns 404 on `/api/sessions`

**Cause:** Wrong endpoint. The correct routes are under `/api/v1/` (with `v1` prefix, singular nouns).

**Solution:** Use `/api/v1/session`, `/api/v1/chatlog`, `/api/v1/contact`, `/api/v1/chatroom`.

### 6. Key extraction needs sudo

**Cause:** Memory scanning (`task_for_pid`) requires elevated privileges to read another process's memory.

**Solution:** Run key extraction interactively with sudo. The chatlog-bot server itself does NOT need sudo.

## Disabling SIP

Required one-time for key extraction:

1. Shut down Mac completely
2. Press and hold power button → enter Recovery Mode
3. Open Terminal from the menu bar
4. Run `csrutil disable`
5. Restart

To re-enable later: same process but run `csrutil enable`. Note: macOS updates may re-enable SIP automatically.

## Detection Risk

This approach has **near-zero detection risk**:
- Database decryption is purely local file I/O
- No interaction with WeChat's UI, process, or servers
- No network requests to Tencent
- Equivalent to reading a file on your own disk

See the [full feasibility survey](https://yage.ai/share/wechat-uia-platform-feasibility-survey-20260327.html) for detailed risk analysis across all platforms and methods.

## Limitations

- **chatlog-bot is read-only** — pair with [WeChat-MCP](https://github.com/BiboyQG/WeChat-MCP) for sending (see above)
- **macOS arm64 only** — Intel Macs untested
- **Keys expire on WeChat restart** — run `./scripts/rekey.sh` to refresh
- **Binary messages** (images, stickers, voice) appear as garbled data in text queries
- **WeChat must be running** during key extraction (keys live in process memory)

## Credits

- [wechat-db-decrypt-macos](https://github.com/Thearas/wechat-db-decrypt-macos) by Thearas — key extraction via lldb
- [chatlog-bot](https://github.com/TE0dollary/chatlog-bot) by TE0dollary — HTTP API server (based on [sjzar/chatlog](https://github.com/sjzar/chatlog))
- [WeChat-MCP](https://github.com/BiboyQG/WeChat-MCP) by BiboyQG — Accessibility API automation for sending messages
- [WeChat UIA Platform Feasibility Survey](https://yage.ai/share/wechat-uia-platform-feasibility-survey-20260327.html) by grapeot — the research that informed this approach

## License

MIT
