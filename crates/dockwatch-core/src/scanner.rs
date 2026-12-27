use crate::classifier;
use crate::ledger::LedgerStore;
use crate::models::{RawProcessSnapshot, ResourceCategory, TrackedResource};
use crate::sockets;
use chrono::DateTime;
use std::collections::{HashMap, HashSet};
use std::path::PathBuf;
use std::process::Command;
use std::sync::Mutex;
use std::time::{SystemTime, UNIX_EPOCH};
use sysinfo::{Pid, ProcessRefreshKind, ProcessesToUpdate, System, UpdateKind};

pub struct ProcessScanner {
    ledger: LedgerStore,
    prev_cpu_ms: Mutex<HashMap<String, u64>>,
}

impl Default for ProcessScanner {
    fn default() -> Self {
        Self::new(LedgerStore::open_default())
    }
}

impl ProcessScanner {
    pub fn new(ledger: LedgerStore) -> Self {
        Self {
            ledger,
            prev_cpu_ms: Mutex::new(HashMap::new()),
        }
    }

    pub fn scan(&self, include_system: bool) -> Vec<TrackedResource> {
        let Ok(mut sys) = System::new() else {
            return Vec::new();
        };

        let refresh = ProcessRefreshKind::nothing()
            .with_memory()
            .with_cpu()
            .with_cmd(UpdateKind::Always)
            .with_exe(UpdateKind::Always)
            .with_cwd(UpdateKind::Always)
            .with_user(UpdateKind::Always);

        sys.refresh_processes_specifics(ProcessesToUpdate::All, true, refresh);

        let current_pid = Pid::from_u32(std::process::id());
        let current_uid = sys.process(current_pid).and_then(|p| p.user_id().cloned());

        let mut user_pids: Vec<i32> = Vec::new();
        for (pid, proc_info) in sys.processes() {
            if let Some(ref me_uid) = current_uid
                && let Some(p_uid) = proc_info.user_id()
                && p_uid != me_uid
            {
                continue;
            }
            user_pids.push(pid.as_u32() as i32);
        }

        // Cross-platform TCP socket scan (no bindgen/libclang required)
        let mut listen_ports_by_pid: HashMap<i32, Vec<u16>> = HashMap::new();
        let mut remote_ports_by_pid: HashMap<i32, Vec<u16>> = HashMap::new();
        for sock in sockets::list_tcp_sockets(&user_pids) {
            if sock.is_listening {
                let list = listen_ports_by_pid.entry(sock.pid).or_default();
                if !list.contains(&sock.local_port) {
                    list.push(sock.local_port);
                }
            } else {
                remote_ports_by_pid
                    .entry(sock.pid)
                    .or_default()
                    .push(sock.remote_port);
            }
        }

        let mut raw_by_pid: HashMap<i32, RawProcessSnapshot> = HashMap::new();
        let mut children_by_pid: HashMap<i32, Vec<i32>> = HashMap::new();
        let mut port_to_clients: HashMap<u16, Vec<String>> = HashMap::new();

        for (pid, proc_info) in sys.processes() {
            if let Some(ref me_uid) = current_uid
                && let Some(p_uid) = proc_info.user_id()
                && p_uid != me_uid
            {
                continue;
            }

            let pid_i32 = pid.as_u32() as i32;
            let ppid_i32 = proc_info.parent().map(|p| p.as_u32() as i32).unwrap_or(0);
            let name = proc_info.name().to_string_lossy().to_string();
            let exec_path = proc_info
                .exe()
                .map(|p| p.to_string_lossy().to_string())
                .unwrap_or_default();
            let cwd = proc_info
                .cwd()
                .map(|p| p.to_string_lossy().to_string())
                .unwrap_or_default();
            let cmdline = proc_info
                .cmd()
                .iter()
                .map(|s| s.to_string_lossy())
                .collect::<Vec<_>>()
                .join(" ");

            let mut listen_ports = listen_ports_by_pid.remove(&pid_i32).unwrap_or_default();
            listen_ports.sort_unstable();
            let est_remote = remote_ports_by_pid.remove(&pid_i32).unwrap_or_default();

            if !est_remote.is_empty() && pid_i32 != current_pid.as_u32() as i32 {
                let app_label = classifier::detect_app_label(&name, &exec_path, &cmdline);
                if !app_label.to_lowercase().contains("dockwatch") {
                    for rport in &est_remote {
                        port_to_clients
                            .entry(*rport)
                            .or_default()
                            .push(app_label.clone());
                    }
                }
            }

            let snap = RawProcessSnapshot {
                pid: pid_i32,
                ppid: ppid_i32,
                start_epoch_sec: proc_info.start_time() as f64,
                rss_bytes: proc_info.memory(),
                cpu_total_ms: proc_info.accumulated_cpu_time(),
                name,
                exec_path,
                cwd,
                cmdline,
                listening_ports: listen_ports,
                established_remote_ports: est_remote,
            };
            children_by_pid.entry(ppid_i32).or_default().push(pid_i32);
            raw_by_pid.insert(pid_i32, snap);
        }

        let now_epoch = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_secs_f64())
            .unwrap_or(0.0);

        let mut results = Vec::new();

        for (&pid, raw) in &raw_by_pid {
            // Skip duplicate database/model worker children when parent is the same engine (e.g. Postgres background workers)
            if !include_system
                && raw.listening_ports.is_empty()
                && let Some(parent) = raw_by_pid.get(&raw.ppid)
                && parent.name.eq_ignore_ascii_case(&raw.name)
            {
                continue;
            }

            let ancestors = ancestor_chain(raw, &raw_by_pid);
            let git_branch = classifier::read_git_branch(&raw.cwd);
            let classification = classifier::classify(raw, git_branch.as_deref());

            // Skip tiny (<12 MB) non-listening, non-orphaned helper sub-processes to keep UI uncluttered
            if !include_system
                && raw.listening_ports.is_empty()
                && raw.ppid > 1
                && raw.rss_bytes < 12 * 1024 * 1024
            {
                continue;
            }

            if !classification.is_relevant && !(include_system && !raw.listening_ports.is_empty()) {
                continue;
            }

            let spawner = classifier::detect_spawner(&ancestors);
            let mut active_clients: Vec<String> = Vec::new();
            for port in &raw.listening_ports {
                if let Some(peers) = port_to_clients.get(port) {
                    active_clients.extend(peers.iter().cloned());
                }
            }
            let unique_clients: Vec<String> = active_clients
                .into_iter()
                .collect::<HashSet<_>>()
                .into_iter()
                .filter(|c| c != &classification.friendly_name && c != &raw.name)
                .collect();

            let identity_key = format!("pid:{pid}:{}", raw.start_epoch_sec as i64);
            let cpu_delta = self.update_cpu_delta(&identity_key, raw.cpu_total_ms);
            let is_busy_now = !unique_clients.is_empty() || cpu_delta > 25;

            let ownership = self.ledger.record_observation(
                &identity_key,
                spawner.as_deref(),
                unique_clients.first().map(String::as_str),
                is_busy_now,
                now_epoch,
            );

            let descendants = collect_descendants(pid, &children_by_pid);
            let child_ram: u64 = descendants
                .iter()
                .filter_map(|cpid| raw_by_pid.get(cpid))
                .map(|c| c.rss_bytes)
                .sum();

            let is_orphaned = raw.ppid <= 1
                && !classification.is_system_process
                && !classification.is_persistent_daemon
                && classification.category != ResourceCategory::Database;

            results.push(TrackedResource {
                id: identity_key,
                pid,
                ppid: raw.ppid,
                friendly_name: classification.friendly_name,
                subtitle: classification.subtitle,
                category: classification.category,
                primary_port: raw.listening_ports.first().copied(),
                ports: raw.listening_ports.clone(),
                start_date: raw.start_epoch_sec,
                rss_bytes: raw.rss_bytes + child_ram,
                is_orphaned,
                is_protected: classification.is_protected,
                is_system_process: classification.is_system_process,
                is_persistent_daemon: classification.is_persistent_daemon,
                is_docker_container: false,
                docker_container_id: None,
                active_client_count: unique_clients.len(),
                spawned_by: ownership.spawned_by,
                last_client_app: ownership.last_client_app,
                last_active_at: ownership.last_active_at,
                working_directory: raw.cwd.clone(),
                git_branch,
                command_line: if raw.cmdline.is_empty() {
                    raw.exec_path.clone()
                } else {
                    raw.cmdline.clone()
                },
                child_pids: descendants,
                service_manager: classification.service_manager,
                plain_purpose: classification.plain_purpose,
            });
        }

        results.extend(scan_running_docker_containers_if_alive(now_epoch));
        results
    }

    fn update_cpu_delta(&self, key: &str, current_ms: u64) -> u64 {
        let mut map = self.prev_cpu_ms.lock().unwrap_or_else(|e| e.into_inner());
        let prev = map.insert(key.to_string(), current_ms).unwrap_or(current_ms);
        current_ms.saturating_sub(prev)
    }
}

fn ancestor_chain(
    start: &RawProcessSnapshot,
    map: &HashMap<i32, RawProcessSnapshot>,
) -> Vec<(String, String, String)> {
    let mut chain = Vec::new();
    let mut cursor = start.ppid;
    let mut visited = HashSet::from([start.pid]);

    for _ in 0..8 {
        if cursor <= 1 || visited.contains(&cursor) {
            break;
        }
        let Some(parent) = map.get(&cursor) else {
            break;
        };
        visited.insert(cursor);
        chain.push((
            parent.name.clone(),
            parent.exec_path.clone(),
            parent.cmdline.clone(),
        ));
        cursor = parent.ppid;
    }
    chain
}

fn collect_descendants(root: i32, children_by_pid: &HashMap<i32, Vec<i32>>) -> Vec<i32> {
    let mut queue = children_by_pid.get(&root).cloned().unwrap_or_default();
    let mut collected = Vec::new();
    let mut seen = HashSet::from([root]);

    while let Some(next) = queue.pop() {
        if !seen.insert(next) {
            continue;
        }
        collected.push(next);
        if let Some(grand) = children_by_pid.get(&next) {
            queue.extend(grand.iter().copied());
        }
    }
    collected
}

fn scan_running_docker_containers_if_alive(now_epoch: f64) -> Vec<TrackedResource> {
    let socket_alive = docker_socket_exists();
    if !socket_alive {
        return Vec::new();
    }

    let output = match Command::new("docker")
        .args([
            "ps",
            "--format",
            "{{.ID}}\t{{.Names}}\t{{.Image}}\t{{.Ports}}\t{{.CreatedAt}}",
        ])
        .output()
    {
        Ok(out) if out.status.success() => out,
        _ => return Vec::new(),
    };

    let text = String::from_utf8_lossy(&output.stdout);
    let mut containers = Vec::new();

    for line in text.lines() {
        let cols: Vec<&str> = line.split('\t').collect();
        if cols.len() < 5 {
            continue;
        }
        let cid = cols[0];
        let cname = cols[1];
        let image = cols[2];
        let ports = extract_docker_ports(cols[3]);
        let created_epoch = parse_docker_created(cols[4]).unwrap_or(now_epoch);

        let lower = format!("{cname} {image}").to_lowercase();
        let is_db = [
            "postgres", "redis", "qdrant", "chroma", "milvus", "weaviate", "mongo", "mysql",
            "neo4j",
        ]
        .iter()
        .any(|k| lower.contains(k));

        containers.push(TrackedResource {
            id: format!("docker:{cid}"),
            pid: 0,
            ppid: 1,
            friendly_name: format!("Docker: {cname}"),
            subtitle: format!("Container ({image})"),
            category: if is_db {
                ResourceCategory::Database
            } else {
                ResourceCategory::Server
            },
            primary_port: ports.first().copied(),
            ports,
            start_date: created_epoch,
            rss_bytes: 0,
            is_orphaned: false,
            is_protected: is_db,
            is_system_process: false,
            is_persistent_daemon: false,
            is_docker_container: true,
            docker_container_id: Some(cid.to_string()),
            active_client_count: 0,
            spawned_by: Some("Docker".to_string()),
            last_client_app: None,
            last_active_at: created_epoch,
            working_directory: String::new(),
            git_branch: None,
            command_line: format!("docker run {image}"),
            child_pids: Vec::new(),
            service_manager: Some("Docker container".to_string()),
            plain_purpose: if is_db {
                "Docker database container. Stop only if no running stack needs it.".to_string()
            } else {
                "Running Docker container service.".to_string()
            },
        });
    }

    containers
}

fn docker_socket_exists() -> bool {
    #[cfg(windows)]
    {
        return std::path::Path::new(r"\\.\pipe\docker_engine").exists();
    }
    #[cfg(not(windows))]
    {
        let home = dirs::home_dir().unwrap_or_else(|| PathBuf::from("/"));
        let candidates = [
            PathBuf::from("/var/run/docker.sock"),
            home.join(".docker/run/docker.sock"),
            home.join(".orbstack/run/docker.sock"),
            home.join(".colima/default/docker.sock"),
        ];
        candidates.into_iter().any(|p| p.exists())
    }
}

fn extract_docker_ports(raw: &str) -> Vec<u16> {
    let mut ports = Vec::new();
    for segment in raw.split(',') {
        if let Some(arrow_pos) = segment.find("->") {
            let before = &segment[..arrow_pos];
            if let Some(colon) = before.rfind(':')
                && let Ok(port) = before[colon + 1..].trim().parse::<u16>()
                && !ports.contains(&port)
            {
                ports.push(port);
            }
        }
    }
    ports.sort_unstable();
    ports
}

fn parse_docker_created(raw: &str) -> Option<f64> {
    // Docker emits formats like `2026-12-26 19:10:00 -0800 PST` -> strip trailing timezone name
    let parts: Vec<&str> = raw.split_whitespace().collect();
    if parts.len() >= 3 {
        let joined = format!("{} {} {}", parts[0], parts[1], parts[2]);
        if let Ok(dt) = DateTime::parse_from_str(&joined, "%Y-%m-%d %H:%M:%S %z") {
            return Some(dt.timestamp() as f64);
        }
    }
    None
}
