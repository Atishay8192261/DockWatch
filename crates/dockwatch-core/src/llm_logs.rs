use crate::models::LLMRunMetric;
use chrono::{DateTime, Local, NaiveDateTime, TimeZone};
use std::fs::File;
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::{SystemTime, UNIX_EPOCH};

#[derive(Debug, Clone)]
pub struct OllamaLogResult {
    pub runs: Vec<LLMRunMetric>,
    pub active_streaming_tok_per_sec: Option<f64>,
    pub last_observed_model_name: Option<String>,
    pub log_path: Option<String>,
}

#[derive(Debug, Default)]
struct PendingSlotTiming {
    task_id: String,
    context_size: Option<i64>,
    prefix_cache_ratio: Option<f64>,
    prompt_tokens: i64,
    generated_tokens: i64,
    prefill_ms: f64,
    prefill_tok_per_sec: f64,
    decode_ms: f64,
    decode_tok_per_sec: f64,
    total_ms: f64,
}

#[derive(Debug)]
struct ParserState {
    last_offset: u64,
    cached_runs: Vec<LLMRunMetric>,
    current_model_name: String,
    pending: Option<PendingSlotTiming>,
    latest_streaming_tok_per_sec: Option<f64>,
    latest_streaming_updated_at: Option<f64>,
}

impl Default for ParserState {
    fn default() -> Self {
        Self {
            last_offset: 0,
            cached_runs: Vec::new(),
            current_model_name: "Local Model".to_string(),
            pending: None,
            latest_streaming_tok_per_sec: None,
            latest_streaming_updated_at: None,
        }
    }
}

pub struct OllamaLogParser {
    log_dirs: Vec<PathBuf>,
    state: Mutex<ParserState>,
}

impl Default for OllamaLogParser {
    fn default() -> Self {
        let mut dirs = Vec::new();
        if let Some(home) = dirs::home_dir() {
            dirs.push(home.join(".ollama").join("logs"));
            dirs.push(home.join(".local/share/ollama/logs"));
        }
        if let Some(local_data) = dirs::data_local_dir() {
            dirs.push(local_data.join("Ollama").join("logs"));
        }
        Self::new(dirs)
    }
}

impl OllamaLogParser {
    pub fn new(log_dirs: Vec<PathBuf>) -> Self {
        Self {
            log_dirs,
            state: Mutex::new(ParserState::default()),
        }
    }

    pub fn read_updates(&self, max_runs: usize) -> OllamaLogResult {
        let mut state = self.state.lock().unwrap_or_else(|e| e.into_inner());
        let Some(server_log) = self.locate_server_log() else {
            return OllamaLogResult {
                runs: state.cached_runs.iter().take(max_runs).cloned().collect(),
                active_streaming_tok_per_sec: None,
                last_observed_model_name: None,
                log_path: None,
            };
        };

        let meta_len = std::fs::metadata(&server_log).map(|m| m.len()).unwrap_or(0);
        if meta_len < state.last_offset {
            state.last_offset = 0;
            state.cached_runs.clear();
            state.pending = None;
        }
        if state.last_offset == 0 && meta_len > 10_000_000 {
            state.last_offset = meta_len - 10_000_000;
        }

        if meta_len > state.last_offset
            && let Ok(mut file) = File::open(&server_log)
            && file.seek(SeekFrom::Start(state.last_offset)).is_ok()
        {
            let mut buf = Vec::new();
            if file.read_to_end(&mut buf).is_ok() {
                state.last_offset += buf.len() as u64;
                let text = String::from_utf8_lossy(&buf);
                parse_lines_into(&text, &mut state);
            }
        }

        let now = now_epoch_sec();
        if let Some(updated) = state.latest_streaming_updated_at
            && now - updated > 6.0
        {
            state.latest_streaming_tok_per_sec = None;
        }

        let mut runs = state.cached_runs.clone();
        runs.sort_by(|a, b| b.timestamp.total_cmp(&a.timestamp));
        runs.truncate(max_runs);

        OllamaLogResult {
            runs,
            active_streaming_tok_per_sec: state.latest_streaming_tok_per_sec,
            last_observed_model_name: Some(state.current_model_name.clone()),
            log_path: Some(server_log.to_string_lossy().to_string()),
        }
    }

    pub fn parse_str(log_text: &str, default_model_name: &str) -> Vec<LLMRunMetric> {
        let mut state = ParserState {
            current_model_name: default_model_name.to_string(),
            ..Default::default()
        };
        parse_lines_into(log_text, &mut state);
        state
            .cached_runs
            .sort_by(|a, b| b.timestamp.total_cmp(&a.timestamp));
        state.cached_runs
    }

    fn locate_server_log(&self) -> Option<PathBuf> {
        for dir in &self.log_dirs {
            let candidate = dir.join("server.log");
            if Path::new(&candidate).exists() {
                return Some(candidate);
            }
        }
        None
    }
}

fn parse_lines_into(text: &str, state: &mut ParserState) {
    let mut last_ts = now_epoch_sec();
    let mut seq_counter: u64 = 0;

    for raw_line in text.lines() {
        let line = raw_line.trim();
        if line.is_empty() {
            continue;
        }

        if let Some(rest) = line.strip_prefix("time=")
            && let Some((ts_str, _)) = rest.split_once(' ')
            && let Ok(dt) = DateTime::parse_from_rfc3339(ts_str)
        {
            last_ts = dt.timestamp() as f64 + (dt.timestamp_subsec_millis() as f64 / 1000.0);
        }

        if line.contains("general.architecture")
            && let Some((_, val)) = line.split_once(" = ")
        {
            let arch = val.trim();
            if !arch.is_empty() && !arch.eq_ignore_ascii_case("n/a") {
                state.current_model_name = arch.to_string();
            }
        }

        if line.contains("print_info: model type")
            && let Some((_, val)) = line.split_once(" = ")
        {
            let size_tag = val.trim();
            if !size_tag.is_empty()
                && !size_tag.eq_ignore_ascii_case("n/a")
                && !state.current_model_name.contains(size_tag)
            {
                state.current_model_name = format!("{} ({size_tag})", state.current_model_name);
            }
        }

        if line.contains("general.name")
            && let Some((_, val)) = line.split_once(" = ")
        {
            let name = val.trim();
            let lower = name.to_lowercase();
            if !name.is_empty() && lower != "n/a" && lower != "none" && lower != "unknown" {
                state.current_model_name = name.to_string();
            }
        }

        if line.contains("f_keep = ")
            && let Some(val) = extract_f64_after("f_keep = ", line)
        {
            let pending = state.pending.get_or_insert_with(|| PendingSlotTiming {
                task_id: format!("t{seq_counter}"),
                ..Default::default()
            });
            pending.prefix_cache_ratio = Some(val);
        }

        if line.contains("new prompt, n_ctx_slot = ") {
            let tid = extract_task_id(line).unwrap_or_else(|| format!("t{seq_counter}"));
            let pending = state.pending.get_or_insert_with(PendingSlotTiming::default);
            pending.task_id = tid;
            pending.context_size = extract_i64_after("n_ctx_slot = ", line);
        }

        if line.contains("slot print_timing:")
            && line.contains("tg = ")
            && let Some(tg) = extract_f64_after("tg = ", line)
        {
            state.latest_streaming_tok_per_sec = Some(tg);
            state.latest_streaming_updated_at = Some(now_epoch_sec());
        }

        if line.contains("prompt eval time = ") {
            let tid = extract_task_id(line).unwrap_or_else(|| format!("t{seq_counter}"));
            let pending = state.pending.get_or_insert_with(PendingSlotTiming::default);
            pending.task_id = tid;
            pending.prefill_ms = extract_f64_after("prompt eval time = ", line).unwrap_or(0.0);
            pending.prompt_tokens = extract_i64_after(" / ", line).unwrap_or(0);
            pending.prefill_tok_per_sec =
                extract_f64_before(" tokens per second", line).unwrap_or(0.0);
        }

        if line.contains("eval time = ") && !line.contains("prompt eval time = ") {
            let tid = extract_task_id(line).unwrap_or_else(|| format!("t{seq_counter}"));
            let pending = state.pending.get_or_insert_with(PendingSlotTiming::default);
            if pending.task_id.is_empty() {
                pending.task_id = tid;
            }
            pending.decode_ms = extract_f64_after("eval time = ", line).unwrap_or(0.0);
            pending.generated_tokens = extract_i64_after(" / ", line).unwrap_or(0);
            pending.decode_tok_per_sec =
                extract_f64_before(" tokens per second", line).unwrap_or(0.0);
        }

        if line.contains("total time = ")
            && let Some(ref mut pending) = state.pending
        {
            pending.total_ms = extract_f64_after("total time = ", line)
                .unwrap_or(pending.prefill_ms + pending.decode_ms);
        }

        if let Some(after_gin) = line.strip_prefix("[GIN] ") {
            let parts: Vec<&str> = after_gin.split('|').map(str::trim).collect();
            if parts.len() < 5 {
                continue;
            }
            let req_ts = parse_gin_timestamp(parts[0]).unwrap_or(last_ts);
            last_ts = req_ts;
            let endpoint_raw = parts[4];
            let is_inference = endpoint_raw.contains("/chat")
                || endpoint_raw.contains("/generate")
                || endpoint_raw.contains("/responses")
                || endpoint_raw.contains("/completions")
                || endpoint_raw.contains("/messages");

            if !is_inference {
                continue;
            }

            let endpoint_clean = endpoint_raw
                .replace("POST", "")
                .replace('"', "")
                .trim()
                .to_string();

            if let Some(pending) = state.pending.take()
                && (pending.prompt_tokens > 0 || pending.generated_tokens > 0)
            {
                seq_counter += 1;
                let total_ms = if pending.total_ms > 0.0 {
                    pending.total_ms
                } else {
                    pending.prefill_ms + pending.decode_ms
                };
                state.cached_runs.push(LLMRunMetric {
                    id: format!("{}-{}-{}", pending.task_id, req_ts as i64, seq_counter),
                    timestamp: req_ts,
                    model_name: state.current_model_name.clone(),
                    endpoint: if endpoint_clean.is_empty() {
                        "/api/chat".to_string()
                    } else {
                        endpoint_clean
                    },
                    prompt_tokens: pending.prompt_tokens,
                    generated_tokens: pending.generated_tokens,
                    prefill_ms: pending.prefill_ms,
                    prefill_tokens_per_sec: pending.prefill_tok_per_sec,
                    decode_ms: pending.decode_ms,
                    decode_tokens_per_sec: pending.decode_tok_per_sec,
                    total_ms,
                    prefix_cache_ratio: pending.prefix_cache_ratio,
                    context_size: pending.context_size,
                });
                if state.cached_runs.len() > 200 {
                    let excess = state.cached_runs.len() - 200;
                    state.cached_runs.drain(0..excess);
                }
                state.latest_streaming_tok_per_sec = None;
            }
        }
    }
}

fn parse_gin_timestamp(raw: &str) -> Option<f64> {
    let naive = NaiveDateTime::parse_from_str(raw.trim(), "%Y/%m/%d - %H:%M:%S").ok()?;
    let dt = Local.from_local_datetime(&naive).single()?;
    Some(dt.timestamp() as f64)
}

fn extract_task_id(line: &str) -> Option<String> {
    let idx = line.find("task ")?;
    let rest = &line[idx + 5..];
    let digits: String = rest.chars().take_while(|c| c.is_ascii_digit()).collect();
    if digits.is_empty() { None } else { Some(digits) }
}

fn extract_f64_after(prefix: &str, line: &str) -> Option<f64> {
    let idx = line.find(prefix)?;
    let rest = line[idx + prefix.len()..].trim_start();
    let num: String = rest
        .chars()
        .take_while(|c| c.is_ascii_digit() || *c == '.' || *c == '-')
        .collect();
    num.parse().ok()
}

fn extract_i64_after(prefix: &str, line: &str) -> Option<i64> {
    let idx = line.find(prefix)?;
    let rest = line[idx + prefix.len()..].trim_start();
    let num: String = rest.chars().take_while(|c| c.is_ascii_digit()).collect();
    num.parse().ok()
}

fn extract_f64_before(marker: &str, line: &str) -> Option<f64> {
    let idx = line.find(marker)?;
    let prefix = line[..idx].trim_end();
    let token = prefix
        .split(|c: char| c == ',' || c == '(' || c.is_whitespace())
        .next_back()?;
    token.parse().ok()
}

fn now_epoch_sec() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs_f64())
        .unwrap_or(0.0)
}
