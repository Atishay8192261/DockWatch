import Charts
import DockWatchCore
import SwiftUI

struct LocalAIView: View {
    @Bindable var vm: DockWatchViewModel

    enum ChartMetric: String, CaseIterable, Identifiable {
        case decodeSpeed = "Speed (tok/s)"
        case ttftWait = "Think Wait (s)"
        var id: String { rawValue }
    }

    enum FeedTab: String, CaseIterable, Identifiable {
        case runs = "AI Runs"
        case chats = "Ollama Chats"
        var id: String { rawValue }
    }

    @State private var chartMetric: ChartMetric = .decodeSpeed
    @State private var feedTab: FeedTab = .runs
    @State private var selectedRunID: String?
    @State private var selectedChatID: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                heroStatsRow
                loadedModelsSection
                performanceChartSection
                recentActivitySection
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 16)
        }
    }

    private var heroStatsRow: some View {
        let latest = vm.localAI.recentRuns.first
        let liveTok = vm.localAI.activeStreamingTokPerSec ?? latest?.decodeTokensPerSec
        let ttft = latest?.ttftSeconds
        let hasAwakeModels = !vm.localAI.loadedModels.isEmpty
        let idleServers = vm.idleAIRuntimes

        let waitTitle = hasAwakeModels ? "Think Wait (TTFT)" : "Last Think Wait"
        let speedTitle = vm.localAI.activeStreamingTokPerSec != nil
            ? "Live Writing Speed"
            : (hasAwakeModels ? "Writing Speed" : "Last Speed")

        return HStack(spacing: 8) {
            metricTile(
                title: "Models Awake",
                value: "\(vm.localAI.loadedModels.count)",
                caption: hasAwakeModels
                    ? totalLoadedRAMLabel
                    : (idleServers.isEmpty ? "All asleep" : "Server ready (0 in VRAM)"),
                tint: hasAwakeModels ? .purple : .secondary
            )
            metricTile(
                title: waitTitle,
                value: ttft.map { Formatters.seconds($0) } ?? "—",
                caption: latest.map { "\($0.waitLabel) • \($0.modelName)" } ?? "No runs logged yet",
                tint: hasAwakeModels ? .teal : .teal.opacity(0.75)
            )
            metricTile(
                title: speedTitle,
                value: liveTok.map { Formatters.tokPerSec($0) } ?? "—",
                caption: vm.localAI.activeStreamingTokPerSec != nil
                    ? "Generating right now"
                    : (latest.map { "\($0.speedLabel) • \(Formatters.shortDate($0.timestamp))" } ?? "Idle"),
                tint: hasAwakeModels || vm.localAI.activeStreamingTokPerSec != nil ? .green : .green.opacity(0.75)
            )
        }
    }

    private var totalLoadedRAMLabel: String {
        let total = vm.localAI.loadedModels.reduce(UInt64(0)) { $0 + $1.vramBytes }
        return total > 0 ? "\(Formatters.memory(total)) used" : "Loaded in memory"
    }

    private func metricTile(title: String, value: String, caption: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
            Text(caption)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 11))
    }

    private var loadedModelsSection: some View {
        let idleServers = vm.idleAIRuntimes
        return VStack(alignment: .leading, spacing: 6) {
            Text("Running Models Now")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(.secondary)

            if vm.localAI.loadedModels.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: idleServers.isEmpty ? "moon.zzz.fill" : "bolt.horizontal.circle")
                        .foregroundStyle(idleServers.isEmpty ? Color.secondary : Color.purple)
                    if idleServers.isEmpty {
                        Text("No local AI runtime or model is loaded right now.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    } else {
                        let summary = idleServers.map { s in
                            let portStr = s.primaryPort.map { ":\(String($0))" } ?? ""
                            return "\(s.friendlyName) \(portStr)"
                        }.joined(separator: ", ")
                        Text("\(summary) running (0 loaded in VRAM right now).")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                }
                .padding(10)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
            } else {
                ForEach(vm.localAI.loadedModels) { model in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(Color.purple)
                            .frame(width: 7, height: 7)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(model.name)
                                    .font(.system(size: 12, weight: .semibold))
                                if let quant = model.quantization {
                                    Text(quant)
                                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.purple.opacity(0.15), in: Capsule())
                                }
                            }
                            Text(modelSubtitle(model))
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            vm.unloadModel(model)
                        } label: {
                            Text("Sleep")
                                .font(.system(size: 10.5, weight: .semibold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Color.purple.opacity(0.22), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(9)
                    .background(Color.purple.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    private func modelSubtitle(_ model: LoadedLLMModel) -> String {
        var bits: [String] = [model.runtime, ":\(String(model.port))"]
        if model.vramBytes > 0 {
            bits.append(Formatters.memory(model.vramBytes))
        }
        if let started = model.startedAt {
            bits.append("loaded \(Formatters.ageBadge(started)) ago")
        }
        if let exp = model.expiresAt, exp > Date() {
            let mins = max(1, Int(exp.timeIntervalSinceNow / 60))
            bits.append("sleeps in \(mins)m")
        }
        if let ctx = model.contextLength {
            bits.append("\(ctx / 1024)k ctx")
        }
        return bits.joined(separator: " • ")
    }

    private var performanceChartSection: some View {
        let runs = Array(vm.localAI.recentRuns.prefix(18).reversed())
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Recent Speed & Wait History")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 2) {
                    ForEach(ChartMetric.allCases) { metric in
                        let active = chartMetric == metric
                        Button {
                            chartMetric = metric
                        } label: {
                            Text(metric.rawValue)
                                .font(.system(size: 10, weight: active ? .bold : .medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(active ? Color.primary.opacity(0.16) : Color.clear, in: Capsule())
                                .foregroundStyle(active ? .primary : .secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(Color.primary.opacity(0.08), in: Capsule())
            }

            if runs.isEmpty {
                let nonOllama = !vm.localAI.loadedModels.isEmpty && vm.localAI.serverLogPath == nil
                Text(
                    nonOllama
                        ? "Model awake via OpenAI-compatible runtime. Speed history graph currently parses Ollama server logs."
                        : "Run a prompt through Ollama and your TTFT + tokens/sec graph will appear here automatically."
                )
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
            } else {
                VStack(spacing: 4) {
                    if let selID = selectedRunID, let sel = runs.first(where: { $0.id == selID }) {
                        HStack {
                            Text("\(sel.modelName) • \(Formatters.timeOnly(sel.timestamp))")
                                .font(.system(size: 10, weight: .semibold))
                            Spacer()
                            Text("\(Formatters.seconds(sel.ttftSeconds)) wait • \(Formatters.tokPerSec(sel.decodeTokensPerSec))")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(chartColor)
                        }
                        .padding(.horizontal, 4)
                    }

                    Chart {
                        ForEach(Array(runs.enumerated()), id: \.element.id) { idx, run in
                            let val = chartMetric == .decodeSpeed ? run.decodeTokensPerSec : run.ttftSeconds
                            BarMark(
                                x: .value("Run", String(idx)),
                                y: .value(chartMetric.rawValue, val),
                                width: .ratio(0.68)
                            )
                            .foregroundStyle(
                                selectedRunID == run.id ? chartColor : chartColor.opacity(0.78)
                            )
                            .cornerRadius(3)
                        }
                    }
                    .frame(height: 110)
                    .chartXAxis(.hidden)
                    .chartYAxis {
                        AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                            AxisGridLine().foregroundStyle(Color.primary.opacity(0.1))
                            AxisValueLabel {
                                if let num = value.as(Double.self) {
                                    Text(
                                        chartMetric == .decodeSpeed
                                            ? "\(Int(num)) tok/s"
                                            : String(format: "%.1fs", num)
                                    )
                                    .font(.system(size: 9))
                                }
                            }
                        }
                    }
                    .chartOverlay { proxy in
                        GeometryReader { geo in
                            Rectangle()
                                .fill(.clear)
                                .contentShape(Rectangle())
                                .onTapGesture { location in
                                    if let plotFrame = proxy.plotFrame {
                                        let origin = geo[plotFrame].origin
                                        let relX = location.x - origin.x
                                        if let key: String = proxy.value(atX: relX),
                                           let idx = Int(key),
                                           runs.indices.contains(idx) {
                                            let tappedID = runs[idx].id
                                            selectedRunID = (selectedRunID == tappedID) ? nil : tappedID
                                        }
                                    }
                                }
                        }
                    }

                    if let first = runs.first, let last = runs.last {
                        HStack {
                            Text(Formatters.timeOnly(first.timestamp))
                            Spacer()
                            Text("Tap bar or row to inspect")
                                .foregroundStyle(.secondary.opacity(0.75))
                            Spacer()
                            Text(Formatters.timeOnly(last.timestamp))
                        }
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private var chartColor: Color {
        chartMetric == .decodeSpeed ? .green : .teal
    }

    private var recentActivitySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 2) {
                feedPill(tab: .runs, title: "AI Runs (\(vm.localAI.recentRuns.count))")
                feedPill(tab: .chats, title: "Ollama Chats (\(vm.localAI.localChats.count))")
            }
            .padding(2)
            .background(Color.primary.opacity(0.08), in: Capsule())

            if feedTab == .runs {
                if vm.localAI.recentRuns.isEmpty {
                    Text("No parsed inference runs yet.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(8)
                } else {
                    ForEach(vm.localAI.recentRuns.prefix(12)) { run in
                        runRow(run)
                    }
                }
            } else {
                if vm.localAI.localChats.isEmpty {
                    Text("No Ollama desktop app chats found locally.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(8)
                } else {
                    ForEach(vm.localAI.localChats.prefix(12)) { chat in
                        chatRow(chat)
                    }
                }
            }
        }
    }

    private func feedPill(tab: FeedTab, title: String) -> some View {
        let active = feedTab == tab
        return Button {
            feedTab = tab
        } label: {
            Text(title)
                .font(.system(size: 10.5, weight: active ? .bold : .medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(active ? Color.primary.opacity(0.16) : Color.clear, in: Capsule())
                .foregroundStyle(active ? .primary : .secondary)
        }
        .buttonStyle(.plain)
    }

    private func runRow(_ run: LLMRunMetric) -> some View {
        let expanded = selectedRunID == run.id
        let total = max(1.0, run.prefillMs + run.decodeMs)
        let waitFraction = max(0.04, min(0.96, run.prefillMs / total))

        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(run.modelName)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(.purple)
                Text("• \(Formatters.shortDate(run.timestamp)), \(Formatters.timeOnly(run.timestamp))")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(Formatters.seconds(run.ttftSeconds)) wait • \(Formatters.tokPerSec(run.decodeTokensPerSec))")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.teal)
            }

            HStack(spacing: 8) {
                Text("\(Formatters.count(run.promptTokens)) in → \(Formatters.count(run.generatedTokens)) out")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                if let cache = run.prefixCacheRatio, cache > 0.05 {
                    Text("\(Int(cache * 100))% prompt reused")
                        .font(.system(size: 9.5, weight: .semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.green.opacity(0.16), in: Capsule())
                        .foregroundStyle(.green)
                }
                Spacer()
                Text(run.speedLabel)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            if expanded {
                VStack(alignment: .leading, spacing: 4) {
                    GeometryReader { geo in
                        HStack(spacing: 1) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color.teal)
                                .frame(width: geo.size.width * waitFraction)
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color.green)
                        }
                    }
                    .frame(height: 4)

                    Text("Endpoint: \(run.endpoint) • Prefill \(Formatters.tokPerSec(run.prefillTokensPerSec)) • Total \(Formatters.seconds(run.totalMs / 1000.0))")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 9)
                .fill(expanded ? Color.teal.opacity(0.10) : Color.primary.opacity(0.045))
        )
        .contentShape(Rectangle())
        .onTapGesture {
            selectedRunID = expanded ? nil : run.id
        }
    }

    private func chatRow(_ chat: LocalChatSummary) -> some View {
        let expanded = selectedChatID == chat.id
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(chat.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                Text(Formatters.ageBadge(chat.lastUpdatedAt))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Text("\(chat.modelName) • \(chat.messageCount) msgs")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.purple)
            if !chat.lastPreview.isEmpty {
                Text(chat.lastPreview)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(expanded ? 5 : 2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
        .contentShape(Rectangle())
        .onTapGesture {
            selectedChatID = expanded ? nil : chat.id
        }
    }
}
