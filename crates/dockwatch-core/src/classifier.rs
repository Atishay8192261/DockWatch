use crate::models::{RawProcessSnapshot, ResourceCategory};
use std::path::{Path, PathBuf};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProcessClassification {
    pub friendly_name: String,
    pub subtitle: String,
    pub category: ResourceCategory,
    pub is_protected: bool,
    pub is_system_process: bool,
    pub is_persistent_daemon: bool,
    pub is_relevant: bool,
    pub service_manager: Option<String>,
    pub plain_purpose: String,
}

fn detect_service_manager(lower_path: &str, lower_cmd: &str, exec_path: &str) -> (Option<String>, Option<String>) {
    let formula = extract_brew_formula(exec_path).or_else(|| extract_brew_formula(lower_cmd));
    if let Some(f) = formula {
        return (Some(format!("Homebrew (brew services stop {f})")), Some(f));
    }
    if lower_cmd.contains("xpc_flags=1") || lower_path.contains("/library/launchdaemons/") {
        return (Some("macOS launchd service".to_string()), None);
    }
    (None, None)
}

fn extract_brew_formula(input: &str) -> Option<String> {
    for prefix in [
        "/opt/homebrew/opt/",
        "/usr/local/opt/",
        "/opt/homebrew/cellar/",
        "/usr/local/cellar/",
        "/opt/homebrew/Cellar/",
        "/usr/local/Cellar/",
    ] {
        if let Some(idx) = input.find(prefix) {
            let rest = &input[idx + prefix.len()..];
            if let Some(name) = rest.split('/').next()
                && !name.is_empty()
            {
                return Some(name.to_string());
            }
        }
    }
    None
}

fn database_purpose(needle: &str) -> &'static str {
    match needle {
        "redis" | "redis-server" | "valkey" => {
            "In-memory cache & job queue for local backends/workers. Uses tiny RAM when idle — usually keep running unless freeing its port."
        }
        "postgres" | "mysqld" | "mariadb" | "mongod" | "surreal" => {
            "Local database storing your app data on disk. Keep running unless you are done with all projects using it."
        }
        "qdrant" | "chroma" | "weaviate" | "milvus" | "lancedb" => {
            "Local vector store for AI embeddings & semantic search. Stop only if your AI project isn't using it."
        }
        "neo4j" => "Local graph database storing connected nodes/relationships.",
        "meilisearch" | "typesense" => "Local full-text search engine for dev apps.",
        "clickhouse" | "duckdb" => "Local analytical database engine.",
        _ => "Local database engine. Leave running unless unused across projects.",
    }
}

const SYSTEM_DAEMONS: &[&str] = &[
    "controlcenter",
    "rapportd",
    "sharingd",
    "identityservicesd",
    "mdnsresponder",
    "airplayxpchelper",
    "wifiagent",
    "bluetoothd",
    "corespeechd",
    "symptomsd",
    "windowserver",
    "loginwindow",
    "dock",
    "finder",
    "systemuiserver",
    "notificationcenter",
    "spotlight",
    "cloudd",
    "bird",
    "nsurlsessiond",
    "usereventagent",
    "distnoted",
    "cfprefsd",
    "launchd",
    "systemd",
    "dbus-daemon",
    "svchost.exe",
];

const KNOWN_APPS: &[(&str, &str)] = &[
    ("claude.app", "Claude Desktop"),
    ("/claude", "Claude Code"),
    ("\\claude", "Claude Code"),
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
    ("alacritty", "Alacritty"),
    ("wezterm", "WezTerm"),
    ("kitty", "Kitty"),
    ("terminal.app", "Terminal"),
    ("gnome-terminal", "GNOME Terminal"),
    ("windowsterminal", "Windows Terminal"),
    ("powershell", "PowerShell"),
    ("visual studio code", "VS Code"),
    ("code helper", "VS Code"),
    ("xcode", "Xcode"),
    ("intellij", "IntelliJ IDEA"),
    ("android studio", "Android Studio"),
    ("docker desktop", "Docker"),
    ("orbstack", "OrbStack"),
    ("homebrew", "Homebrew"),
];

const WEB_UI_PORTS: &[u16] = &[
    3000, 3001, 3002, 4173, 4200, 4321, 5173, 5174, 5175, 7860, 8000, 8080, 8081, 8501, 8888, 9000,
];

const DATABASE_SIGNATURES: &[(&str, &str)] = &[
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
    ("duckdb", "DuckDB Session"),
];

const MODEL_SIGNATURES: &[(&str, &str)] = &[
    ("llama-server", "llama.cpp Model Runner"),
    ("llama_server", "llama.cpp Model Runner"),
    ("ollama", "Ollama Model Server"),
    ("omlx", "oMLX Model Server"),
    ("mlx_lm", "MLX Model Server"),
    ("lm studio", "LM Studio Server"),
    ("lms", "LM Studio Server"),
    ("vllm", "vLLM Model Server"),
    ("sglang", "SGLang Model Server"),
    ("comfyui", "ComfyUI Pipeline"),
    ("whisper", "Whisper Inference"),
];

pub fn classify(raw: &RawProcessSnapshot, git_branch: Option<&str>) -> ProcessClassification {
    let lower_name = raw.name.to_lowercase();
    let lower_path = raw.exec_path.to_lowercase();
    let lower_cmd = raw.cmdline.to_lowercase();
    let combined = format!("{lower_name} {lower_path} {lower_cmd}");

    let is_os_binary = SYSTEM_DAEMONS.contains(&lower_name.as_str())
        || lower_path.starts_with("/system/")
        || lower_path.starts_with("/usr/libexec/")
        || lower_path.starts_with("/usr/sbin/")
        || lower_path.starts_with("/sbin/")
        || lower_path.starts_with("c:\\windows\\system32\\");

    if is_os_binary
        && !combined.contains("python")
        && !combined.contains("node")
        && !combined.contains("ruby")
    {
        return ProcessClassification {
            friendly_name: raw.name.clone(),
            subtitle: "OS system service".to_string(),
            category: ResourceCategory::Worker,
            is_protected: true,
            is_system_process: true,
            is_persistent_daemon: true,
            is_relevant: false,
            service_manager: None,
            plain_purpose: "Operating system background service.".to_string(),
        };
    }

    if lower_name.contains("dockwatch") {
        return ProcessClassification {
            friendly_name: raw.name.clone(),
            subtitle: "DockWatch monitor".to_string(),
            category: ResourceCategory::Worker,
            is_protected: true,
            is_system_process: true,
            is_persistent_daemon: true,
            is_relevant: false,
            service_manager: None,
            plain_purpose: "DockWatch resource monitor itself.".to_string(),
        };
    }

    let (service_manager, brew_formula) = detect_service_manager(&lower_path, &lower_cmd, &raw.exec_path);

    // 1. Local AI models
    for (needle, label) in MODEL_SIGNATURES {
        if combined.contains(needle) {
            if *needle == "ollama"
                && lower_path.contains("ollama.app")
                && raw.listening_ports.contains(&54295)
            {
                return ProcessClassification {
                    friendly_name: "Ollama Desktop App".to_string(),
                    subtitle: "Ollama desktop interface".to_string(),
                    category: ResourceCategory::Server,
                    is_protected: false,
                    is_system_process: false,
                    is_persistent_daemon: true,
                    is_relevant: true,
                    service_manager: None,
                    plain_purpose: "Ollama Mac desktop chat app interface.".to_string(),
                };
            }

            let is_runner = (*needle == "llama-server" || *needle == "llama_server")
                && combined.contains("ollama");
            let display_label = if is_runner {
                "Ollama Model Runner"
            } else {
                *label
            };
            // Primary Ollama (11434) is an intentional persistent daemon; duplicate secondary Ollama ports (e.g. 11435) can be flagged if detached
            let is_primary_ollama =
                *needle == "ollama" && (raw.listening_ports.contains(&11434) || raw.listening_ports.is_empty());

            let detail = if is_runner {
                "Model runner managed by Ollama".to_string()
            } else if is_primary_ollama {
                "Local AI background daemon".to_string()
            } else {
                project_context(&raw.cwd, git_branch, "Local AI server")
            };

            let plain_purpose = if is_runner {
                "Active AI model engine spawned by Ollama to answer prompts."
            } else if is_primary_ollama {
                "Main local AI runtime waiting for requests (0 VRAM used while asleep)."
            } else if *needle == "ollama" {
                "Secondary Ollama server process. Safe to stop if leftover from another session."
            } else {
                "Local AI model inference server."
            };

            return ProcessClassification {
                friendly_name: display_label.to_string(),
                subtitle: detail,
                category: ResourceCategory::Model,
                is_protected: false,
                is_system_process: false,
                is_persistent_daemon: is_primary_ollama || is_runner,
                is_relevant: true,
                service_manager: service_manager.clone(),
                plain_purpose: plain_purpose.to_string(),
            };
        }
    }

    // 2. Databases & vector DBs
    for (needle, label) in DATABASE_SIGNATURES {
        if combined.contains(needle) {
            let folder = short_project_folder(&raw.cwd);
            let detail = if let Some(ref f) = brew_formula {
                if folder.is_empty() {
                    format!("Homebrew service ({f})")
                } else {
                    format!("Homebrew • {folder}")
                }
            } else if folder.is_empty() {
                "Local database engine".to_string()
            } else {
                format!("Data folder: {folder}")
            };
            return ProcessClassification {
                friendly_name: (*label).to_string(),
                subtitle: detail,
                category: ResourceCategory::Database,
                is_protected: true,
                is_system_process: false,
                is_persistent_daemon: true,
                is_relevant: true,
                service_manager: service_manager.clone(),
                plain_purpose: database_purpose(needle).to_string(),
            };
        }
    }

    // 3. Web UIs (require a listening port so tiny portless CLI helpers stay in Workers)
    const WEB_FRAMEWORKS: &[(&str, &str)] = &[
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
        ("webpack-dev-server", "Webpack Dev UI"),
    ];
    if !raw.listening_ports.is_empty() {
        for (needle, label) in WEB_FRAMEWORKS {
            if combined.contains(needle) {
                let folder = short_project_folder(&raw.cwd);
                let name_with_ctx = if folder.is_empty() {
                    (*label).to_string()
                } else {
                    format!("{label} ({})", last_segment(&folder))
                };
                return ProcessClassification {
                    friendly_name: name_with_ctx,
                    subtitle: project_context(&raw.cwd, git_branch, "Browser UI server"),
                    category: ResourceCategory::WebUI,
                    is_protected: false,
                    is_system_process: false,
                    is_persistent_daemon: false,
                    is_relevant: true,
                    service_manager: service_manager.clone(),
                    plain_purpose: "Local web frontend/notebook server. Click Open to view or Stop if you're done with that project.".to_string(),
                };
            }
        }
    }

    // 4. AI agent & MCP processes
    if lower_name == "claude" || lower_path.ends_with("/claude") || lower_path.ends_with("claude.exe")
    {
        let folder = short_project_folder(&raw.cwd);
        let title = if !folder.is_empty() {
            format!("Claude Agent ({})", last_segment(&folder))
        } else if !raw.listening_ports.is_empty() {
            "Claude Desktop Helper".to_string()
        } else {
            "Claude Agent Process".to_string()
        };
        return ProcessClassification {
            friendly_name: title,
            subtitle: project_context(&raw.cwd, git_branch, "Claude local listener"),
            category: ResourceCategory::Server,
            is_protected: false,
            is_system_process: false,
            is_persistent_daemon: false,
            is_relevant: true,
            service_manager: None,
            plain_purpose: "Claude AI coding session or helper. Safe to stop if that session/worktree is closed.".to_string(),
        };
    }

    if is_mcp_process(&lower_name, &lower_cmd)
        && (!raw.listening_ports.is_empty() || raw.rss_bytes >= 10 * 1024 * 1024)
    {
        let script = extract_entry_hint(&raw.cmdline).or_else(|| {
            let f = short_project_folder(&raw.cwd);
            if f.is_empty() { None } else { Some(last_segment(&f)) }
        });
        let title = match script {
            Some(hint) => format!("MCP Server ({hint})"),
            None => "MCP Tool Server".to_string(),
        };
        return ProcessClassification {
            friendly_name: title,
            subtitle: project_context(&raw.cwd, git_branch, "MCP tool server"),
            category: ResourceCategory::Server,
            is_protected: false,
            is_system_process: false,
            is_persistent_daemon: false,
            is_relevant: true,
            service_manager: None,
            plain_purpose: "AI tool/plugin connector (MCP) spawned for Claude, Cursor, or Codex.".to_string(),
        };
    }

    // 5. Intentional tool daemons (e.g., Android ADB always detaches to PPID 1 by design)
    if lower_name == "adb" {
        return ProcessClassification {
            friendly_name: "Android ADB Daemon".to_string(),
            subtitle: project_context(&raw.cwd, git_branch, "Android device bridge"),
            category: ResourceCategory::Server,
            is_protected: false,
            is_system_process: false,
            is_persistent_daemon: true,
            is_relevant: true,
            service_manager: None,
            plain_purpose: "Android phone/emulator USB bridge. Uses minimal RAM and stays ready silently.".to_string(),
        };
    }

    // 6. Generic listening servers
    if !raw.listening_ports.is_empty() {
        const DESKTOP_NOISE: &[&str] = &[
            "antigravity",
            "sidecar-web-server",
            "language_server",
            "wispr flow",
            "google chrome",
            "safari",
            "zoom.us",
            "slack",
            "spotify",
            "microsoft",
        ];
        if DESKTOP_NOISE
            .iter()
            .any(|n| lower_name.contains(n) || lower_path.contains(n))
        {
            return ProcessClassification {
                friendly_name: raw.name.clone(),
                subtitle: "Desktop app internal port".to_string(),
                category: ResourceCategory::Worker,
                is_protected: true,
                is_system_process: true,
                is_persistent_daemon: true,
                is_relevant: false,
                service_manager: None,
                plain_purpose: "Internal helper port owned by an open desktop app.".to_string(),
            };
        }

        let is_ui = raw
            .listening_ports
            .iter()
            .any(|p| WEB_UI_PORTS.contains(p))
            || combined.contains("http.server")
            || (combined.contains("--port") && combined.contains("dev"));

        let runtime = detect_runtime_label(&lower_name, &combined);
        let category = if is_ui {
            ResourceCategory::WebUI
        } else {
            ResourceCategory::Server
        };
        let suffix = extract_entry_hint(&raw.cmdline).or_else(|| {
            let f = short_project_folder(&raw.cwd);
            if f.is_empty() { None } else { Some(last_segment(&f)) }
        });
        let base = if is_ui {
            format!("{runtime} Web UI")
        } else {
            format!("{runtime} Server")
        };
        let friendly = match suffix {
            Some(hint) if !base.to_lowercase().contains(&hint.to_lowercase()) => {
                format!("{base} ({hint})")
            }
            _ => base,
        };

        return ProcessClassification {
            friendly_name: friendly,
            subtitle: project_context(&raw.cwd, git_branch, category.simple_label()),
            category,
            is_protected: false,
            is_system_process: false,
            is_persistent_daemon: false,
            is_relevant: true,
            service_manager: service_manager.clone(),
            plain_purpose: if is_ui {
                "Local browser UI dev server. Stop if that project is finished."
            } else {
                "Local HTTP/API server holding a network port open. Safe to stop if leftover from an old terminal."
            }
            .to_string(),
        };
    }

    // 7. Background / orphaned dev workers
    let is_dev_runtime = lower_name.starts_with("python")
        || lower_name == "node"
        || lower_name == "node.exe"
        || lower_name == "bun"
        || lower_name == "deno"
        || lower_name == "uv"
        || lower_name == "ruby"
        || (lower_name.contains("chrome") && combined.contains("headless"))
        || lower_name.contains("playwright")
        || lower_name.contains("tsserver")
        || combined.contains("uvicorn")
        || combined.contains("gunicorn")
        || combined.contains("celery");

    let is_orphan = raw.ppid <= 1;
    let large_ram = raw.rss_bytes >= 150 * 1024 * 1024;
    if is_dev_runtime
        && (is_orphan || large_ram || combined.contains("headless") || combined.contains("mcp"))
    {
        let runtime = detect_runtime_label(&lower_name, &combined);
        let hint = extract_entry_hint(&raw.cmdline).or_else(|| {
            let f = short_project_folder(&raw.cwd);
            if f.is_empty() { None } else { Some(last_segment(&f)) }
        });
        let friendly = match hint {
            Some(h) => format!("{runtime} ({h})"),
            None => format!("{runtime} Worker"),
        };
        let is_gui_bundle = lower_path.contains(".app/contents/macos/")
            && !combined.contains("headless")
            && !combined.contains("helper");
        let fallback = if is_orphan {
            "Background worker"
        } else {
            "Active worker"
        };
        return ProcessClassification {
            friendly_name: friendly,
            subtitle: project_context(&raw.cwd, git_branch, fallback),
            category: ResourceCategory::Worker,
            is_protected: false,
            is_system_process: false,
            is_persistent_daemon: is_gui_bundle,
            is_relevant: true,
            service_manager,
            plain_purpose: if is_orphan {
                "Original terminal closed and left this worker behind. Usually safe to stop."
            } else {
                "Active background dev script or worker."
            }
            .to_string(),
        };
    }

    ProcessClassification {
        friendly_name: raw.name.clone(),
        subtitle: "Background process".to_string(),
        category: ResourceCategory::Worker,
        is_protected: false,
        is_system_process: true,
        is_persistent_daemon: false,
        is_relevant: false,
        service_manager: None,
        plain_purpose: "System or desktop background process.".to_string(),
    }
}

pub fn detect_spawner(ancestors: &[(String, String, String)]) -> Option<String> {
    for (name, path, cmd) in ancestors {
        let text = format!("{name} {path} {cmd}").to_lowercase();
        for (needle, label) in KNOWN_APPS {
            if text.contains(needle) {
                return Some((*label).to_string());
            }
        }
    }
    None
}

pub fn detect_app_label(name: &str, path: &str, cmd: &str) -> String {
    let text = format!("{name} {path} {cmd}").to_lowercase();
    for (needle, label) in KNOWN_APPS {
        if text.contains(needle) {
            return (*label).to_string();
        }
    }
    name.to_string()
}

pub fn read_git_branch(cwd: &str) -> Option<String> {
    if cwd.is_empty() || cwd == "/" {
        return None;
    }
    let mut current = PathBuf::from(cwd);
    for _ in 0..6 {
        let head = current.join(".git").join("HEAD");
        if let Ok(content) = std::fs::read_to_string(&head) {
            let trimmed = content.trim();
            if let Some(branch) = trimmed.strip_prefix("ref: refs/heads/") {
                return Some(branch.to_string());
            }
            if trimmed.len() >= 7 {
                return Some(trimmed[..7].to_string());
            }
        }
        if !current.pop() {
            break;
        }
    }
    None
}

fn is_mcp_process(lower_name: &str, lower_cmd: &str) -> bool {
    lower_name.contains("mcp")
        || lower_cmd.contains("modelcontextprotocol")
        || lower_cmd.contains("fastmcp")
        || lower_cmd.contains("mcp-server")
        || lower_cmd.contains("mcp_server")
        || lower_cmd.contains(" --mcp")
}

fn extract_entry_hint(cmdline: &str) -> Option<String> {
    let tokens: Vec<&str> = cmdline.split_whitespace().collect();
    for (idx, tok) in tokens.iter().enumerate() {
        if (*tok == "-m" || *tok == "--app") && idx + 1 < tokens.len() {
            let next = tokens[idx + 1].trim_matches(|c| c == '"' || c == '\'');
            if !next.is_empty() && !next.starts_with('-') {
                return Some(next.chars().take(20).collect());
            }
        }
        if idx > 0 && !tok.starts_with('-') {
            let cleaned = tok.trim_matches(|c| c == '"' || c == '\'');
            if cleaned.ends_with(".py")
                || cleaned.ends_with(".ts")
                || cleaned.ends_with(".js")
                || cleaned.ends_with(".mjs")
            {
                let base = Path::new(cleaned)
                    .file_name()
                    .and_then(|s| s.to_str())
                    .unwrap_or(cleaned);
                if base != "index.js" && base != "cli.js" {
                    return Some(base.chars().take(20).collect());
                }
            }
        }
    }
    None
}

fn last_segment(folder: &str) -> String {
    folder
        .rsplit('/')
        .next()
        .unwrap_or(folder)
        .chars()
        .take(18)
        .collect()
}

fn detect_runtime_label(lower_name: &str, combined: &str) -> String {
    if combined.contains("uvicorn") || combined.contains("fastapi") {
        return "FastAPI".to_string();
    }
    if combined.contains("flask") {
        return "Flask".to_string();
    }
    if combined.contains("django") {
        return "Django".to_string();
    }
    if combined.contains("express") {
        return "Express".to_string();
    }
    if combined.contains("nest") {
        return "NestJS".to_string();
    }
    if lower_name.starts_with("python") {
        return "Python".to_string();
    }
    if lower_name.starts_with("node") {
        return "Node".to_string();
    }
    if lower_name == "bun" {
        return "Bun".to_string();
    }
    if lower_name == "deno" {
        return "Deno".to_string();
    }
    if lower_name == "dart" {
        return "Dart".to_string();
    }
    if lower_name == "adb" {
        return "Android ADB".to_string();
    }
    if lower_name.contains("chrome") {
        return "Headless Chrome".to_string();
    }
    if lower_name == "ruby" {
        return "Ruby".to_string();
    }
    let mut chars = lower_name.chars();
    match chars.next() {
        Some(first) => first.to_uppercase().to_string() + chars.as_str(),
        None => "App".to_string(),
    }
}

fn short_project_folder(cwd: &str) -> String {
    if cwd.is_empty() || cwd == "/" {
        return String::new();
    }
    let p = Path::new(cwd);
    let last = p.file_name().and_then(|s| s.to_str()).unwrap_or("");
    let parent = p
        .parent()
        .and_then(|x| x.file_name())
        .and_then(|s| s.to_str())
        .unwrap_or("");
    if parent.is_empty() || parent == "/" || parent == "Users" || parent == "home" {
        last.to_string()
    } else {
        format!("{parent}/{last}")
    }
}

fn project_context(cwd: &str, git_branch: Option<&str>, fallback: &str) -> String {
    let folder = short_project_folder(cwd);
    match (!folder.is_empty(), git_branch) {
        (true, Some(branch)) if !branch.is_empty() => format!("{folder} ({branch})"),
        (true, _) => folder,
        _ => fallback.to_string(),
    }
}
