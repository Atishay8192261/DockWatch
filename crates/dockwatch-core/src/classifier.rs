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
        };
    }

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

            return ProcessClassification {
                friendly_name: display_label.to_string(),
                subtitle: detail,
                category: ResourceCategory::Model,
                is_protected: false,
                is_system_process: false,
                is_persistent_daemon: is_primary_ollama || is_runner,
                is_relevant: true,
            };
        }
    }

    // 2. Databases & vector DBs
    for (needle, label) in DATABASE_SIGNATURES {
        if combined.contains(needle) {
            let folder = short_project_folder(&raw.cwd);
            let detail = if folder.is_empty() {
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
