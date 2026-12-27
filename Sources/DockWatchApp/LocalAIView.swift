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
        case runs = "AI Runs & Speed"
        case chats = "Ollama Chats"
        var id: String { rawValue }
    }

    @State private var chartMetric: ChartMetric = .decodeSpeed
    @State private var feedTab: FeedTab = .runs
    @State private var selectedRunID: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                heroStatsRow
                loadedModelsSection
                performanceChartSection
                recentActivitySection
            }
            .padding(12)
        }
    }

    private var heroStatsRow: some View {
        let latest = vm.localAI.recentRuns.first
        let liveTok = vm.localAI.activeStreamingTokPerSec ?? latest?.decodeTokensPerSec
        let ttft = latest?.ttftSeconds

        return HStack(spacing: 8) {
            metricTile(
                title: "Models Awake",
                value: "\(vm.localAI.loadedModels.count)",
                caption: totalLoadedRAMLabel,
                tint: vm.localAI.loadedModels.isEmpty ? .secondary : .purple
            )
            metricTile(
                title: "Think Wait (TTFT)",
                value: ttft.map { Formatters.seconds($0) } ?? "—",
                caption: latest?.waitLabel ?? "No recent runs",
                tint: .teal
            )
            metricTile(
                title: "Writing Speed",
                value: liveTok.map { Formatters.tokPerSec($0) } ?? "—",
                caption: vm.localAI.activeStreamingTokPerSec != nil ? "Live now" : (latest?.speedLabel ?? "Idle"),
                tint: .green
            )
        }
    }

    private var totalLoadedRAMLabel: String {
        let total = vm.localAI.loadedModels.reduce(UInt64(0)) { $0 + $1.vramBytes }
        return total > 0 ? "\(Formatters.memory(total)) used" : "All asleep"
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
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 11))
    }

    private var loadedModelsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Running Models Now")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(.secondary)

            if vm.localAI.loadedModels.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "moon.zzz.fill")
                        .foregroundStyle(.secondary)
                    Text("No local AI model is loaded in GPU/RAM right now.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(10)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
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
                        Button("Sleep") {
                            vm.unloadModel(model)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    .padding(9)
                    .background(Color.purple.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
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
            bits.append("awake \(Formatters.ageBadge(started))")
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
                Picker("", selection: $chartMetric) {
                    ForEach(ChartMetric.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 195)
                .controlSize(.mini)
            }

            if runs.isEmpty {
                Text("Run a prompt through Ollama and your TTFT + tokens/sec graph will appear here automatically.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            } else {
                Chart {
                    ForEach(Array(runs.enumerated()), id: \.element.id) { idx, run in
                        let val = chartMetric == .decodeSpeed ? run.decodeTokensPerSec : run.ttftSeconds
                        AreaMark(
                            x: .value("Run", idx + 1),
                            y: .value(chartMetric.rawValue, val)
                        )
                        .foregroundStyle(
                            LinearGradient(
                                colors: [chartColor.opacity(0.35), chartColor.opacity(0.02)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .interpolationMethod(.catmullRom)

                        LineMark(
                            x: .value("Run", idx + 1),
                            y: .value(chartMetric.rawValue, val)
                        )
                        .foregroundStyle(chartColor)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                        .interpolationMethod(.catmullRom)

                        PointMark(
                            x: .value("Run", idx + 1),
                            y: .value(chartMetric.rawValue, val)
                        )
                        .foregroundStyle(chartColor)
                        .symbolSize(selectedRunID == run.id ? 60 : 28)
                    }
                }
                .frame(height: 115)
                .chartXAxis(.hidden)
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3))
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
            HStack {
                Picker("", selection: $feedTab) {
                    ForEach(FeedTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 220)
                .controlSize(.mini)
                Spacer()
            }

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

    private func runRow(_ run: LLMRunMetric) -> some View {
        let expanded = selectedRunID == run.id
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("\(Formatters.shortDate(run.timestamp)), \(Formatters.timeOnly(run.timestamp))")
                    .font(.system(size: 11, weight: .semibold))
                Text(run.endpoint)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(Formatters.seconds(run.ttftSeconds)) wait • \(Formatters.tokPerSec(run.decodeTokensPerSec))")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.teal)
            }

            HStack(spacing: 8) {
                Text("Read \(run.promptTokens) -> Wrote \(run.generatedTokens) tokens")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                if let cache = run.prefixCacheRatio, cache > 0.05 {
                    Text("\(Int(cache * 100))% cached")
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
                Text("Model: \(run.modelName) • Prefill \(Formatters.tokPerSec(run.prefillTokensPerSec)) • Total \(Formatters.seconds(run.totalMs / 1000.0))")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
        .onTapGesture {
            selectedRunID = expanded ? nil : run.id
        }
    }

    private func chatRow(_ chat: LocalChatSummary) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(chat.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                Text(Formatters.ageBadge(chat.lastUpdatedAt))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            HStack {
                Text("\(chat.modelName) • \(chat.messageCount) msgs")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.purple)
                if !chat.lastPreview.isEmpty {
                    Text("• \(chat.lastPreview)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
    }
}
