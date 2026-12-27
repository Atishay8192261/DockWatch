use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub enum ResourceCategory {
    #[serde(rename = "Models")]
    Model,
    #[serde(rename = "Databases")]
    Database,
    #[serde(rename = "Web UI")]
    WebUI,
    #[serde(rename = "Servers")]
    Server,
    #[serde(rename = "Workers")]
    Worker,
}

impl ResourceCategory {
    pub fn simple_label(self) -> &'static str {
        match self {
            Self::Model => "Local AI",
            Self::Database => "Database",
            Self::WebUI => "Local Web UI",
            Self::Server => "Server / API",
            Self::Worker => "Background Task",
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct RawProcessSnapshot {
    pub pid: i32,
    pub ppid: i32,
    pub start_epoch_sec: f64,
    pub rss_bytes: u64,
    pub cpu_total_ms: u64,
    pub name: String,
    pub exec_path: String,
    pub cwd: String,
    pub cmdline: String,
    pub listening_ports: Vec<u16>,
    pub established_remote_ports: Vec<u16>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct OwnershipRecord {
    pub identity_key: String,
    pub spawned_by: Option<String>,
    pub last_client_app: Option<String>,
    pub first_seen_at: f64,
    pub last_active_at: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct TrackedResource {
    pub id: String,
    pub pid: i32,
    pub ppid: i32,
    pub friendly_name: String,
    pub subtitle: String,
    pub category: ResourceCategory,
    pub ports: Vec<u16>,
    pub primary_port: Option<u16>,
    pub start_date: f64,
    pub rss_bytes: u64,
    pub is_orphaned: bool,
    pub is_protected: bool,
    pub is_system_process: bool,
    pub is_persistent_daemon: bool,
    pub is_docker_container: bool,
    #[serde(rename = "dockerContainerID")]
    pub docker_container_id: Option<String>,
    pub active_client_count: usize,
    pub spawned_by: Option<String>,
    pub last_client_app: Option<String>,
    pub last_active_at: f64,
    pub working_directory: String,
    pub git_branch: Option<String>,
    pub command_line: String,
    #[serde(rename = "childPIDs")]
    pub child_pids: Vec<i32>,
    pub service_manager: Option<String>,
    pub plain_purpose: String,
}

impl TrackedResource {
    pub fn age_days(&self, now_epoch_sec: f64) -> f64 {
        (now_epoch_sec - self.start_date).max(0.0) / 86_400.0
    }

    /// Unified rule across core, CLI, TUI, and macOS app:
    /// true when detached (non-DB/non-daemon) OR idle >= 6 days with zero active clients.
    pub fn needs_attention(&self, now_epoch_sec: f64) -> bool {
        if self.is_protected
            || self.is_persistent_daemon
            || self.category == ResourceCategory::Database
        {
            return false;
        }
        self.is_orphaned || (self.age_days(now_epoch_sec) >= 6.0 && self.active_client_count == 0)
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct LoadedLLMModel {
    pub id: String,
    pub name: String,
    pub runtime: String,
    pub port: u16,
    pub size_bytes: u64,
    pub vram_bytes: u64,
    pub parameter_size: Option<String>,
    pub quantization: Option<String>,
    pub context_length: Option<i64>,
    pub expires_at: Option<f64>,
    pub started_at: Option<f64>,
    pub pid: Option<i32>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct LLMRunMetric {
    pub id: String,
    pub timestamp: f64,
    pub model_name: String,
    pub endpoint: String,
    pub prompt_tokens: i64,
    pub generated_tokens: i64,
    pub prefill_ms: f64,
    pub prefill_tokens_per_sec: f64,
    pub decode_ms: f64,
    pub decode_tokens_per_sec: f64,
    pub total_ms: f64,
    pub prefix_cache_ratio: Option<f64>,
    pub context_size: Option<i64>,
}

impl LLMRunMetric {
    pub fn ttft_seconds(&self) -> f64 {
        self.prefill_ms / 1000.0
    }

    pub fn speed_label(&self) -> &'static str {
        if self.decode_tokens_per_sec >= 35.0 {
            "Very Fast"
        } else if self.decode_tokens_per_sec >= 18.0 {
            "Smooth"
        } else if self.decode_tokens_per_sec >= 8.0 {
            "Steady"
        } else {
            "Slow"
        }
    }

    pub fn wait_label(&self) -> &'static str {
        let s = self.ttft_seconds();
        if s <= 1.0 {
            "Instant"
        } else if s <= 3.0 {
            "Quick"
        } else if s <= 8.0 {
            "Thinking"
        } else {
            "Heavy Prompt"
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct LocalChatSummary {
    pub id: String,
    pub title: String,
    pub model_name: String,
    pub message_count: i64,
    pub last_updated_at: f64,
    pub last_preview: String,
    pub source: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct LocalAISnapshot {
    pub loaded_models: Vec<LoadedLLMModel>,
    pub recent_runs: Vec<LLMRunMetric>,
    pub local_chats: Vec<LocalChatSummary>,
    pub active_streaming_tok_per_sec: Option<f64>,
    pub server_log_path: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct TerminationResult {
    #[serde(rename = "resourceID")]
    pub resource_id: String,
    pub succeeded: bool,
    pub message: String,
}
