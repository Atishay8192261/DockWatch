# DockWatch

Cross-platform monitor for everything quietly running on your machine — open ports, AI-agent background leftovers (`Claude`, `Codex`, `Antigravity`, `Cursor`), databases, vector stores, and live local LLM telemetry (**TTFT**, prefill/decode `tok/s`, KV cache hits, speed graphs, and local chats) — built on a **single Rust core (`dockwatch-core`)** with **zero AI calls, zero API keys, and minimal resource usage**.

* **Every OS (macOS, Linux, Windows):** Cross-platform **Rust CLI + interactive `ratatui` TUI** (`dockwatch`).
* **macOS Desktop Widget (`DockWatch.app`):** Native SwiftUI + frosted `NSPanel` desktop card & menu bar toggle (`⌥⌘D`) statically linked to `libdockwatch_core.a` — zero Electron/WebView overhead.

---

## Architecture

| Component | Platform | Purpose |
| :--- | :--- | :--- |
| **`crates/dockwatch-core`** | macOS, Linux, Windows | Process/socket scanner (`sysinfo` + native `libproc` / `/proc/net/tcp` / `iphlpapi`), category classifier, SQLite ownership ledger, graceful process-tree termination, incremental Ollama/llama-server log parser, `/api/ps` + `/v1/models` probe, read-only local chat reader, and C FFI bridge. |
| **`crates/dockwatch-cli`** | macOS, Linux, Windows | Cross-platform **`dockwatch`** binary with interactive 2-tab TUI (`Running` + `Local AI` sparkline chart) and scriptable CLI (`ls`, `ai`, `kill`, `--json`). |
| **`Sources/DockWatchApp`** | macOS 14+ | Native desktop-pinned frosted card + menu bar monitor + `SwiftUI Charts` backed directly by Rust `dockwatch-core`. |

---

## Quick Start

### 1. Cross-Platform Rust CLI & Interactive TUI (macOS / Linux / Windows)

```bash
git clone https://github.com/Atishay8192261/DockWatch.git
cd DockWatch

# Run tests across the Rust workspace
cargo test --workspace

# Launch the interactive cross-platform TUI dashboard
cargo run -p dockwatch-cli

# Or install `dockwatch` globally on PATH
cargo install --path crates/dockwatch-cli
```

Useful CLI commands:
```bash
dockwatch                 # Interactive 2-tab TUI (Running + Local AI + Sparkline)
dockwatch ls              # Chronological view of servers, DBs, Web UIs, models, orphans
dockwatch ls --orphans    # Filter to orphaned / 6d+ idle tasks
dockwatch ls --json       # Machine-readable JSON output
dockwatch ai              # Live loaded models, TTFT wait, decode tok/s, recent runs & chats
dockwatch kill --orphans  # Clean orphaned background processes safely
```

### 2. Native macOS Desktop Widget (`DockWatch.app`)

Requires **macOS 14+**, **Xcode / Swift 6+**, and **Rust** with `aarch64-apple-darwin` target (`rustup target add aarch64-apple-darwin`).

```bash
chmod +x Scripts/build_app.sh
./Scripts/build_app.sh

# Launch the desktop widget + menu bar app
open dist/DockWatch.app
```

Use **`⌥⌘D`** (or click the **DockWatch** menu bar icon) to switch between **Desktop** wallpaper mode and **Floating** HUD mode.

---

## Features

- **100% Plain-English Categories:** Automatically distinguishes **Local AI Models**, **Databases & Vector Stores** (`Postgres`, `Redis`, `Qdrant`, `Chroma`, `Milvus`, `Weaviate`, `DuckDB`, `Neo4j`, Docker DBs), **Local Web UIs** (`Vite`, `Next.js`, `React`, `Streamlit`, `Jupyter`), **Servers/APIs** (`Claude`, `MCP`, `FastAPI`, `Node`, `Bun`), and **Background Workers**.
- **Chronological + Orphan Clarity:** Defaults to **Oldest First** with exact start date and age (`Dec 19 (7d)`), flags `PPID <= 1` orphans cleanly, and supports multi-select batch stopping (`Stop Selected`).
- **Ownership & "Last App" Ledger:** Persistent local SQLite ledger records who spawned a server (`Claude Code`, `Claude Desktop`, `Codex`, `Cursor`, `Ghostty`, etc.) and the last active client app — even after the parent app exits.
- **Local AI Telemetry (No Proxy Needed):**
  - Live loaded models + 1-click **Sleep / Unload** (`keep_alive: 0`)
  - Incremental `server.log` parsing for **Wait Time (TTFT / prefill)**, **Writing Speed (decode `tok/s`)**, and **KV prefix cache reuse %**
  - Speed / TTFT history graphs (`Swift Charts` on macOS, `Sparkline` in TUI)
  - Read-only local Ollama desktop chat list (`db.sqlite`)
- **Zero Wake & Low Battery:** Probes local model ports only when already listening; never wakes stopped Docker/Ollama services; adaptive polling pauses when the Mac display sleeps.

---

## License

MIT — see [LICENSE](LICENSE).
