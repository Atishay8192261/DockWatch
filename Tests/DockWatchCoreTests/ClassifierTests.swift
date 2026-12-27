import DockWatchCore
import Foundation
import Testing

@Suite("ProcessClassifier Tests")
struct ClassifierTests {
    @Test("Identifies Postgres database as protected database")
    func postgresIsProtectedDatabase() {
        let raw = RawProcessSnapshot(
            pid: 27900,
            ppid: 1,
            uid: 501,
            startDate: Date().addingTimeInterval(-86_400 * 7),
            rssBytes: 256 * 1024 * 1024,
            cpuTotalNs: 1_000_000,
            name: "postgres",
            execPath: "/opt/homebrew/opt/postgresql@16/bin/postgres",
            cwd: "/opt/homebrew/var/postgresql@16",
            cmdline: "postgres -D /opt/homebrew/var/postgresql@16",
            listeningPorts: [5432]
        )

        let result = ProcessClassifier.classify(raw: raw, ancestorNames: [], gitBranch: nil)
        #expect(result.category == .database)
        #expect(result.isProtected == true)
        #expect(result.friendlyName == "Postgres Database")
        #expect(result.isRelevant == true)
    }

    @Test("Distinguishes Vite Web UI from generic Python backend server")
    func distinguishesWebUIFromBackendAPI() {
        let vite = RawProcessSnapshot(
            pid: 1001,
            ppid: 100,
            uid: 501,
            startDate: Date(),
            rssBytes: 180 * 1024 * 1024,
            cpuTotalNs: 500_000,
            name: "node",
            execPath: "/usr/local/bin/node",
            cwd: "/tmp/frontend",
            cmdline: "node /tmp/frontend/node_modules/.bin/vite --port 5173",
            listeningPorts: [5173]
        )

        let api = RawProcessSnapshot(
            pid: 1002,
            ppid: 100,
            uid: 501,
            startDate: Date(),
            rssBytes: 140 * 1024 * 1024,
            cpuTotalNs: 500_000,
            name: "python3.11",
            execPath: "/usr/local/bin/python3.11",
            cwd: "/tmp/api",
            cmdline: "python3.11 -m uvicorn main:app --port 8787",
            listeningPorts: [8787]
        )

        let viteClass = ProcessClassifier.classify(raw: vite, ancestorNames: ["claude"], gitBranch: "main")
        let apiClass = ProcessClassifier.classify(raw: api, ancestorNames: ["Ghostty"], gitBranch: nil)

        #expect(viteClass.category == .webUI)
        #expect(viteClass.friendlyName == "Vite Web UI")
        #expect(apiClass.category == .server)
        #expect(apiClass.friendlyName == "FastAPI Server")
    }

    @Test("Identifies Ollama server and detects AI agent spawners")
    func detectsOllamaAndSpawner() {
        let ollama = RawProcessSnapshot(
            pid: 50252,
            ppid: 1,
            uid: 501,
            startDate: Date(),
            rssBytes: 120 * 1024 * 1024,
            cpuTotalNs: 900_000,
            name: "ollama",
            execPath: "/usr/local/bin/ollama",
            cwd: "/",
            cmdline: "ollama serve",
            listeningPorts: [11434]
        )

        let res = ProcessClassifier.classify(raw: ollama, ancestorNames: [], gitBranch: nil)
        #expect(res.category == .model)
        #expect(res.friendlyName == "Ollama Model Server")

        let spawner = ProcessClassifier.detectSpawner(ancestorChain: [
            (name: "zsh", path: "/bin/zsh", cmd: "-zsh"),
            (name: "claude", path: "/usr/local/bin/claude", cmd: "claude --dangerously-skip-permissions"),
            (name: "Ghostty", path: "/Applications/Ghostty.app/Contents/MacOS/ghostty", cmd: "ghostty")
        ])
        #expect(spawner == "Claude Code")
    }
}
