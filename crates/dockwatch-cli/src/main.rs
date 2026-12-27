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
    /// List running servers, databases, Web UIs, models, and orphaned background processes
    Ls {
        #[arg(long, value_enum)]
        category: Option<CategoryArg>,
        #[arg(long)]
        orphans: bool,
        #[arg(long)]
        system: bool,
        #[arg(long)]
        json: bool,
    },
    /// Show loaded local models, TTFT wait time, decode speed, and recent runs/chats
    Ai {
        #[arg(long)]
        json: bool,
    },
    /// Safely stop processes by PID/port or clean all orphaned background tasks
    Kill {
        /// PID or listening port (optional when using --orphans)
        target: Option<String>,
        #[arg(long)]
        orphans: bool,
        #[arg(long)]
        force: bool,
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
            items.sort_by(|a, b| {
                b.is_orphaned
                    .cmp(&a.is_orphaned)
                    .then_with(|| a.start_date.total_cmp(&b.start_date))
            });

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
                items.retain(|r| {
                    r.is_orphaned
                        || (r.category != ResourceCategory::Database && r.age_days(now) >= 6.0)
                });
            }

            if json {
                println!("{}", serde_json::to_string_pretty(&items).unwrap());
            } else {
                print_resources_table(&items, now);
            }
        }
        Some(Commands::Ai { json }) => {
            let resources = engine.scan(false);
            let snap = engine.local_ai_snapshot(&resources);
            if json {
                println!("{}", serde_json::to_string_pretty(&snap).unwrap());
                return;
            }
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
            for r in snap.recent_runs.iter().take(8) {
                println!(
                    "  • {}  {}->{} tok  {:.2}s wait  {:.1} tok/s",
                    r.endpoint,
                    r.prompt_tokens,
                    r.generated_tokens,
                    r.ttft_seconds(),
                    r.decode_tokens_per_sec
                );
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
                    .filter(|r| {
                        r.is_orphaned
                            || (r.category != ResourceCategory::Database && r.age_days(now) >= 6.0)
                    })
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

fn print_resources_table(items: &[TrackedResource], now: f64) {
    if items.is_empty() {
        println!("No matching background servers, databases, or orphaned tasks found.");
        return;
    }
    println!(
        "{:<15} {:<24} {:<8} {:<12} {:<8} {}",
        "CATEGORY", "NAME", "PORT", "STARTED", "RAM", "OWNER / CONTEXT"
    );
    for r in items {
        let port = r
            .primary_port
            .map(|p| format!(":{p}"))
            .unwrap_or_else(|| "—".to_string());
        let date = DateTime::from_timestamp(r.start_date as i64, 0)
            .map(|dt| dt.with_timezone(&Local).format("%b %d").to_string())
            .unwrap_or_else(|| "—".to_string());
        let days = ((now - r.start_date).max(0.0) / 3600.0) as u64;
        let age = if days >= 24 {
            format!("{date} ({}d)", days / 24)
        } else {
            format!("{date} ({days}h)")
        };
        let owner = match (&r.spawned_by, &r.last_client_app, r.is_orphaned) {
            (Some(s), Some(c), _) => format!("{s} -> {c}"),
            (Some(s), None, true) => format!("Orphaned ({s})"),
            (Some(s), None, false) => s.clone(),
            (None, None, true) => "Orphaned".to_string(),
            _ => r.subtitle.clone(),
        };
        println!(
            "{:<15} {:<24} {:<8} {:<12} {:<8} {}",
            r.category.simple_label(),
            r.friendly_name.chars().take(24).collect::<String>(),
            port,
            age,
            fmt_mem(r.rss_bytes),
            owner
        );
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
