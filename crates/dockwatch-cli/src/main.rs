mod tui;

use chrono::{DateTime, Local};
use clap::{Parser, Subcommand, ValueEnum};
use dockwatch_core::DockWatchEngine;
use dockwatch_core::models::{ResourceCategory, TrackedResource};
use dockwatch_core::terminator;
use std::time::{SystemTime, UNIX_EPOCH};

#[derive(Parser)]
#[command(
    name = "dockwatch",
    version,
    about = "Cross-platform monitor for background servers, databases, AI-agent orphans, and local LLM telemetry"
)]
struct Cli {
    #[command(subcommand)]
    command: Option<Commands>,
}

#[derive(Subcommand)]
enum Commands {
    /// List running servers, databases, Web UIs, models, and left-behind background processes
    Ls {
        /// Filter by resource category
        #[arg(long, value_enum)]
        category: Option<CategoryArg>,
        /// Show only left-behind (orphaned or 6d+ idle) resources
        #[arg(long)]
        orphans: bool,
        /// Include OS/system and desktop app ports
        #[arg(long)]
        system: bool,
        /// Output machine-readable JSON instead of a table
        #[arg(long)]
        json: bool,
    },
    /// Show loaded local models, TTFT wait time, decode speed, and recent runs/chats
    Ai {
        /// Output machine-readable JSON
        #[arg(long)]
        json: bool,
    },
    /// Safely stop processes by PID/port or clean all left-behind background tasks
    Kill {
        /// PID or listening port (optional when using --orphans)
        target: Option<String>,
        /// Clean all left-behind (orphaned or 6d+ idle) non-DB resources
        #[arg(long)]
        orphans: bool,
        /// Send immediate SIGKILL/force kill instead of graceful SIGTERM
        #[arg(long)]
        force: bool,
        /// Skip interactive confirmation prompt
        #[arg(long, short)]
        yes: bool,
    },
}

#[derive(Clone, Copy, ValueEnum)]
enum CategoryArg {
    Models,
    Databases,
    Webui,
    Servers,
    Workers,
}

fn main() {
    let cli = Cli::parse();
    let engine = DockWatchEngine::default();

    match cli.command {
        None => {
            if let Err(err) = tui::run_tui(&engine) {
                eprintln!("TUI error: {err}");
                std::process::exit(1);
            }
        }
        Some(Commands::Ls {
            category,
            orphans,
            system,
            json,
        }) => {
            let now = now_epoch();
            let mut items = engine.scan(system);

            if let Some(cat) = category {
                let wanted = match cat {
                    CategoryArg::Models => ResourceCategory::Model,
                    CategoryArg::Databases => ResourceCategory::Database,
                    CategoryArg::Webui => ResourceCategory::WebUI,
                    CategoryArg::Servers => ResourceCategory::Server,
                    CategoryArg::Workers => ResourceCategory::Worker,
                };
                items.retain(|r| r.category == wanted);
            }
            if orphans {
                items.retain(|r| r.needs_attention(now));
            }

            if json {
                items.sort_by(|a, b| {
                    a.start_date
                        .total_cmp(&b.start_date)
                        .then_with(|| a.pid.cmp(&b.pid))
                });
                println!("{}", serde_json::to_string_pretty(&items).unwrap());
            } else {
                print_resources_table(&items, now, orphans);
            }
        }
        Some(Commands::Ai { json }) => {
            let resources = engine.scan(false);
            let snap = engine.local_ai_snapshot(&resources);
            if json {
                println!("{}", serde_json::to_string_pretty(&snap).unwrap());
                return;
            }

            let ai_servers: Vec<&TrackedResource> = resources
                .iter()
                .filter(|r| r.category == ResourceCategory::Model)
                .collect();

            println!("Local AI Models Awake: {}", snap.loaded_models.len());
            for m in &snap.loaded_models {
                println!(
                    "  • {} ({}) :{} — {}",
                    m.name,
                    m.runtime,
                    m.port,
                    fmt_mem(m.vram_bytes)
                );
            }
            if snap.loaded_models.is_empty() && !ai_servers.is_empty() {
                println!("AI Runtimes Running (idle, 0 models loaded in VRAM):");
                for s in ai_servers {
                    let port = s
                        .primary_port
                        .map(|p| format!(":{p}"))
                        .unwrap_or_else(|| "—".to_string());
                    println!("  • {} ({port}) — {}", s.friendly_name, fmt_mem(s.rss_bytes));
                }
            }
            if let Some(tok) = snap.active_streaming_tok_per_sec {
                println!("Live Streaming Speed: {tok:.1} tok/s");
            }
            if let Some(latest) = snap.recent_runs.first() {
                println!(
                    "Latest Run: {} • Wait (TTFT) {:.2}s ({}) • Speed {:.1} tok/s ({})",
                    latest.model_name,
                    latest.ttft_seconds(),
                    latest.wait_label(),
                    latest.decode_tokens_per_sec,
                    latest.speed_label()
                );
            }

            println!("\nRecent AI Runs ({}):", snap.recent_runs.len().min(8));
            if snap.recent_runs.is_empty() {
                println!("  No recent inference logs found yet (checked ~/.ollama/logs/server.log).");
            } else {
                for r in snap.recent_runs.iter().take(8) {
                    println!(
                        "  • {}  {}  {}->{} tok  {:.2}s wait  {:.1} tok/s",
                        r.model_name,
                        r.endpoint,
                        r.prompt_tokens,
                        r.generated_tokens,
                        r.ttft_seconds(),
                        r.decode_tokens_per_sec
                    );
                }
            }
            if !snap.local_chats.is_empty() {
                println!("\nLocal Ollama Chats ({}):", snap.local_chats.len().min(5));
                for c in snap.local_chats.iter().take(5) {
                    println!("  • {} ({}) — {} msgs", c.title, c.model_name, c.message_count);
                }
            }
        }
        Some(Commands::Kill {
            target,
            orphans,
            force,
            yes,
        }) => {
            let now = now_epoch();
            let items = engine.scan(true);
            let targets: Vec<TrackedResource> = if orphans {
                items
                    .into_iter()
                    .filter(|r| r.needs_attention(now))
                    .collect()
            } else if let Some(ref t) = target {
                let num = t.trim_start_matches(':').parse::<i32>().ok();
                items
                    .into_iter()
                    .filter(|r| {
                        num.is_some_and(|n| r.pid == n || r.ports.contains(&(n as u16)))
                            || r.id == *t
                    })
                    .collect()
            } else {
                eprintln!("Provide a PID/port or pass --orphans");
                std::process::exit(2);
            };

            if targets.is_empty() {
                println!("No matching processes found.");
                return;
            }
            if targets.iter().any(|t| t.is_protected) && !yes {
                eprintln!(
                    "Refusing to stop protected database/system service without --yes confirmation."
                );
                std::process::exit(1);
            }
            for res in terminator::stop_batch(&targets, force) {
                println!("{}", res.message);
            }
        }
    }
}

fn print_resources_table(items: &[TrackedResource], now: f64, orphans_only: bool) {
    if items.is_empty() {
        println!("No matching background servers, databases, or orphaned tasks found.");
        return;
    }

    let total_ram: u64 = items.iter().map(|r| r.rss_bytes).sum();
    let mut attention: Vec<&TrackedResource> = items.iter().filter(|r| r.needs_attention(now)).collect();
    let mut active: Vec<&TrackedResource> = items.iter().filter(|r| !r.needs_attention(now)).collect();

    attention.sort_by(|a, b| {
        a.start_date
            .total_cmp(&b.start_date)
            .then_with(|| a.pid.cmp(&b.pid))
    });
    active.sort_by(|a, b| {
        a.start_date
            .total_cmp(&b.start_date)
            .then_with(|| a.pid.cmp(&b.pid))
    });

    println!(
        "DockWatch: {} running ({}) • {} left behind",
        items.len(),
        fmt_mem(total_ram),
        attention.len()
    );

    if !attention.is_empty() {
        println!("\n── Left Behind (Oldest First) ──");
        print_table_header();
        for r in attention {
            print_resource_row(r, now);
        }
    }

    if !orphans_only && !active.is_empty() {
        println!("\n── Active, Daemons & Protected Databases (Oldest First) ──");
        print_table_header();
        for r in active {
            print_resource_row(r, now);
        }
    }
}

fn print_table_header() {
    println!(
        "{:<7} {:<10} {:<28} {:<8} {:<15} {:<8} {}",
        "PID", "TYPE", "NAME", "PORT", "STARTED", "RAM", "OWNER / CONTEXT"
    );
}

fn print_resource_row(r: &TrackedResource, now: f64) {
    let pid_col = if r.pid > 0 {
        r.pid.to_string()
    } else {
        "docker".to_string()
    };
    let cat_short = match r.category {
        ResourceCategory::Model => "AI Model",
        ResourceCategory::Database => "Database",
        ResourceCategory::WebUI => "Web UI",
        ResourceCategory::Server => "Server",
        ResourceCategory::Worker => "Worker",
    };
    let port = r
        .primary_port
        .map(|p| format!(":{p}"))
        .unwrap_or_else(|| "—".to_string());
    let date = DateTime::from_timestamp(r.start_date as i64, 0)
        .map(|dt| dt.with_timezone(&Local).format("%b %d").to_string())
        .unwrap_or_else(|| "—".to_string());
    let hours = ((now - r.start_date).max(0.0) / 3600.0) as u64;
    let age = if hours >= 24 {
        format!("{date} ({}d)", hours / 24)
    } else {
        format!("{date} ({hours}h)")
    };

    let mut ctx_parts = Vec::new();
    if r.is_orphaned {
        ctx_parts.push("Orphaned".to_string());
    }
    if let Some(ref s) = r.spawned_by {
        if let Some(ref c) = r.last_client_app {
            ctx_parts.push(format!("{s} -> {c}"));
        } else {
            ctx_parts.push(s.clone());
        }
    } else if let Some(ref c) = r.last_client_app {
        ctx_parts.push(format!("Last: {c}"));
    }
    if !r.subtitle.is_empty() && !r.subtitle.starts_with("Listening on :") {
        ctx_parts.push(r.subtitle.clone());
    }
    let owner = if ctx_parts.is_empty() {
        r.working_directory.clone()
    } else {
        ctx_parts.join(" • ")
    };

    println!(
        "{:<7} {:<10} {:<28} {:<8} {:<15} {:<8} {}",
        pid_col,
        cat_short,
        truncate_name(&r.friendly_name, 27),
        port,
        age,
        if r.is_docker_container && r.rss_bytes == 0 {
            "Docker".to_string()
        } else {
            fmt_mem(r.rss_bytes)
        },
        owner
    );
}

fn truncate_name(s: &str, max_chars: usize) -> String {
    let chars: Vec<char> = s.chars().collect();
    if chars.len() <= max_chars {
        return s.to_string();
    }
    if s.ends_with(')') && max_chars >= 3 {
        let head: String = chars.iter().take(max_chars - 2).collect();
        format!("{head}…)")
    } else if max_chars >= 2 {
        let head: String = chars.iter().take(max_chars - 1).collect();
        format!("{head}…")
    } else {
        chars.into_iter().take(max_chars).collect()
    }
}

fn fmt_mem(bytes: u64) -> String {
    if bytes == 0 {
        return "—".to_string();
    }
    let mb = bytes as f64 / 1_048_576.0;
    if mb >= 1024.0 {
        format!("{:.1} GB", mb / 1024.0)
    } else {
        format!("{:.0} MB", mb.max(1.0))
    }
}

fn now_epoch() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs_f64())
        .unwrap_or(0.0)
}
