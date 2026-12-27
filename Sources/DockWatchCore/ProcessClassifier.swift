import Foundation

public struct ProcessClassification: Sendable, Equatable {
    public let friendlyName: String
    public let subtitle: String
    public let category: ResourceCategory
    public let isProtected: Bool
    public let isSystemProcess: Bool
    public let isRelevant: Bool
}

public enum ProcessClassifier {
    private static let appleSystemNames: Set<String> = [
        "ControlCenter", "rapportd", "sharingd", "identityservicesd", "mDNSResponder",
        "AirPlayXPCHelper", "WiFiAgent", "bluetoothd", "corespeechd", "symptomsd",
        "WindowServer", "loginwindow", "Dock", "Finder", "SystemUIServer",
        "NotificationCenter", "Spotlight", "cloudd", "bird", "nsurlsessiond",
        "UserEventAgent", "distnoted", "cfprefsd", "launchd", "mds", "mdworker",
        "trustd", "secd", "containermanagerd", "assistantd", "siriactionsd"
    ]

    private static let knownApps: [(needle: String, label: String)] = [
        ("claude.app", "Claude Desktop"),
        ("/claude", "Claude Code"),
        ("claude", "Claude Code"),
        ("codex", "Codex"),
        ("chatgpt", "ChatGPT"),
        ("antigravity", "Antigravity"),
        ("cursor", "Cursor"),
        ("windsurf", "Windsurf"),
        ("grok build", "Grok Build"),
        ("ghostty", "Ghostty"),
        ("iterm2", "iTerm2"),
        ("warp", "Warp"),
        ("terminal.app", "Terminal"),
        ("visual studio code", "VS Code"),
        ("code helper", "VS Code"),
        ("xcode", "Xcode"),
        ("intellij", "IntelliJ IDEA"),
        ("android studio", "Android Studio"),
        ("docker desktop", "Docker"),
        ("orbstack", "OrbStack"),
        ("homebrew", "Homebrew")
    ]

    private static let webUIPorts: Set<UInt16> = [
        3000, 3001, 3002, 4173, 4200, 4321, 5173, 5174, 5175,
        7860, 8000, 8080, 8081, 8501, 8888, 9000, 54295
    ]

    private static let databaseSignatures: [(needle: String, label: String)] = [
        ("postgres", "Postgres Database"),
        ("mysqld", "MySQL Database"),
        ("mariadb", "MariaDB Database"),
        ("mongod", "MongoDB Database"),
        ("redis-server", "Redis Cache"),
        ("valkey", "Valkey Cache"),
        ("qdrant", "Qdrant Vector DB"),
        ("chroma", "Chroma Vector DB"),
        ("weaviate", "Weaviate Vector DB"),
        ("milvus", "Milvus Vector DB"),
        ("lancedb", "LanceDB Vector Store"),
        ("neo4j", "Neo4j Graph DB"),
        ("meilisearch", "Meilisearch Engine"),
        ("typesense", "Typesense Engine"),
        ("surreal", "SurrealDB"),
        ("clickhouse", "ClickHouse DB"),
        ("duckdb", "DuckDB Session")
    ]

    private static let modelSignatures: [(needle: String, label: String)] = [
        ("ollama", "Ollama Model Server"),
        ("llama-server", "llama.cpp Model Server"),
        ("llama_server", "llama.cpp Model Server"),
        ("omlx", "oMLX Model Server"),
        ("mlx_lm", "MLX Model Server"),
        ("lm studio", "LM Studio Server"),
        ("lms", "LM Studio Server"),
        ("vllm", "vLLM Model Server"),
        ("sglang", "SGLang Model Server"),
        ("comfyui", "ComfyUI Pipeline"),
        ("whisper", "Whisper Inference")
    ]

    public static func classify(
        raw: RawProcessSnapshot,
        ancestorNames: [String],
        gitBranch: String?
    ) -> ProcessClassification {
        let lowerName = raw.name.lowercased()
        let lowerPath = raw.execPath.lowercased()
        let lowerCmd = raw.cmdline.lowercased()
        let combined = "\(lowerName) \(lowerPath) \(lowerCmd)"

        let isAppleBinary =
            appleSystemNames.contains(raw.name)
            || lowerPath.hasPrefix("/system/")
            || lowerPath.hasPrefix("/usr/libexec/")
            || lowerPath.hasPrefix("/usr/sbin/")
            || lowerPath.hasPrefix("/sbin/")

        if isAppleBinary && !combined.contains("python") && !combined.contains("node") && !combined.contains("ruby") {
            return ProcessClassification(
                friendlyName: raw.name,
                subtitle: "macOS system service",
                category: .worker,
                isProtected: true,
                isSystemProcess: true,
                isRelevant: false
            )
        }

        // Ignore DockWatch itself
        if lowerName.contains("dockwatch") {
            return ProcessClassification(
                friendlyName: raw.name,
                subtitle: "DockWatch monitor",
                category: .worker,
                isProtected: true,
                isSystemProcess: true,
                isRelevant: false
            )
        }

        // 1. Local AI Models
        for (needle, label) in modelSignatures where combined.contains(needle) {
            let finalLabel: String
            if needle == "ollama" && lowerPath.contains("ollama.app") && raw.listeningPorts.contains(54295) {
                finalLabel = "Ollama Desktop UI"
                return ProcessClassification(
                    friendlyName: finalLabel,
                    subtitle: "Local Ollama app interface",
                    category: .webUI,
                    isProtected: false,
                    isSystemProcess: false,
                    isRelevant: true
                )
            } else {
                finalLabel = label
            }
            let detail = raw.listeningPorts.isEmpty ? "Local AI runner" : "Listening on :\(raw.listeningPorts.map(String.init).joined(separator: ", :"))"
            return ProcessClassification(
                friendlyName: finalLabel,
                subtitle: detail,
                category: .model,
                isProtected: false,
                isSystemProcess: false,
                isRelevant: true
            )
        }

        // 2. Databases & Vector Stores
        for (needle, label) in databaseSignatures where combined.contains(needle) {
            let folderHint = shortProjectFolder(raw.cwd)
            let detail = folderHint.isEmpty ? "Local database engine" : "Data folder: \(folderHint)"
            return ProcessClassification(
                friendlyName: label,
                subtitle: detail,
                category: .database,
                isProtected: true,
                isSystemProcess: false,
                isRelevant: true
            )
        }

        // 3. Web UIs (explicit frameworks or localhost UI ports)
        let webFrameworks: [(String, String)] = [
            ("vite", "Vite Web UI"),
            ("next-server", "Next.js Web UI"),
            ("next dev", "Next.js Dev UI"),
            ("next start", "Next.js Web App"),
            ("react-scripts", "React Dev UI"),
            ("astro", "Astro Dev UI"),
            ("nuxt", "Nuxt Dev UI"),
            ("svelte", "SvelteKit Web UI"),
            ("streamlit", "Streamlit App UI"),
            ("gradio", "Gradio Web UI"),
            ("jupyter", "Jupyter Notebook UI"),
            ("storybook", "Storybook UI"),
            ("webpack-dev-server", "Webpack Dev UI")
        ]
        for (needle, label) in webFrameworks where combined.contains(needle) {
            let ctx = projectContext(cwd: raw.cwd, gitBranch: gitBranch, fallback: "Browser UI server")
            return ProcessClassification(
                friendlyName: label,
                subtitle: ctx,
                category: .webUI,
                isProtected: false,
                isSystemProcess: false,
                isRelevant: true
            )
        }

        // 4. AI Agent & Dev Tool Servers / Listeners
        if lowerName == "claude" || lowerPath.hasSuffix("/claude") {
            let ctx = projectContext(cwd: raw.cwd, gitBranch: gitBranch, fallback: "Claude local listener")
            return ProcessClassification(
                friendlyName: "Claude Agent Process",
                subtitle: ctx,
                category: .server,
                isProtected: false,
                isSystemProcess: false,
                isRelevant: true
            )
        }

        if combined.contains("mcp") && (!raw.listeningPorts.isEmpty || combined.contains("node") || combined.contains("python") || combined.contains("uv")) {
            let ctx = projectContext(cwd: raw.cwd, gitBranch: gitBranch, fallback: "MCP tool server")
            return ProcessClassification(
                friendlyName: "MCP Tool Server",
                subtitle: ctx,
                category: .server,
                isProtected: false,
                isSystemProcess: false,
                isRelevant: true
            )
        }

        // 5. Generic listening servers (Node / Python / Bun / Go / Rust / Ruby / Dart)
        if !raw.listeningPorts.isEmpty {
            // Skip normal desktop GUI apps that just open internal IPC sockets unless user enables system view
            let desktopNoise = ["antigravity", "wispr flow", "google chrome", "safari", "zoom.us", "slack", "spotify", "microsoft"]
            if desktopNoise.contains(where: { lowerName.contains($0) || lowerPath.contains($0) }) {
                return ProcessClassification(
                    friendlyName: raw.name,
                    subtitle: "Desktop app internal port",
                    category: .worker,
                    isProtected: true,
                    isSystemProcess: true,
                    isRelevant: false
                )
            }

            let isUI = raw.listeningPorts.contains(where: { webUIPorts.contains($0) })
                || combined.contains("http.server")
                || combined.contains("--port") && combined.contains("dev")

            let runtimeLabel = detectRuntimeLabel(lowerName: lowerName, combined: combined)
            let category: ResourceCategory = isUI ? .webUI : .server
            let friendly = isUI ? "\(runtimeLabel) Web UI" : "\(runtimeLabel) Server"
            let ctx = projectContext(cwd: raw.cwd, gitBranch: gitBranch, fallback: category.simpleLabel)
            return ProcessClassification(
                friendlyName: friendly,
                subtitle: ctx,
                category: category,
                isProtected: false,
                isSystemProcess: false,
                isRelevant: true
            )
        }

        // 6. Non-listening background workers & orphaned AI/dev tasks
        let isDevRuntime =
            lowerName.hasPrefix("python")
            || lowerName == "node"
            || lowerName == "bun"
            || lowerName == "deno"
            || lowerName == "uv"
            || lowerName == "ruby"
            || lowerName.contains("chrome") && combined.contains("headless")
            || lowerName.contains("playwright")
            || lowerName.contains("tsserver")
            || combined.contains("uvicorn")
            || combined.contains("gunicorn")
            || combined.contains("celery")

        let isOrphan = raw.ppid == 1
        let significantRAM = raw.rssBytes >= 150 * 1024 * 1024
        if isDevRuntime && (isOrphan || significantRAM || combined.contains("headless") || combined.contains("mcp")) {
            let runtimeLabel = detectRuntimeLabel(lowerName: lowerName, combined: combined)
            let ctx = projectContext(
                cwd: raw.cwd,
                gitBranch: gitBranch,
                fallback: isOrphan ? "Orphaned background task" : "Background worker"
            )
            return ProcessClassification(
                friendlyName: "\(runtimeLabel) Worker",
                subtitle: ctx,
                category: .worker,
                isProtected: false,
                isSystemProcess: false,
                isRelevant: true
            )
        }

        // Keep trackable apps out of clutter unless relevant
        _ = ancestorNames
        return ProcessClassification(
            friendlyName: raw.name,
            subtitle: "Background process",
            category: .worker,
            isProtected: false,
            isSystemProcess: true,
            isRelevant: false
        )
    }

    public static func detectSpawner(ancestorChain: [(name: String, path: String, cmd: String)]) -> String? {
        for entry in ancestorChain {
            let text = "\(entry.name) \(entry.path) \(entry.cmd)".lowercased()
            for (needle, label) in knownApps where text.contains(needle) {
                return label
            }
        }
        return nil
    }

    public static func detectAppLabel(name: String, path: String, cmd: String) -> String {
        let text = "\(name) \(path) \(cmd)".lowercased()
        for (needle, label) in knownApps where text.contains(needle) {
            return label
        }
        return name
    }

    public static func readGitBranch(cwd: String) -> String? {
        guard !cwd.isEmpty, cwd != "/" else { return nil }
        var currentURL = URL(fileURLWithPath: cwd, isDirectory: true)
        for _ in 0..<6 {
            let headURL = currentURL.appendingPathComponent(".git/HEAD")
            if let head = try? String(contentsOf: headURL, encoding: .utf8) {
                let trimmed = head.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("ref: refs/heads/") {
                    return String(trimmed.dropFirst("ref: refs/heads/".count))
                }
                if trimmed.count >= 7 {
                    return String(trimmed.prefix(7))
                }
            }
            let parent = currentURL.deletingLastPathComponent()
            if parent.path == currentURL.path { break }
            currentURL = parent
        }
        return nil
    }

    private static func detectRuntimeLabel(lowerName: String, combined: String) -> String {
        if combined.contains("uvicorn") || combined.contains("fastapi") { return "FastAPI" }
        if combined.contains("flask") { return "Flask" }
        if combined.contains("django") { return "Django" }
        if combined.contains("express") { return "Express" }
        if combined.contains("nest") { return "NestJS" }
        if lowerName.hasPrefix("python") { return "Python" }
        if lowerName == "node" { return "Node" }
        if lowerName == "bun" { return "Bun" }
        if lowerName == "deno" { return "Deno" }
        if lowerName == "dart" { return "Dart" }
        if lowerName == "adb" { return "Android ADB" }
        if lowerName.contains("chrome") { return "Headless Chrome" }
        if lowerName == "ruby" { return "Ruby" }
        return lowerName.capitalized
    }

    private static func shortProjectFolder(_ cwd: String) -> String {
        guard !cwd.isEmpty, cwd != "/" else { return "" }
        let url = URL(fileURLWithPath: cwd)
        let last = url.lastPathComponent
        let parent = url.deletingLastPathComponent().lastPathComponent
        if parent.isEmpty || parent == "/" || parent == "atishayjain" {
            return last
        }
        return "\(parent)/\(last)"
    }

    private static func projectContext(cwd: String, gitBranch: String?, fallback: String) -> String {
        let folder = shortProjectFolder(cwd)
        if !folder.isEmpty, let branch = gitBranch, !branch.isEmpty {
            return "\(folder) (\(branch))"
        }
        if !folder.isEmpty {
            return folder
        }
        return fallback
    }
}
