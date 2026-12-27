pub mod classifier;
pub mod ledger;
pub mod llm_client;
pub mod llm_logs;
pub mod local_chats;
pub mod models;
pub mod scanner;
pub mod sockets;
pub mod terminator;

use llm_client::LLMClient;
use llm_logs::OllamaLogParser;
use local_chats::LocalChatStore;
use models::{LocalAISnapshot, TrackedResource};
use scanner::ProcessScanner;
use std::ffi::{CStr, CString};
use std::os::raw::c_char;
use std::sync::OnceLock;

pub struct DockWatchEngine {
    scanner: ProcessScanner,
    log_parser: OllamaLogParser,
    llm_client: LLMClient,
    chat_store: LocalChatStore,
}

impl Default for DockWatchEngine {
    fn default() -> Self {
        Self {
            scanner: ProcessScanner::default(),
            log_parser: OllamaLogParser::default(),
            llm_client: LLMClient::default(),
            chat_store: LocalChatStore::default(),
        }
    }
}

impl DockWatchEngine {
    pub fn scan(&self, include_system: bool) -> Vec<TrackedResource> {
        self.scanner.scan(include_system)
    }

    pub fn local_ai_snapshot(&self, resources: &[TrackedResource]) -> LocalAISnapshot {
        let log_res = self.log_parser.read_updates(40);
        let loaded = self.llm_client.fetch_loaded_models(resources);
        let chats = self.chat_store.read_recent_ollama_chats(20);
        LocalAISnapshot {
            loaded_models: loaded,
            recent_runs: log_res.runs,
            local_chats: chats,
            active_streaming_tok_per_sec: log_res.active_streaming_tok_per_sec,
            server_log_path: log_res.log_path,
        }
    }

    pub fn unload_model(&self, model_name: &str, port: u16) -> bool {
        self.llm_client.unload_ollama_model(model_name, port)
    }
}

fn shared_engine() -> &'static DockWatchEngine {
    static ENGINE: OnceLock<DockWatchEngine> = OnceLock::new();
    ENGINE.get_or_init(DockWatchEngine::default)
}

fn into_c_str(json: String) -> *mut c_char {
    match CString::new(json) {
        Ok(c) => c.into_raw(),
        Err(_) => CString::new("[]").unwrap().into_raw(),
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn dw_rust_scan_json(include_system: bool) -> *mut c_char {
    let items = shared_engine().scan(include_system);
    let json = serde_json::to_string(&items).unwrap_or_else(|_| "[]".to_string());
    into_c_str(json)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn dw_rust_local_ai_json(resources_json: *const c_char) -> *mut c_char {
    let resources: Vec<TrackedResource> = if resources_json.is_null() {
        Vec::new()
    } else {
        let raw = unsafe { CStr::from_ptr(resources_json) };
        raw.to_str()
            .ok()
            .and_then(|s| serde_json::from_str(s).ok())
            .unwrap_or_default()
    };
    let snap = shared_engine().local_ai_snapshot(&resources);
    let json = serde_json::to_string(&snap).unwrap_or_else(|_| "{}".to_string());
    into_c_str(json)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn dw_rust_stop_batch_json(
    ids_json: *const c_char,
    force: bool,
) -> *mut c_char {
    let ids: Vec<String> = if ids_json.is_null() {
        Vec::new()
    } else {
        let raw = unsafe { CStr::from_ptr(ids_json) };
        raw.to_str()
            .ok()
            .and_then(|s| serde_json::from_str(s).ok())
            .unwrap_or_default()
    };
    if ids.is_empty() {
        return into_c_str("[]".to_string());
    }
    let live = shared_engine().scan(true);
    let targets: Vec<TrackedResource> = live.into_iter().filter(|r| ids.contains(&r.id)).collect();
    let results = terminator::stop_batch(&targets, force);
    let json = serde_json::to_string(&results).unwrap_or_else(|_| "[]".to_string());
    into_c_str(json)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn dw_rust_unload_model(model_name: *const c_char, port: u16) -> bool {
    if model_name.is_null() {
        return false;
    }
    let raw = unsafe { CStr::from_ptr(model_name) };
    let Ok(name) = raw.to_str() else {
        return false;
    };
    shared_engine().unload_model(name, port)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn dw_rust_free_str(ptr: *mut c_char) {
    if !ptr.is_null() {
        unsafe {
            let _ = CString::from_raw(ptr);
        }
    }
}
