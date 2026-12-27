import AppKit
import DockWatchCore
import Foundation
import Observation

@MainActor
@Observable
final class DockWatchViewModel {
    var resources: [TrackedResource] = []
    var selectedIDs: Set<String> = []
    var expandedIDs: Set<String> = []

    var activePage: AppPage = .running
    var filterScope: FilterScope = .all
    var sortMode: SortMode = .oldestFirst
    var searchText: String = ""
    var showSystemProcesses: Bool = false

    var isPinnedToDesktop: Bool = true
    var isPanelVisible: Bool = true
    var isScreenAsleep: Bool = false

    var localAI: LocalAISnapshot = .empty
    var pendingProtectedStop: [TrackedResource]?
    var statusBanner: String?
    var lastUpdatedAt: Date = Date()
    var isRefreshing: Bool = false

    private let ledger = LedgerStore()
    private let scanner: ProcessScanner
    private let logParser = OllamaLogParser()
    private let ollamaClient = OllamaClient()
    private let chatStore = LocalChatStore()
    private var loopTask: Task<Void, Never>?
    private var bannerTask: Task<Void, Never>?

    var onWindowLevelChanged: ((Bool) -> Void)?
    var onStatusSummaryChanged: ((Int, Int, Int) -> Void)?

    init() {
        self.scanner = ProcessScanner(ledger: ledger)
    }

    func startMonitoring() {
        guard loopTask == nil else { return }
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                if !self.isScreenAsleep {
                    await self.refreshNow()
                }
                let interval = self.recommendedPollInterval()
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    func stopMonitoring() {
        loopTask?.cancel()
        loopTask = nil
    }

    func recommendedPollInterval() -> TimeInterval {
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        if isScreenAsleep { return 60 }
        if !isPanelVisible { return lowPower ? 60 : 30 }
        return lowPower ? 10 : 5
    }

    func refreshNow() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let includeSystem = showSystemProcesses
        let scannerRef = scanner
        let parserRef = logParser
        let chatsRef = chatStore

        async let scanWork = Task.detached(priority: .utility) {
            scannerRef.scan(includeSystemProcesses: includeSystem)
        }.value

        async let logWork = Task.detached(priority: .utility) {
            parserRef.readUpdates(maxRuns: 40)
        }.value

        async let chatWork = Task.detached(priority: .utility) {
            chatsRef.readRecentOllamaChats(limit: 20)
        }.value

        let scanned = await scanWork
        let logResult = await logWork
        let chats = await chatWork
        let loaded = await ollamaClient.fetchLoadedModels(from: scanned)

        self.resources = scanned
        let liveIDs = Set(scanned.map(\.id))
        self.selectedIDs = self.selectedIDs.intersection(liveIDs)
        self.expandedIDs = self.expandedIDs.intersection(liveIDs)

        self.localAI = LocalAISnapshot(
            loadedModels: loaded,
            recentRuns: logResult.runs,
            localChats: chats,
            activeStreamingTokPerSec: logResult.activeStreamingTokPerSec,
            serverLogPath: logResult.logPath
        )
        self.lastUpdatedAt = Date()
        self.onStatusSummaryChanged?(scanned.count, orphanedCount, loaded.count)
    }

    var filteredResources: [TrackedResource] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let filtered = resources.filter { item in
            switch filterScope {
            case .all: break
            case .models: if item.category != .model { return false }
            case .databases: if item.category != .database { return false }
            case .webUI: if item.category != .webUI { return false }
            case .servers: if item.category != .server && item.category != .worker { return false }
            case .orphaned: if !item.isOrphaned && item.ageDays() < 6.0 { return false }
            }

            if !query.isEmpty {
                let portStr = item.ports.map(String.init).joined(separator: " ")
                let haystack = "\(item.friendlyName) \(item.subtitle) \(portStr) \(item.spawnedBy ?? "") \(item.lastClientApp ?? "") \(item.workingDirectory) \(item.gitBranch ?? "")".lowercased()
                if !haystack.contains(query) { return false }
            }
            return true
        }

        switch sortMode {
        case .oldestFirst:
            return filtered.sorted { lhs, rhs in
                if lhs.isOrphaned != rhs.isOrphaned {
                    return lhs.isOrphaned && !rhs.isOrphaned
                }
                return lhs.startDate < rhs.startDate
            }
        case .newestFirst:
            return filtered.sorted { $0.startDate > $1.startDate }
        case .heaviestRAM:
            return filtered.sorted { $0.rssBytes > $1.rssBytes }
        }
    }

    var totalMemoryBytes: UInt64 {
        resources.reduce(0) { $0 + $1.rssBytes }
    }

    var orphanedResources: [TrackedResource] {
        resources.filter { $0.isOrphaned || ($0.category != .database && $0.ageDays() >= 6.0 && $0.activeClientCount == 0) }
    }

    var orphanedCount: Int {
        orphanedResources.count
    }

    var selectedResources: [TrackedResource] {
        resources.filter { selectedIDs.contains($0.id) }
    }

    var selectedMemoryBytes: UInt64 {
        selectedResources.reduce(0) { $0 + $1.rssBytes }
    }

    func toggleSelection(_ id: String) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    func selectAllOrphaned() {
        filterScope = .orphaned
        selectedIDs = Set(orphanedResources.map(\.id))
    }

    func clearSelection() {
        selectedIDs.removeAll()
    }

    func requestStop(_ resource: TrackedResource, force: Bool = false) {
        if resource.isProtected && !force {
            pendingProtectedStop = [resource]
            return
        }
        executeStop([resource], force: force)
    }

    func requestStopSelected() {
        let targets = selectedResources
        guard !targets.isEmpty else { return }
        if targets.contains(where: \.isProtected) {
            pendingProtectedStop = targets
            return
        }
        executeStop(targets, force: false)
    }

    func confirmProtectedStop() {
        guard let targets = pendingProtectedStop else { return }
        pendingProtectedStop = nil
        executeStop(targets, force: false)
    }

    func cancelProtectedStop() {
        pendingProtectedStop = nil
    }

    private func executeStop(_ targets: [TrackedResource], force: Bool) {
        Task {
            let results = await Task.detached(priority: .userInitiated) {
                ProcessTerminator.stopBatch(resources: targets, force: force)
            }.value

            let okCount = results.filter(\.succeeded).count
            let failed = results.filter { !$0.succeeded }
            if let firstErr = failed.first?.message, okCount == 0 {
                showBanner(firstErr)
            } else if failed.isEmpty {
                showBanner(okCount == 1 ? (results.first?.message ?? "Stopped") : "Stopped \(okCount) background items")
            } else {
                showBanner("Stopped \(okCount), \(failed.count) needed Force Stop")
            }

            selectedIDs.subtract(targets.map(\.id))
            try? await Task.sleep(for: .milliseconds(350))
            await refreshNow()
        }
    }

    func unloadModel(_ model: LoadedLLMModel) {
        Task {
            if model.runtime == "Ollama" {
                let ok = await ollamaClient.unloadOllamaModel(name: model.name, port: model.port)
                showBanner(ok ? "Unloaded \(model.name) from memory" : "Could not unload \(model.name)")
            } else if let pid = model.pid, let res = resources.first(where: { $0.pid == pid }) {
                requestStop(res)
            }
            try? await Task.sleep(for: .milliseconds(300))
            await refreshNow()
        }
    }

    func openInBrowser(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    func togglePinnedMode() {
        isPinnedToDesktop.toggle()
        onWindowLevelChanged?(isPinnedToDesktop)
    }

    private func showBanner(_ text: String) {
        bannerTask?.cancel()
        statusBanner = text
        bannerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.statusBanner = nil
        }
    }
}
