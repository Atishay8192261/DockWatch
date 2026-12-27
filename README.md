# DockWatch

A lightweight, native macOS desktop card and menu bar monitor for everything silently running on your Mac — open ports, AI-agent background leftovers, databases, vector stores, and live local LLM telemetry — built in pure Swift with **zero AI calls, zero API keys, and minimal battery impact**.

---

## Why DockWatch?

AI coding assistants (`Claude Code`, `Codex`, `Antigravity`, `Cursor`) and local model stacks (`Ollama`, `oMLX`, `llama.cpp`) routinely leave dev servers, MCP listeners, Python/Node workers, databases, and loaded models humming in the background long after you close a terminal.

DockWatch puts one calm, plain-English frosted card directly on your desktop (plus a subtle menu bar toggle `⌥⌘D`) so you can see what's running, who started it, how long it's been alive, and clean up multiple forgotten tasks in one click.

---

## Features

### 1. What's Running (Processes, Ports, DBs & Orphans)
- **Zero-shell kernel scanning:** Reads processes and TCP sockets directly via macOS `libproc` (`proc_listallpids`, `proc_pidinfo`, `proc_pidfdinfo`) and `sysctl` — no periodic `ps` or `lsof` subprocess storms.
- **Plain-English Categories:** Automatically distinguishes **Models**, **Databases** (Postgres, Redis, Qdrant, Chroma, Weaviate, Milvus, DuckDB, Neo4j, Docker DBs), **Local Web UIs** (Next.js, Vite, React, Streamlit, Jupyter — with 1-click `Open`), **Servers/APIs** (`Claude`, MCP, FastAPI, Node, Bun), and **Background Workers**.
- **Chronological + Orphan Clarity:** Defaults to **Oldest First** (with exact start date + age badge like `Dec 19 • 7d`), flags `PPID == 1` orphans cleanly, and lets you multi-select items (`Stop N Selected`) or `Pick Orphans`.
- **Ownership & "Last App" Ledger:** Local SQLite ledger (`~/Library/Application Support/DockWatch/ledger.db`) captures parent app chains (`Claude Code`, `Cursor`, `Ghostty`, etc.) and active client connections so DockWatch still remembers *who spawned it* and *who used it last* even after the parent exits.
- **Database Safety Guard:** Protected services (`Postgres`, `Redis`, DB containers) require an explicit confirmation step before stopping.

### 2. Local AI Monitor (Models, TTFT, Speed, Graphs & Chats)
- **Zero-wake detection:** Probes `/api/ps` (Ollama) or `/v1/models` (oMLX / LM Studio / `llama-server`) *only* on ports already listening. Never starts stopped services.
- **1-Click Unload:** Sleep loaded models directly from the panel (`keep_alive: 0`).
- **Real Log Metrics (No Proxy Required):** Incrementally tails `~/.ollama/logs/server.log` by byte offset to surface:
  - **Think Wait (TTFT / prompt eval)** & prefill speed (`tok/s`)
  - **Writing Speed (decode `tok/s`)** & live streaming throughput
  - **KV Prefix Cache reuse %**
  - **SwiftUI Charts** history graph of Wait Time vs. Writing Speed
- **Local Chat Reader:** Safely reads `~/Library/Application Support/Ollama/db.sqlite` in **read-only mode** (`SQLITE_OPEN_READONLY`) alongside parsed API inference runs.

### 3. Minimal Battery & RAM Architecture
- Pure native **Swift 6 + SwiftUI + AppKit (`NSPanel`) + C `libproc` + SQLite3** (no Electron, no WebView).
- **Adaptive cadence:** Polls every `5s` when visible and awake, slows to `30s` when hidden to the menu bar, doubles intervals on Low Power Mode, and pauses completely when the display sleeps.

---

## Build & Run

Requires **macOS 14+** and **Xcode / Swift 6+**.

```bash
git clone https://github.com/Atishay8192261/DockWatch.git
cd DockWatch

# Run unit tests
swift test --disable-sandbox

# Build release DockWatch.app bundle
chmod +x Scripts/build_app.sh
./Scripts/build_app.sh

# Launch the app
open dist/DockWatch.app
```

To install permanently:
```bash
cp -R dist/DockWatch.app /Applications/
open /Applications/DockWatch.app
```

Use **`⌥⌘D`** (or click the Menu Bar icon) anytime to float DockWatch above your windows or pin it back onto your desktop wallpaper.

---

## License

MIT — see [LICENSE](LICENSE).
