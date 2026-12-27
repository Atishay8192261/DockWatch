use chrono::{DateTime, Local};
use crossterm::event::{self, Event, KeyCode, KeyEventKind};
use dockwatch_core::DockWatchEngine;
use dockwatch_core::models::{LocalAISnapshot, ResourceCategory, TrackedResource};
use dockwatch_core::terminator;
use ratatui::layout::{Constraint, Direction, Layout, Rect};
use ratatui::style::{Color, Modifier, Style};
use ratatui::text::{Line, Span};
use ratatui::widgets::{
    Block, Borders, Clear, List, ListItem, ListState, Paragraph, Sparkline, Tabs, Wrap,
};
use std::collections::HashSet;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

#[derive(Clone, Copy, PartialEq, Eq)]
enum TabPage {
    Running,
    LocalAI,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum FilterMode {
    All,
    Models,
    Databases,
    WebUI,
    Servers,
    Orphaned,
}

impl FilterMode {
    fn label(self) -> &'static str {
        match self {
            Self::All => "All",
            Self::Models => "Models",
            Self::Databases => "Databases",
            Self::WebUI => "Web UI",
            Self::Servers => "Servers",
            Self::Orphaned => "Orphaned",
        }
    }

    fn next(self) -> Self {
        match self {
            Self::All => Self::Models,
            Self::Models => Self::Databases,
            Self::Databases => Self::WebUI,
            Self::WebUI => Self::Servers,
            Self::Servers => Self::Orphaned,
            Self::Orphaned => Self::All,
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum SortMode {
    OldestFirst,
    NewestFirst,
    HeaviestRam,
}

impl SortMode {
    fn label(self) -> &'static str {
        match self {
            Self::OldestFirst => "Oldest First",
            Self::NewestFirst => "Newest First",
            Self::HeaviestRam => "Most RAM",
        }
    }

    fn next(self) -> Self {
        match self {
            Self::OldestFirst => Self::NewestFirst,
            Self::NewestFirst => Self::HeaviestRam,
            Self::HeaviestRam => Self::OldestFirst,
        }
    }
}

struct TuiState {
    tab: TabPage,
    filter: FilterMode,
    sort: SortMode,
    show_system: bool,
    search_mode: bool,
    search_query: String,
    resources: Vec<TrackedResource>,
    local_ai: LocalAISnapshot,
    selected_ids: HashSet<String>,
    cursor: usize,
    expanded_id: Option<String>,
    pending_confirm: Option<(Vec<TrackedResource>, bool)>,
    show_tour: bool,
    status_msg: Option<String>,
    chart_ttft: bool,
    show_chats: bool,
}

impl TuiState {
    fn new(engine: &DockWatchEngine) -> Self {
        let resources = engine.scan(false);
        let local_ai = engine.local_ai_snapshot(&resources);
        let show_tour = !onboarded_marker_path().exists();
        Self {
            tab: TabPage::Running,
            filter: FilterMode::All,
            sort: SortMode::OldestFirst,
            show_system: false,
            search_mode: false,
            search_query: String::new(),
            resources,
            local_ai,
            selected_ids: HashSet::new(),
            cursor: 0,
            expanded_id: None,
            pending_confirm: None,
            show_tour,
            status_msg: None,
            chart_ttft: false,
            show_chats: false,
        }
    }

    fn refresh(&mut self, engine: &DockWatchEngine) {
        self.resources = engine.scan(self.show_system);
        self.local_ai = engine.local_ai_snapshot(&self.resources);
        let live: HashSet<&str> = self.resources.iter().map(|r| r.id.as_str()).collect();
        self.selected_ids.retain(|id| live.contains(id.as_str()));
        let len = self.filtered().len();
        if len == 0 {
            self.cursor = 0;
        } else if self.cursor >= len {
            self.cursor = len - 1;
        }
    }

    fn filtered(&self) -> Vec<TrackedResource> {
        let now = now_epoch();
        let q = self.search_query.trim().to_lowercase();

        let mut items: Vec<TrackedResource> = self
            .resources
            .iter()
            .filter(|r| match self.filter {
                FilterMode::All => true,
                FilterMode::Models => r.category == ResourceCategory::Model,
                FilterMode::Databases => r.category == ResourceCategory::Database,
                FilterMode::WebUI => r.category == ResourceCategory::WebUI,
                FilterMode::Servers => {
                    r.category == ResourceCategory::Server || r.category == ResourceCategory::Worker
                }
                FilterMode::Orphaned => {
                    r.is_orphaned
                        || (r.category != ResourceCategory::Database && r.age_days(now) >= 6.0)
                }
            })
            .filter(|r| {
                if q.is_empty() {
                    return true;
                }
                let ports = r
                    .ports
                    .iter()
                    .map(u16::to_string)
                    .collect::<Vec<_>>()
                    .join(" ");
                let hay = format!(
                    "{} {} {} {} {} {}",
                    r.friendly_name,
                    r.subtitle,
                    ports,
                    r.spawned_by.as_deref().unwrap_or(""),
                    r.last_client_app.as_deref().unwrap_or(""),
                    r.working_directory
                )
                .to_lowercase();
                hay.contains(&q)
            })
            .cloned()
            .collect();

        match self.sort {
            SortMode::OldestFirst => items.sort_by(|a, b| {
                b.is_orphaned
                    .cmp(&a.is_orphaned)
                    .then_with(|| a.start_date.total_cmp(&b.start_date))
            }),
            SortMode::NewestFirst => {
                items.sort_by(|a, b| b.start_date.total_cmp(&a.start_date))
            }
            SortMode::HeaviestRam => items.sort_by(|a, b| b.rss_bytes.cmp(&a.rss_bytes)),
        }
        items
    }

    fn orphan_count(&self) -> usize {
        let now = now_epoch();
        self.resources
            .iter()
            .filter(|r| {
                r.is_orphaned
                    || (r.category != ResourceCategory::Database
                        && r.age_days(now) >= 6.0
                        && r.active_client_count == 0)
            })
            .count()
    }
}

pub fn run_tui(engine: &DockWatchEngine) -> std::io::Result<()> {
    let mut state = TuiState::new(engine);
    let tick_rate = Duration::from_secs(5);

    ratatui::run(|terminal| {
        let mut last_tick = Instant::now();
        loop {
            terminal.draw(|frame| draw_ui(frame, &state))?;

            let timeout = tick_rate.saturating_sub(last_tick.elapsed());
            if event::poll(timeout)?
                && let Event::Key(key) = event::read()?
                && key.kind == KeyEventKind::Press
            {
                if handle_key(&mut state, key.code, engine) {
                    break Ok(());
                }
            }

            if last_tick.elapsed() >= tick_rate {
                state.refresh(engine);
                last_tick = Instant::now();
            }
        }
    })
}

fn handle_key(state: &mut TuiState, code: KeyCode, engine: &DockWatchEngine) -> bool {
    if state.show_tour {
        match code {
            KeyCode::Enter | KeyCode::Esc | KeyCode::Char(' ') | KeyCode::Char('q') => {
                state.show_tour = false;
                mark_onboarded();
            }
            _ => {}
        }
        return false;
    }

    if let Some((targets, force)) = state.pending_confirm.clone() {
        match code {
            KeyCode::Char('y') | KeyCode::Char('Y') => {
                state.pending_confirm = None;
                let results = terminator::stop_batch(&targets, force);
                let ok = results.iter().filter(|r| r.succeeded).count();
                state.status_msg = Some(format!("Stopped {ok} of {} item(s)", targets.len()));
                state.selected_ids.clear();
                state.refresh(engine);
            }
            KeyCode::Char('n') | KeyCode::Char('N') | KeyCode::Esc => {
                state.pending_confirm = None;
                state.status_msg = Some("Cancelled stop".to_string());
            }
            _ => {}
        }
        return false;
    }

    if state.search_mode {
        match code {
            KeyCode::Esc | KeyCode::Enter => {
                state.search_mode = false;
                state.cursor = 0;
            }
            KeyCode::Backspace => {
                state.search_query.pop();
                state.cursor = 0;
            }
            KeyCode::Char(ch) => {
                state.search_query.push(ch);
                state.cursor = 0;
            }
            _ => {}
        }
        return false;
    }

    match code {
        KeyCode::Char('q') | KeyCode::Esc => return true,
        KeyCode::Char('?') => {
            state.show_tour = true;
        }
        KeyCode::Tab | KeyCode::Char('1') | KeyCode::Char('2') => {
            state.tab = match code {
                KeyCode::Char('1') => TabPage::Running,
                KeyCode::Char('2') => TabPage::LocalAI,
                _ => {
                    if state.tab == TabPage::Running {
                        TabPage::LocalAI
                    } else {
                        TabPage::Running
                    }
                }
            };
        }
        KeyCode::Char('r') => {
            state.refresh(engine);
            state.status_msg = Some("Refreshed".to_string());
        }
        KeyCode::Char('/') => {
            state.search_mode = true;
        }
        KeyCode::Char('f') => {
            state.filter = state.filter.next();
            state.cursor = 0;
        }
        KeyCode::Char('s') => {
            state.sort = state.sort.next();
            state.cursor = 0;
        }
        KeyCode::Char('y') => {
            state.show_system = !state.show_system;
            state.refresh(engine);
        }
        KeyCode::Down | KeyCode::Char('j') => {
            let max = state.filtered().len();
            if max > 0 && state.cursor + 1 < max {
                state.cursor += 1;
            }
        }
        KeyCode::Up | KeyCode::Char('k') => {
            state.cursor = state.cursor.saturating_sub(1);
        }
        KeyCode::Char(' ') => {
            let items = state.filtered();
            if let Some(item) = items.get(state.cursor) {
                if !state.selected_ids.remove(&item.id) {
                    state.selected_ids.insert(item.id.clone());
                }
            }
        }
        KeyCode::Enter => {
            let items = state.filtered();
            if let Some(item) = items.get(state.cursor) {
                if state.expanded_id.as_deref() == Some(&item.id) {
                    state.expanded_id = None;
                } else {
                    state.expanded_id = Some(item.id.clone());
                }
            }
        }
        KeyCode::Char('o') => {
            let now = now_epoch();
            state.filter = FilterMode::Orphaned;
            state.selected_ids = state
                .resources
                .iter()
                .filter(|r| r.is_orphaned || (r.category != ResourceCategory::Database && r.age_days(now) >= 6.0))
                .map(|r| r.id.clone())
                .collect();
            state.cursor = 0;
        }
        KeyCode::Char('x') | KeyCode::Char('X') => {
            let force = code == KeyCode::Char('X');
            let items = state.filtered();
            let targets: Vec<TrackedResource> = if state.selected_ids.is_empty() {
                items.get(state.cursor).cloned().into_iter().collect()
            } else {
                state
                    .resources
                    .iter()
                    .filter(|r| state.selected_ids.contains(&r.id))
                    .cloned()
                    .collect()
            };

            if !targets.is_empty() {
                if targets.iter().any(|t| t.is_protected) {
                    state.pending_confirm = Some((targets, force));
                } else {
                    let results = terminator::stop_batch(&targets, force);
                    let ok = results.iter().filter(|r| r.succeeded).count();
                    state.status_msg = Some(format!("Stopped {ok} of {} item(s)", targets.len()));
                    state.selected_ids.clear();
                    state.refresh(engine);
                }
            }
        }
        KeyCode::Char('g') => {
            state.chart_ttft = !state.chart_ttft;
        }
        KeyCode::Char('c') => {
            state.show_chats = !state.show_chats;
        }
        KeyCode::Char('u') if state.tab == TabPage::LocalAI => {
            if let Some(model) = state.local_ai.loaded_models.first() {
                let ok = engine.unload_model(&model.name, model.port);
                state.status_msg = Some(if ok {
                    format!("Unloaded {} from memory", model.name)
                } else {
                    format!("Could not unload {}", model.name)
                });
                state.refresh(engine);
            }
        }
        _ => {}
    }

    false
}

fn draw_ui(frame: &mut ratatui::Frame, state: &TuiState) {
    let chunks = Layout::default()
        .direction(Direction::Vertical)
        .constraints([
            Constraint::Length(3),
            Constraint::Min(10),
            Constraint::Length(2),
        ])
        .split(frame.area());

    let total_ram: u64 = state.resources.iter().map(|r| r.rss_bytes).sum();
    let tab_idx = if state.tab == TabPage::Running { 0 } else { 1 };
    let title = format!(
        " DockWatch  |  {} Running ({})  |  {} Orphaned  |  {} AI Awake ",
        state.resources.len(),
        fmt_mem(total_ram),
        state.orphan_count(),
        state.local_ai.loaded_models.len()
    );

    let tabs = Tabs::new(vec!["[1] What's Running", "[2] Local AI"])
        .block(Block::default().borders(Borders::ALL).title(title))
        .select(tab_idx)
        .highlight_style(Style::default().fg(Color::Cyan).add_modifier(Modifier::BOLD));
    frame.render_widget(tabs, chunks[0]);

    match state.tab {
        TabPage::Running => draw_running_tab(frame, chunks[1], state),
        TabPage::LocalAI => draw_local_ai_tab(frame, chunks[1], state),
    }

    let help_line = if let Some(ref msg) = state.status_msg {
        format!(" {msg}  •  [Tab] Switch  [Space] Select  [x] Stop  [o] Pick Orphans  [f] Filter  [s] Sort  [/] Search  [q] Quit")
    } else if state.tab == TabPage::Running {
        " [Tab] Local AI  [Space] Select  [x/X] Stop/Force  [o] Pick Orphans  [f] Filter  [s] Sort  [/] Search  [Enter] Details  [q] Quit".to_string()
    } else {
        " [Tab] Running  [g] Toggle Speed/TTFT Graph  [c] Toggle Runs/Chats  [u] Unload First Model  [r] Refresh  [q] Quit".to_string()
    };
    frame.render_widget(
        Paragraph::new(help_line).style(Style::default().fg(Color::DarkGray)),
        chunks[2],
    );

    if let Some((ref targets, _)) = state.pending_confirm {
        draw_confirm_modal(frame, targets);
    } else if state.show_tour {
        draw_tour_modal(frame);
    }
}

fn draw_running_tab(frame: &mut ratatui::Frame, area: Rect, state: &TuiState) {
    let sections = Layout::default()
        .direction(Direction::Vertical)
        .constraints([
            Constraint::Length(2),
            Constraint::Min(5),
            Constraint::Length(if state.expanded_id.is_some() { 5 } else { 0 }),
        ])
        .split(area);

    let search_display = if state.search_mode {
        format!("Search: {}_", state.search_query)
    } else if state.search_query.is_empty() {
        "Search: (press /)".to_string()
    } else {
        format!("Search: {}", state.search_query)
    };

    let bar = Paragraph::new(Line::from(vec![
        Span::styled(
            format!(" Filter: {} ", state.filter.label()),
            Style::default().fg(Color::Cyan).add_modifier(Modifier::BOLD),
        ),
        Span::raw(" | "),
        Span::styled(
            format!("Sort: {} ", state.sort.label()),
            Style::default().fg(Color::Yellow),
        ),
        Span::raw(" | "),
        Span::raw(search_display),
        Span::raw(format!(" | Selected: {} ", state.selected_ids.len())),
    ]));
    frame.render_widget(bar, sections[0]);

    let items_data = state.filtered();
    let now = now_epoch();
    let list_items: Vec<ListItem> = items_data
        .iter()
        .map(|r| {
            let checked = if state.selected_ids.contains(&r.id) {
                "[✓]"
            } else {
                "[ ]"
            };
            let port_str = r
                .primary_port
                .map(|p| format!(":{p}"))
                .unwrap_or_else(|| "—".to_string());
            let age = fmt_age(r.start_date, now);
            let date_str = fmt_short_date(r.start_date);
            let who = match (&r.spawned_by, &r.last_client_app, r.is_orphaned) {
                (Some(s), Some(c), _) => format!("Started by {s} • Last: {c}"),
                (Some(s), None, true) => format!("Orphaned • Started by {s}"),
                (Some(s), None, false) => format!("Started by {s}"),
                (None, Some(c), _) => format!("Last app: {c}"),
                (None, None, true) => "Orphaned (parent closed)".to_string(),
                _ => r.subtitle.clone(),
            };
            let badge_color = if r.is_orphaned {
                Color::LightRed
            } else if r.is_protected {
                Color::LightBlue
            } else if r.active_client_count > 0 {
                Color::Green
            } else {
                Color::Yellow
            };

            let line1 = Line::from(vec![
                Span::raw(format!("{checked} ")),
                Span::styled(
                    format!("{:<10} ", r.category.simple_label()),
                    Style::default().fg(badge_color),
                ),
                Span::styled(
                    format!("{:<24} ", truncate(&r.friendly_name, 24)),
                    Style::default().add_modifier(Modifier::BOLD),
                ),
                Span::styled(format!("{:<7} ", port_str), Style::default().fg(Color::Cyan)),
                Span::raw(format!("{date_str} ({age:<4})  {:>7}", fmt_mem(r.rss_bytes))),
            ]);
            let line2 = Line::from(Span::styled(
                format!("      {who}"),
                Style::default().fg(Color::Gray),
            ));
            ListItem::new(vec![line1, line2])
        })
        .collect();

    let mut lstate = ListState::default();
    if !items_data.is_empty() {
        lstate.select(Some(state.cursor));
    }

    let list = List::new(list_items)
        .block(Block::default().borders(Borders::ALL).title("Background Services, DBs & Orphans"))
        .highlight_style(Style::default().bg(Color::DarkGray));
    frame.render_stateful_widget(list, sections[1], &mut lstate);

    if let Some(ref exp_id) = state.expanded_id
        && let Some(item) = items_data.iter().find(|i| &i.id == exp_id)
    {
        let details = Paragraph::new(vec![
            Line::from(format!(
                "PID {} (PPID {}) • Ports: {:?} • Folder: {}",
                item.pid, item.ppid, item.ports, item.working_directory
            )),
            Line::from(format!("Command: {}", truncate(&item.command_line, 110))),
        ])
        .block(Block::default().borders(Borders::ALL).title("Details"));
        frame.render_widget(details, sections[2]);
    }
}

fn draw_local_ai_tab(frame: &mut ratatui::Frame, area: Rect, state: &TuiState) {
    let chunks = Layout::default()
        .direction(Direction::Vertical)
        .constraints([
            Constraint::Length(5),
            Constraint::Length(6),
            Constraint::Min(6),
        ])
        .split(area);

    let top_cols = Layout::default()
        .direction(Direction::Horizontal)
        .constraints([
            Constraint::Percentage(33),
            Constraint::Percentage(33),
            Constraint::Percentage(34),
        ])
        .split(chunks[0]);

    let latest = state.local_ai.recent_runs.first();
    let live_tok = state
        .local_ai
        .active_streaming_tok_per_sec
        .or_else(|| latest.map(|r| r.decode_tokens_per_sec));
    let ttft = latest.map(|r| r.ttft_seconds());

    let loaded_vram: u64 = state
        .local_ai
        .loaded_models
        .iter()
        .map(|m| m.vram_bytes)
        .sum();
    let models_card = Paragraph::new(vec![
        Line::from(Span::styled(
            format!("{} Awake", state.local_ai.loaded_models.len()),
            Style::default().fg(Color::Magenta).add_modifier(Modifier::BOLD),
        )),
        Line::from(if loaded_vram > 0 {
            format!("{} RAM/VRAM", fmt_mem(loaded_vram))
        } else {
            "All models asleep".to_string()
        }),
    ])
    .block(Block::default().borders(Borders::ALL).title("Models Running"));
    frame.render_widget(models_card, top_cols[0]);

    let ttft_card = Paragraph::new(vec![
        Line::from(Span::styled(
            ttft.map(|s| format!("{s:.2}s"))
                .unwrap_or_else(|| "—".to_string()),
            Style::default().fg(Color::Cyan).add_modifier(Modifier::BOLD),
        )),
        Line::from(latest.map(|r| r.wait_label()).unwrap_or("No runs yet")),
    ])
    .block(Block::default().borders(Borders::ALL).title("Think Wait (TTFT)"));
    frame.render_widget(ttft_card, top_cols[1]);

    let speed_card = Paragraph::new(vec![
        Line::from(Span::styled(
            live_tok
                .map(|t| format!("{t:.1} tok/s"))
                .unwrap_or_else(|| "—".to_string()),
            Style::default().fg(Color::Green).add_modifier(Modifier::BOLD),
        )),
        Line::from(if state.local_ai.active_streaming_tok_per_sec.is_some() {
            "Live now"
        } else {
            latest.map(|r| r.speed_label()).unwrap_or("Idle")
        }),
    ])
    .block(Block::default().borders(Borders::ALL).title("Writing Speed"));
    frame.render_widget(speed_card, top_cols[2]);

    let spark_data: Vec<u64> = state
        .local_ai
        .recent_runs
        .iter()
        .take(30)
        .rev()
        .map(|r| {
            if state.chart_ttft {
                r.prefill_ms.max(1.0) as u64
            } else {
                (r.decode_tokens_per_sec * 10.0).max(1.0) as u64
            }
        })
        .collect();
    let chart_title = if state.chart_ttft {
        "Think Wait History (ms) [g to switch]"
    } else {
        "Writing Speed History (0.1 tok/s) [g to switch]"
    };
    let sparkline = Sparkline::default()
        .block(Block::default().borders(Borders::ALL).title(chart_title))
        .data(&spark_data)
        .style(Style::default().fg(if state.chart_ttft {
            Color::Cyan
        } else {
            Color::Green
        }));
    frame.render_widget(sparkline, chunks[1]);

    if state.show_chats {
        let items: Vec<ListItem> = state
            .local_ai
            .local_chats
            .iter()
            .take(15)
            .map(|c| {
                ListItem::new(Line::from(format!(
                    "{} ({}) — {} msgs • {}",
                    truncate(&c.title, 32),
                    c.model_name,
                    c.message_count,
                    truncate(&c.last_preview, 40)
                )))
            })
            .collect();
        let list = List::new(items).block(
            Block::default()
                .borders(Borders::ALL)
                .title("Local Ollama Chats [c for Runs]"),
        );
        frame.render_widget(list, chunks[2]);
    } else {
        let items: Vec<ListItem> = state
            .local_ai
            .recent_runs
            .iter()
            .take(15)
            .map(|r| {
                let cache_note = r
                    .prefix_cache_ratio
                    .filter(|c| *c > 0.05)
                    .map(|c| format!(" • {}% cached", (c * 100.0) as i32))
                    .unwrap_or_default();
                ListItem::new(Line::from(format!(
                    "{}  {}  {} in->{} out  {:.2}s wait  {:.1} tok/s{cache_note}",
                    fmt_time(r.timestamp),
                    truncate(&r.endpoint, 14),
                    r.prompt_tokens,
                    r.generated_tokens,
                    r.ttft_seconds(),
                    r.decode_tokens_per_sec
                )))
            })
            .collect();
        let list = List::new(items).block(
            Block::default()
                .borders(Borders::ALL)
                .title("Recent AI Runs (server.log) [c for Chats]"),
        );
        frame.render_widget(list, chunks[2]);
    }
}

fn draw_tour_modal(frame: &mut ratatui::Frame) {
    let area = centered_rect(72, 58, frame.area());
    frame.render_widget(Clear, area);
    let lines = vec![
        Line::from(Span::styled(
            "Welcome to DockWatch — 10-Second Guide",
            Style::default().fg(Color::Cyan).add_modifier(Modifier::BOLD),
        )),
        Line::from(""),
        Line::from("1. Oldest & orphaned background apps appear right at the top."),
        Line::from("   • Red = Orphaned   • Blue = Database   • Green = Active now"),
        Line::from(""),
        Line::from("2. Clean up multiple items without hunting for PIDs:"),
        Line::from("   • [Space] Check boxes    • [o] Pick all orphans    • [x] Stop selected"),
        Line::from("   • [f] Filter by Model / DB / Web UI / Server    • [/] Search"),
        Line::from(""),
        Line::from("3. Local AI Tab ([2] or [Tab]):"),
        Line::from("   • Live Models Awake, Think Wait (TTFT), Speed (tok/s), Graph & Chats"),
        Line::from(""),
        Line::from(Span::styled(
            "Press [Enter] or [Esc] to start (press [?] anytime to reopen)",
            Style::default().fg(Color::Yellow).add_modifier(Modifier::BOLD),
        )),
    ];
    let modal = Paragraph::new(lines).wrap(Wrap { trim: true }).block(
        Block::default()
            .borders(Borders::ALL)
            .title(" Quick Start ")
            .style(Style::default().fg(Color::Cyan)),
    );
    frame.render_widget(modal, area);
}

fn onboarded_marker_path() -> std::path::PathBuf {
    let base = std::env::var_os("XDG_CONFIG_HOME")
        .map(std::path::PathBuf::from)
        .or_else(|| {
            std::env::var_os("HOME")
                .or_else(|| std::env::var_os("USERPROFILE"))
                .map(|h| std::path::PathBuf::from(h).join(".config"))
        })
        .unwrap_or_else(std::env::temp_dir);
    base.join("dockwatch").join("onboarded")
}

fn mark_onboarded() {
    let path = onboarded_marker_path();
    if let Some(parent) = path.parent() {
        let _ = std::fs::create_dir_all(parent);
    }
    let _ = std::fs::write(path, b"1");
}

fn draw_confirm_modal(frame: &mut ratatui::Frame, targets: &[TrackedResource]) {
    let area = centered_rect(64, 30, frame.area());
    frame.render_widget(Clear, area);
    let names = targets
        .iter()
        .filter(|t| t.is_protected)
        .map(|t| t.friendly_name.as_str())
        .collect::<Vec<_>>()
        .join(", ");
    let text = format!(
        "Protected database selected:\n{names}\n\nStopping a database may interrupt active writes.\n\nPress [y] to Stop Anyway or [n] to Cancel."
    );
    let modal = Paragraph::new(text)
        .wrap(Wrap { trim: true })
        .block(
            Block::default()
                .borders(Borders::ALL)
                .title(" Confirm Database Stop ")
                .style(Style::default().fg(Color::Yellow)),
        );
    frame.render_widget(modal, area);
}

fn centered_rect(percent_x: u16, percent_y: u16, r: Rect) -> Rect {
    let popup_layout = Layout::default()
        .direction(Direction::Vertical)
        .constraints([
            Constraint::Percentage((100 - percent_y) / 2),
            Constraint::Percentage(percent_y),
            Constraint::Percentage((100 - percent_y) / 2),
        ])
        .split(r);

    Layout::default()
        .direction(Direction::Horizontal)
        .constraints([
            Constraint::Percentage((100 - percent_x) / 2),
            Constraint::Percentage(percent_x),
            Constraint::Percentage((100 - percent_x) / 2),
        ])
        .split(popup_layout[1])[1]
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

fn fmt_age(start_sec: f64, now_sec: f64) -> String {
    let diff = (now_sec - start_sec).max(0.0) as u64;
    if diff < 60 {
        return "now".to_string();
    }
    let mins = diff / 60;
    if mins < 60 {
        return format!("{mins}m");
    }
    let hours = mins / 60;
    if hours < 24 {
        return format!("{hours}h");
    }
    format!("{}d", hours / 24)
}

fn fmt_short_date(epoch: f64) -> String {
    DateTime::from_timestamp(epoch as i64, 0)
        .map(|dt| dt.with_timezone(&Local).format("%b %d").to_string())
        .unwrap_or_else(|| "—".to_string())
}

fn fmt_time(epoch: f64) -> String {
    DateTime::from_timestamp(epoch as i64, 0)
        .map(|dt| dt.with_timezone(&Local).format("%H:%M").to_string())
        .unwrap_or_else(|| "—".to_string())
}

fn truncate(s: &str, max_chars: usize) -> String {
    if s.chars().count() <= max_chars {
        s.to_string()
    } else {
        let mut out: String = s.chars().take(max_chars.saturating_sub(1)).collect();
        out.push('…');
        out
    }
}

fn now_epoch() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs_f64())
        .unwrap_or(0.0)
}
