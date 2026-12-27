use crate::models::LocalChatSummary;
use chrono::{DateTime, NaiveDateTime, Utc};
use rusqlite::{Connection, OpenFlags, params};
use std::path::PathBuf;
use std::time::{SystemTime, UNIX_EPOCH};

pub struct LocalChatStore {
    db_candidates: Vec<PathBuf>,
}

impl Default for LocalChatStore {
    fn default() -> Self {
        let mut candidates = Vec::new();
        if let Some(data_local) = dirs::data_local_dir() {
            candidates.push(data_local.join("Ollama").join("db.sqlite"));
        }
        if let Some(data_dir) = dirs::data_dir() {
            candidates.push(data_dir.join("Ollama").join("db.sqlite"));
        }
        if let Some(cfg_dir) = dirs::config_dir() {
            candidates.push(cfg_dir.join("Ollama").join("db.sqlite"));
        }
        if let Some(home) = dirs::home_dir() {
            candidates.push(home.join(".ollama").join("db.sqlite"));
        }
        Self::new(candidates)
    }
}

impl LocalChatStore {
    pub fn new(db_candidates: Vec<PathBuf>) -> Self {
        Self { db_candidates }
    }

    pub fn read_recent_ollama_chats(&self, limit: usize) -> Vec<LocalChatSummary> {
        let Some(db_path) = self.db_candidates.iter().find(|p| p.exists()) else {
            return Vec::new();
        };

        let Ok(conn) = Connection::open_with_flags(
            db_path,
            OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX,
        ) else {
            return Vec::new();
        };
        let _ = conn.busy_timeout(std::time::Duration::from_millis(200));

        let sql = "
            SELECT
                c.id,
                c.title,
                COALESCE(MAX(m.model_name), 'Ollama'),
                COUNT(m.id) AS msg_count,
                COALESCE(MAX(m.updated_at), c.created_at) AS last_ts,
                COALESCE((
                    SELECT m2.content
                    FROM messages m2
                    WHERE m2.chat_id = c.id AND length(trim(m2.content)) > 0
                    ORDER BY m2.id DESC
                    LIMIT 1
                ), '') AS last_preview,
                COALESCE((
                    SELECT m3.content
                    FROM messages m3
                    WHERE m3.chat_id = c.id AND m3.role = 'user' AND length(trim(m3.content)) > 0
                    ORDER BY m3.id ASC
                    LIMIT 1
                ), '') AS first_user_msg
            FROM chats c
            LEFT JOIN messages m ON m.chat_id = c.id
            GROUP BY c.id
            ORDER BY last_ts DESC
            LIMIT ?1;
        ";

        let Ok(mut stmt) = conn.prepare(sql) else {
            return Vec::new();
        };

        let rows = stmt.query_map(params![limit as i64], |row| {
            let id: String = row.get(0)?;
            let raw_title: String = row.get(1)?;
            let model_name: String = row.get(2)?;
            let message_count: i64 = row.get(3)?;
            let ts_str: String = row.get(4)?;
            let raw_preview: String = row.get(5)?;
            let first_user_msg: String = row.get(6)?;

            let title = if !raw_title.trim().is_empty() {
                raw_title.trim().to_string()
            } else if !first_user_msg.trim().is_empty() {
                let single_line = first_user_msg.trim().replace('\n', " ");
                let snippet: String = single_line.chars().take(48).collect();
                if single_line.chars().count() > 48 {
                    format!("{snippet}…")
                } else {
                    snippet
                }
            } else {
                "Local Ollama Chat".to_string()
            };
            let preview_clean: String = raw_preview
                .trim()
                .replace('\n', " ")
                .chars()
                .take(120)
                .collect();

            Ok(LocalChatSummary {
                id,
                title,
                model_name,
                message_count,
                last_updated_at: parse_sqlite_timestamp(&ts_str),
                last_preview: preview_clean,
                source: "Ollama App".to_string(),
            })
        });

        let Ok(mapped) = rows else {
            return Vec::new();
        };
        mapped.filter_map(Result::ok).collect()
    }
}

fn parse_sqlite_timestamp(raw: &str) -> f64 {
    if let Ok(unix) = raw.trim().parse::<f64>()
        && unix > 1_000_000.0
    {
        return unix;
    }
    if let Ok(dt) = DateTime::parse_from_rfc3339(raw.trim()) {
        return dt.timestamp() as f64;
    }
    if let Ok(naive) = NaiveDateTime::parse_from_str(raw.trim(), "%Y-%m-%d %H:%M:%S") {
        return naive.and_utc().timestamp() as f64;
    }
    let _ = Utc::now();
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs_f64())
        .unwrap_or(0.0)
}
