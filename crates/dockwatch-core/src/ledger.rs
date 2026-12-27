use crate::models::OwnershipRecord;
use rusqlite::{Connection, OptionalExtension, params};
use std::path::{Path, PathBuf};
use std::sync::Mutex;

pub struct LedgerStore {
    conn: Mutex<Option<Connection>>,
}

impl LedgerStore {
    pub fn open_default() -> Self {
        let base = dirs::data_local_dir().unwrap_or_else(std::env::temp_dir);
        let dir = base.join("DockWatch");
        let _ = std::fs::create_dir_all(&dir);
        Self::open_at(dir.join("ledger.db"))
    }

    pub fn open_at(path: impl AsRef<Path>) -> Self {
        let conn = Connection::open(path.as_ref()).ok();
        if let Some(ref c) = conn {
            let _ = c.busy_timeout(std::time::Duration::from_millis(500));
            let _ = c.execute_batch(
                "
                PRAGMA journal_mode=WAL;
                CREATE TABLE IF NOT EXISTS process_ledger (
                    identity_key TEXT PRIMARY KEY,
                    spawned_by TEXT,
                    last_client_app TEXT,
                    first_seen_at REAL NOT NULL,
                    last_active_at REAL NOT NULL
                );
                ",
            );
        }
        Self {
            conn: Mutex::new(conn),
        }
    }

    pub fn default_db_path() -> PathBuf {
        dirs::data_local_dir()
            .unwrap_or_else(std::env::temp_dir)
            .join("DockWatch")
            .join("ledger.db")
    }

    pub fn record_observation(
        &self,
        identity_key: &str,
        observed_spawner: Option<&str>,
        observed_client_app: Option<&str>,
        is_active_now: bool,
        now_epoch_sec: f64,
    ) -> OwnershipRecord {
        let guard = self.conn.lock().unwrap_or_else(|e| e.into_inner());
        let Some(ref conn) = *guard else {
            return OwnershipRecord {
                identity_key: identity_key.to_string(),
                spawned_by: observed_spawner.map(str::to_string),
                last_client_app: observed_client_app.map(str::to_string),
                first_seen_at: now_epoch_sec,
                last_active_at: now_epoch_sec,
            };
        };

        let existing = Self::fetch_locked(conn, identity_key);
        let spawner = existing
            .as_ref()
            .and_then(|e| e.spawned_by.clone())
            .or_else(|| observed_spawner.map(str::to_string));
        let clean_observed_client = observed_client_app
            .filter(|c| !c.eq_ignore_ascii_case("DockWatch"));
        let client = clean_observed_client
            .map(str::to_string)
            .or_else(|| {
                existing
                    .as_ref()
                    .and_then(|e| e.last_client_app.clone())
                    .filter(|c| !c.eq_ignore_ascii_case("DockWatch"))
            });
        let first_seen = existing
            .as_ref()
            .map(|e| e.first_seen_at)
            .unwrap_or(now_epoch_sec);
        let last_active = if is_active_now || observed_client_app.is_some() {
            now_epoch_sec
        } else {
            existing.as_ref().map(|e| e.last_active_at).unwrap_or(first_seen)
        };

        let record = OwnershipRecord {
            identity_key: identity_key.to_string(),
            spawned_by: spawner,
            last_client_app: client,
            first_seen_at: first_seen,
            last_active_at: last_active,
        };

        let _ = conn.execute(
            "
            INSERT INTO process_ledger (identity_key, spawned_by, last_client_app, first_seen_at, last_active_at)
            VALUES (?1, ?2, ?3, ?4, ?5)
            ON CONFLICT(identity_key) DO UPDATE SET
                spawned_by = COALESCE(process_ledger.spawned_by, excluded.spawned_by),
                last_client_app = COALESCE(excluded.last_client_app, process_ledger.last_client_app),
                last_active_at = MAX(process_ledger.last_active_at, excluded.last_active_at);
            ",
            params![
                record.identity_key,
                record.spawned_by,
                record.last_client_app,
                record.first_seen_at,
                record.last_active_at,
            ],
        );

        record
    }

    pub fn fetch(&self, identity_key: &str) -> Option<OwnershipRecord> {
        let guard = self.conn.lock().unwrap_or_else(|e| e.into_inner());
        let conn = guard.as_ref()?;
        Self::fetch_locked(conn, identity_key)
    }

    pub fn prune(&self, older_than_days: f64, now_epoch_sec: f64) {
        let guard = self.conn.lock().unwrap_or_else(|e| e.into_inner());
        let Some(ref conn) = *guard else { return };
        let cutoff = now_epoch_sec - (older_than_days * 86_400.0);
        let _ = conn.execute(
            "DELETE FROM process_ledger WHERE last_active_at < ?1",
            params![cutoff],
        );
    }

    fn fetch_locked(conn: &Connection, identity_key: &str) -> Option<OwnershipRecord> {
        conn.query_row(
            "SELECT identity_key, spawned_by, last_client_app, first_seen_at, last_active_at FROM process_ledger WHERE identity_key = ?1",
            params![identity_key],
            |row| {
                Ok(OwnershipRecord {
                    identity_key: row.get(0)?,
                    spawned_by: row.get(1)?,
                    last_client_app: row.get(2)?,
                    first_seen_at: row.get(3)?,
                    last_active_at: row.get(4)?,
                })
            },
        )
        .optional()
        .ok()
        .flatten()
    }
}
