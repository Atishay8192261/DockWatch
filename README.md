# DockWatch

A lightweight, cross-platform monitor for everything quietly running on your laptop — open ports, AI-agent leftovers (`Claude`, `Codex`, `Antigravity`, `Cursor`), databases, vector stores, and live local LLM telemetry (**TTFT**, prefill/decode `tok/s`, KV cache hits, speed graphs, and local chats) — built on a **single Rust core** with **zero AI calls, zero API keys, and minimal battery impact**.

---

## One-Command Install (Auto-Launches With Quick Tour)

### macOS & Linux (`curl`)
Installs DockWatch (`DockWatch.app` + `dockwatch` CLI on macOS, or `dockwatch` TUI/CLI on Linux) and opens the guided welcome card automatically:
```bash
curl -fsSL https://raw.githubusercontent.com/Atishay8192261/DockWatch/main/install.sh | bash
```

### Windows (PowerShell)
```powershell
irm https://raw.githubusercontent.com/Atishay8192261/DockWatch/main/install.ps1 | iex
```

### Rust / Cargo (Any OS)
```bash
cargo install --git https://github.com/Atishay8192261/DockWatch.git dockwatch-cli
dockwatch
```

---

## What You Get

| Mode | Platform | Experience |
| :--- | :--- | :--- |
| **Desktop Widget + Menu Bar (`DockWatch.app`)** | macOS 14+ | Frosted glass desktop card pinned to your wallpaper (`⌥⌘D` to float above apps), `Swift Charts` speed/TTFT graph, and 1-click Login start. |
| **Interactive TUI & CLI (`dockwatch`)** | macOS, Linux, Windows | Instant 2-tab `ratatui` terminal dashboard (`Running` + `Local AI` sparkline) and scriptable CLI (`ls`, `ai`, `kill`, `--json`). |

---

## Everyday Commands

```bash
dockwatch                 # Open the interactive 2-tab dashboard
dockwatch ls              # Oldest-first view of servers, DBs, Web UIs, models, orphans
dockwatch ls --orphans    # Filter to orphaned / 6d+ idle tasks (databases protected)
dockwatch ls --json       # Machine-readable JSON output
dockwatch ai              # Loaded models, TTFT wait, decode tok/s, recent runs & chats
dockwatch kill --orphans  # Clean orphaned background processes safely
```

---

## Key Features

- **5-Year-Old-Simple Categories:** Automatically separates **Local AI Models**, **Databases & Vector Stores** (`Postgres`, `Redis`, `Qdrant`, `Chroma`, `Milvus`, `Weaviate`, `DuckDB`, `Neo4j`, Docker DBs), **Local Web UIs** (`Vite`, `Next.js`, `React`, `Streamlit`, `Jupyter` — with 1-click Open), **Servers/APIs** (`Claude`, `MCP`, `FastAPI`, `Node`, `Bun`), and **Background Workers**.
- **Chronological + Orphan Clarity:** Defaults to **Oldest First** with exact start date and age (`Dec 19 (7d)`), flags `PPID <= 1` orphans cleanly, and supports multi-select batch stopping (`Stop Selected`).
- **Ownership & "Last App" Ledger:** Local SQLite ledger records who spawned a server (`Claude Code`, `Claude Desktop`, `Codex`, `Cursor`, `Ghostty`, etc.) and the last active client app — even after the parent app exits.
- **Local AI Telemetry (No Proxy Required):**
  - Live loaded models + 1-click **Sleep / Unload** (`keep_alive: 0`)
  - Incremental `server.log` parsing for **Wait Time (TTFT / prefill)**, **Writing Speed (decode `tok/s`)**, and **KV prefix cache reuse %**
  - Speed & TTFT history graphs (`Swift Charts` on macOS, `Sparkline` in TUI)
  - Read-only local Ollama chat viewer (`db.sqlite`)
- **Zero Wake & Low Battery:** Probes local model ports only when already listening; never wakes stopped Docker/Ollama services; adaptive polling pauses when your Mac display sleeps.

---

## Build From Source

```bash
git clone https://github.com/Atishay8192261/DockWatch.git
cd DockWatch

# Cross-platform Rust tests & CLI
cargo test --workspace
cargo run -p dockwatch-cli

# Native macOS Desktop Widget (requires Xcode + rustup target aarch64-apple-darwin)
chmod +x Scripts/build_app.sh
./Scripts/build_app.sh
open dist/DockWatch.app
```

---

## License

MIT — see [LICENSE](LICENSE).
