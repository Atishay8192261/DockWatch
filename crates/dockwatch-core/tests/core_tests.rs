use dockwatch_core::classifier::{classify, detect_spawner};
use dockwatch_core::ledger::LedgerStore;
use dockwatch_core::llm_logs::OllamaLogParser;
use dockwatch_core::local_chats::LocalChatStore;
use dockwatch_core::models::{RawProcessSnapshot, ResourceCategory};
use std::fs;
use std::path::PathBuf;

fn temp_dir(name: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!(
        "dockwatch-rust-test-{name}-{}",
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos()
    ));
    let _ = fs::create_dir_all(&dir);
    dir
}

#[test]
fn classifies_postgres_vite_fastapi_and_ollama() {
    let postgres = RawProcessSnapshot {
        pid: 27900,
        ppid: 1,
        start_epoch_sec: 1_700_000_000.0,
        rss_bytes: 256 * 1024 * 1024,
        cpu_total_ms: 100,
        name: "postgres".to_string(),
        exec_path: "/opt/homebrew/bin/postgres".to_string(),
        cwd: "/opt/homebrew/var/postgres".to_string(),
        cmdline: "postgres -D /opt/homebrew/var/postgres".to_string(),
        listening_ports: vec![5432],
        established_remote_ports: vec![],
    };
    let pg = classify(&postgres, None);
    assert_eq!(pg.category, ResourceCategory::Database);
    assert!(pg.is_protected);
    assert_eq!(pg.friendly_name, "Postgres Database");

    let vite = RawProcessSnapshot {
        pid: 1001,
        ppid: 100,
        start_epoch_sec: 1_700_000_000.0,
        rss_bytes: 180 * 1024 * 1024,
        cpu_total_ms: 50,
        name: "node".to_string(),
        exec_path: "/usr/local/bin/node".to_string(),
        cwd: "/tmp/frontend".to_string(),
        cmdline: "node vite --port 5173".to_string(),
        listening_ports: vec![5173],
        established_remote_ports: vec![],
    };
    let vc = classify(&vite, Some("main"));
    assert_eq!(vc.category, ResourceCategory::WebUI);
    assert_eq!(vc.friendly_name, "Vite Web UI (frontend)");

    let adb = RawProcessSnapshot {
        pid: 18128,
        ppid: 1,
        start_epoch_sec: 1_700_000_000.0,
        rss_bytes: 2 * 1024 * 1024,
        cpu_total_ms: 10,
        name: "adb".to_string(),
        exec_path: "/usr/local/bin/adb".to_string(),
        cwd: "/".to_string(),
        cmdline: "adb -L tcp:5037 fork-server server".to_string(),
        listening_ports: vec![5037],
        established_remote_ports: vec![],
    };
    let ac = classify(&adb, None);
    assert!(ac.is_persistent_daemon);

    let adb_resource = dockwatch_core::models::TrackedResource {
        id: "pid:18128:1700000000".to_string(),
        pid: 18128,
        ppid: 1,
        friendly_name: ac.friendly_name.clone(),
        subtitle: ac.subtitle.clone(),
        category: ac.category,
        ports: vec![5037],
        primary_port: Some(5037),
        start_date: 1_700_000_000.0,
        rss_bytes: 2 * 1024 * 1024,
        is_orphaned: false,
        is_protected: ac.is_protected,
        is_system_process: ac.is_system_process,
        is_persistent_daemon: ac.is_persistent_daemon,
        is_docker_container: false,
        docker_container_id: None,
        active_client_count: 0,
        spawned_by: None,
        last_client_app: None,
        last_active_at: 1_700_000_000.0,
        working_directory: "/".to_string(),
        git_branch: None,
        command_line: "adb -L tcp:5037 fork-server server".to_string(),
        child_pids: Vec::new(),
        service_manager: None,
        plain_purpose: ac.plain_purpose.clone(),
    };
    assert!(!adb_resource.needs_attention(1_702_000_000.0));

    let redis_brew = RawProcessSnapshot {
        pid: 1398,
        ppid: 1,
        start_epoch_sec: 1_700_000_000.0,
        rss_bytes: 1_048_576,
        cpu_total_ms: 5,
        name: "redis-server".to_string(),
        exec_path: "/usr/local/opt/redis/bin/redis-server".to_string(),
        cwd: "/usr/local/var/db/redis".to_string(),
        cmdline: "/usr/local/opt/redis/bin/redis-server 127.0.0.1:6379 XPC_FLAGS=1".to_string(),
        listening_ports: vec![6379],
        established_remote_ports: vec![],
    };
    let rc = classify(&redis_brew, None);
    assert_eq!(rc.category, ResourceCategory::Database);
    assert_eq!(
        rc.service_manager.as_deref(),
        Some("Homebrew (brew services stop redis)")
    );
    let pg_brew = RawProcessSnapshot {
        pid: 27901,
        ppid: 1,
        start_epoch_sec: 1_700_000_000.0,
        rss_bytes: 7 * 1024 * 1024,
        cpu_total_ms: 10,
        name: "postgres".to_string(),
        exec_path: "/usr/local/opt/postgresql@16/bin/postgres".to_string(),
        cwd: "/usr/local/var/postgresql@16".to_string(),
        cmdline: "/usr/local/opt/postgresql@16/bin/postgres -D /usr/local/var/postgresql@16".to_string(),
        listening_ports: vec![5432],
        established_remote_ports: vec![],
    };
    let pgc = classify(&pg_brew, None);
    assert_eq!(
        pgc.service_manager.as_deref(),
        Some("Homebrew (brew services stop postgresql@16)")
    );
    assert!(rc.plain_purpose.contains("In-memory cache"));

    let ollama_gui = RawProcessSnapshot {
        pid: 50300,
        ppid: 1,
        start_epoch_sec: 1_700_000_000.0,
        rss_bytes: 77 * 1024 * 1024,
        cpu_total_ms: 40,
        name: "Ollama".to_string(),
        exec_path: "/Applications/Ollama.app/Contents/MacOS/Ollama".to_string(),
        cwd: "/".to_string(),
        cmdline: "/Applications/Ollama.app/Contents/MacOS/Ollama".to_string(),
        listening_ports: vec![54295],
        established_remote_ports: vec![],
    };
    let og = classify(&ollama_gui, None);
    assert_eq!(og.category, ResourceCategory::Server);
    assert!(og.is_persistent_daemon);

    let ollama = RawProcessSnapshot {
        pid: 50252,
        ppid: 1,
        start_epoch_sec: 1_700_000_000.0,
        rss_bytes: 120 * 1024 * 1024,
        cpu_total_ms: 90,
        name: "ollama".to_string(),
        exec_path: "/usr/local/bin/ollama".to_string(),
        cwd: "/".to_string(),
        cmdline: "ollama serve".to_string(),
        listening_ports: vec![11434],
        established_remote_ports: vec![],
    };
    let oc = classify(&ollama, None);
    assert_eq!(oc.category, ResourceCategory::Model);

    let spawner = detect_spawner(&[
        ("zsh".to_string(), "/bin/zsh".to_string(), "-zsh".to_string()),
        (
            "claude".to_string(),
            "/usr/local/bin/claude".to_string(),
            "claude".to_string(),
        ),
    ]);
    assert_eq!(spawner.as_deref(), Some("Claude Code"));
}

#[test]
fn parses_ollama_server_log_and_ignores_na_model_name() {
    let sample = r#"
llama_model_loader: - kv   0:                       general.architecture str              = gpt-oss
print_info: model type            = 20B
print_info: general.name          = n/a
srv   find_better:    - prompt with length   14551, lcp =    2077, f_keep = 0.405, f_sim = 0.348
slot   operator(): id  0 | task 18464 | new prompt, n_ctx_slot = 32768, n_keep = 4, task.n_tokens = 5962
slot print_timing: id  0 | task 18464 | n_gen =    100, tg =  18.12 t/s, tg_3s =  18.30 t/s
slot print_timing: id  0 | task 18464 | prompt eval time =     912.42 ms /   561 tokens (    1.63 ms per token,   614.85 tokens per second)
slot print_timing: id  0 | task 18464 |        eval time =   47961.24 ms /   947 tokens (   50.70 ms per token,    19.72 tokens per second)
slot print_timing: id  0 | task 18464 |       total time =   48873.67 ms /  1508 tokens
[GIN] 2026/12/26 - 19:11:19 | 200 |   48.92s |       127.0.0.1 | POST     "/v1/responses"
[GIN] 2026/12/26 - 19:24:04 | 200 | 491.292µs |       127.0.0.1 | GET      "/api/ps"
"#;

    let runs = OllamaLogParser::parse_str(sample, "Local Model");
    assert_eq!(runs.len(), 1);
    let r = &runs[0];
    assert_eq!(r.model_name, "gpt-oss (20B)");
    assert_eq!(r.endpoint, "/v1/responses");
    assert_eq!(r.prompt_tokens, 561);
    assert_eq!(r.generated_tokens, 947);
    assert!((r.prefill_ms - 912.42).abs() < 0.01);
    assert!((r.decode_tokens_per_sec - 19.72).abs() < 0.01);
    assert!((r.prefix_cache_ratio.unwrap_or(0.0) - 0.405).abs() < 0.001);
    assert_eq!(r.context_size, Some(32768));
    assert_eq!(r.wait_label(), "Instant");
    assert_eq!(r.speed_label(), "Smooth");
}

#[test]
fn ledger_preserves_spawner_and_updates_last_client() {
    let dir = temp_dir("ledger");
    let store = LedgerStore::open_at(dir.join("ledger.db"));

    let r1 = store.record_observation(
        "pid:9001:1700000000",
        Some("Claude Code"),
        None,
        true,
        1_700_000_000.0,
    );
    assert_eq!(r1.spawned_by.as_deref(), Some("Claude Code"));

    let r2 = store.record_observation(
        "pid:9001:1700000000",
        None,
        Some("Cursor"),
        true,
        1_700_003_600.0,
    );
    assert_eq!(r2.spawned_by.as_deref(), Some("Claude Code"));
    assert_eq!(r2.last_client_app.as_deref(), Some("Cursor"));
    assert!((r2.first_seen_at - 1_700_000_000.0).abs() < 0.5);
    assert!((r2.last_active_at - 1_700_003_600.0).abs() < 0.5);

    let _ = fs::remove_dir_all(&dir);
}

#[test]
fn reads_ollama_local_chats_read_only() {
    let dir = temp_dir("chats");
    let db_path = dir.join("db.sqlite");
    {
        let conn = rusqlite::Connection::open(&db_path).unwrap();
        conn.execute_batch(
            "
            CREATE TABLE chats (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL DEFAULT '',
                created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                browser_state TEXT
            );
            CREATE TABLE messages (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                chat_id TEXT NOT NULL,
                role TEXT NOT NULL,
                content TEXT NOT NULL DEFAULT '',
                model_name TEXT,
                created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
            );
            INSERT INTO chats (id, title, created_at) VALUES ('c1', 'Rust vs Swift', '2026-12-26 18:00:00');
            INSERT INTO messages (chat_id, role, content, model_name, updated_at)
                VALUES ('c1', 'assistant', 'Rust shares core telemetry across OSes.', 'gpt-oss:20b', '2026-12-26 18:01:10');
            ",
        )
        .unwrap();
    }

    let store = LocalChatStore::new(vec![db_path]);
    let chats = store.read_recent_ollama_chats(10);
    assert_eq!(chats.len(), 1);
    assert_eq!(chats[0].title, "Rust vs Swift");
    assert_eq!(chats[0].model_name, "gpt-oss:20b");
    assert_eq!(chats[0].message_count, 1);
    assert!(chats[0].last_preview.contains("Rust shares core telemetry"));

    let _ = fs::remove_dir_all(&dir);
}
