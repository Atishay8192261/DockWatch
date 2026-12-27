use crate::models::{LoadedLLMModel, ResourceCategory, TrackedResource};
use chrono::DateTime;
use serde::Deserialize;
use std::collections::{HashMap, HashSet};
use std::sync::Mutex;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

pub struct LLMClient {
    agent: ureq::Agent,
    loaded_since: Mutex<HashMap<String, f64>>,
}

impl Default for LLMClient {
    fn default() -> Self {
        let config = ureq::Agent::config_builder()
            .timeout_global(Some(Duration::from_millis(1200)))
            .build();
        Self {
            agent: config.into(),
            loaded_since: Mutex::new(HashMap::new()),
        }
    }
}

impl LLMClient {
    /// Probes ONLY already-listening ports discovered by ProcessScanner. Never wakes stopped servers.
    pub fn fetch_loaded_models(&self, resources: &[TrackedResource]) -> Vec<LoadedLLMModel> {
        let mut loaded = Vec::new();
        let now_epoch = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_secs_f64())
            .unwrap_or(0.0);

        for res in resources {
            if res.category != ResourceCategory::Model || res.ports.is_empty() {
                continue;
            }
            let lower = res.friendly_name.to_lowercase();
            for &port in &res.ports {
                if lower.contains("ollama") {
                    let url = format!("http://127.0.0.1:{port}/api/ps");
                    if let Ok(mut resp) = self.agent.get(&url).call()
                        && let Ok(body) = resp.body_mut().read_to_string()
                        && let Ok(parsed) = serde_json::from_str::<OllamaPSResponse>(&body)
                    {
                        for m in parsed.models {
                            let model_id = format!("ollama:{port}:{}", m.name);
                            let expires_at = m
                                .expires_at
                                .as_deref()
                                .and_then(|s| DateTime::parse_from_rfc3339(s).ok())
                                .map(|d| d.timestamp() as f64);
                            let first_loaded = self.record_first_loaded(&model_id, now_epoch);
                            loaded.push(LoadedLLMModel {
                                id: model_id,
                                name: m.name,
                                runtime: "Ollama".to_string(),
                                port,
                                size_bytes: m.size.unwrap_or(0),
                                vram_bytes: m.size_vram.or(m.size).unwrap_or(0),
                                parameter_size: m.details.as_ref().and_then(|d| d.parameter_size.clone()),
                                quantization: m
                                    .details
                                    .as_ref()
                                    .and_then(|d| d.quantization_level.clone()),
                                context_length: m.context_length,
                                expires_at,
                                started_at: Some(first_loaded),
                                pid: Some(res.pid),
                            });
                        }
                    }
                } else if lower.contains("omlx")
                    || lower.contains("lm studio")
                    || lower.contains("llama")
                    || lower.contains("vllm")
                {
                    let url = format!("http://127.0.0.1:{port}/v1/models");
                    if let Ok(mut resp) = self.agent.get(&url).call()
                        && let Ok(body) = resp.body_mut().read_to_string()
                        && let Ok(parsed) = serde_json::from_str::<OpenAIModelsResponse>(&body)
                    {
                        for m in parsed.data {
                            let model_id = format!("openai:{port}:{}", m.id);
                            let first_loaded = self.record_first_loaded(&model_id, now_epoch);
                            loaded.push(LoadedLLMModel {
                                id: model_id,
                                name: m.id,
                                runtime: res.friendly_name.clone(),
                                port,
                                size_bytes: res.rss_bytes,
                                vram_bytes: res.rss_bytes,
                                parameter_size: None,
                                quantization: None,
                                context_length: None,
                                expires_at: None,
                                started_at: Some(first_loaded),
                                pid: Some(res.pid),
                            });
                        }
                    }
                }
            }
        }

        // Forget unloaded models so next load starts uptime at 0s
        let active_ids: HashSet<&str> = loaded.iter().map(|m| m.id.as_str()).collect();
        if let Ok(mut map) = self.loaded_since.lock() {
            map.retain(|k, _| active_ids.contains(k.as_str()));
        }

        loaded
    }

    fn record_first_loaded(&self, model_id: &str, now_epoch: f64) -> f64 {
        let mut map = self.loaded_since.lock().unwrap_or_else(|e| e.into_inner());
        *map.entry(model_id.to_string()).or_insert(now_epoch)
    }

    pub fn unload_ollama_model(&self, model_name: &str, port: u16) -> bool {
        let url = format!("http://127.0.0.1:{port}/api/generate");
        let payload = serde_json::json!({
            "model": model_name,
            "keep_alive": 0
        });
        let Ok(body) = serde_json::to_string(&payload) else {
            return false;
        };
        match self
            .agent
            .post(&url)
            .header("Content-Type", "application/json")
            .send(body)
        {
            Ok(resp) => resp.status().as_u16() < 300,
            Err(_) => false,
        }
    }
}

#[derive(Deserialize)]
struct OllamaPSResponse {
    models: Vec<OllamaPSModel>,
}

#[derive(Deserialize)]
struct OllamaPSModel {
    name: String,
    size: Option<u64>,
    size_vram: Option<u64>,
    expires_at: Option<String>,
    context_length: Option<i64>,
    details: Option<OllamaPSDetails>,
}

#[derive(Deserialize)]
struct OllamaPSDetails {
    parameter_size: Option<String>,
    quantization_level: Option<String>,
}

#[derive(Deserialize)]
struct OpenAIModelsResponse {
    data: Vec<OpenAIModelEntry>,
}

#[derive(Deserialize)]
struct OpenAIModelEntry {
    id: String,
}
