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
    var sortMode: SortMode = .needsAttention
    var searchText: String = ""
    var showSystemProcesses: Bool = false

    var isPinnedToDesktop: Bool = UserDefaults.standard.object(forKey: "DockWatchPinnedToDesktop") as? Bool ?? false
    var isGhostFadeEnabled: Bool = UserDefaults.standard.object(forKey: "DockWatchGhostFade") as? Bool ?? false
    var hideDockIcon: Bool = UserDefaults.standard.bool(forKey: "DockWatchHideDockIcon")
    var glassShade: GlassShade = GlassShade(rawValue: UserDefaults.standard.string(forKey: "DockWatchGlassShade") ?? "") ?? .clear
    var isOnboardingActive: Bool = false
    var isMenuTracking: Bool = false
    var isPanelVisible: Bool = true
    var isScreenAsleep: Bool = false

    var localAI: LocalAISnapshot = .empty
    var pendingProtectedStop: [TrackedResource]? {
        didSet { onGhostStateChanged?() }
    }
    var retryForceTargets: [TrackedResource]? {
        didSet { onGhostStateChanged?() }
    }
    var statusBanner: String?
    var lastUpdatedAt: Date = Date()
    var isRefreshing: Bool = false

    private var loopTask: Task<Void, Never>?
    private var bannerTask: Task<Void, Never>?

    var onWindowLevelChanged: ((Bool) -> Void)?
    var onGhostStateChanged: (() -> Void)?
    var onDockVisibilityChanged: ((Bool) -> Void)?
    var onStatusSummaryChanged: ((Int, Int, Int) -> Void)?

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
        let (scanned, aiSnap) = await Task.detached(priority: .utility) {
            let items = RustEngine.scan(includeSystemProcesses: includeSystem)
            let ai = RustEngine.localAISnapshot(from: items)
            return (items, ai)
        }.value

        self.resources = scanned
        let liveIDs = Set(scanned.map(\.id))
        self.selectedIDs = self.selectedIDs.intersection(liveIDs)
        self.expandedIDs = self.expandedIDs.intersection(liveIDs)
        self.localAI = aiSnap
        self.lastUpdatedAt = Date()
        self.onStatusSummaryChanged?(scanned.count, attentionCount, aiSnap.loadedModels.count)
    }

    func count(for scope: FilterScope) -> Int {
        let now = Date()
        switch scope {
        case .all: return resources.count
        case .needsAttention: return resources.filter { $0.needsAttention(relativeTo: now) }.count
        case .databases: return resources.filter { $0.category == .database }.count
        case .models: return resources.filter { $0.category == .model }.count
        case .webUI: return resources.filter { $0.category == .webUI }.count
        case .servers: return resources.filter { $0.category == .server || $0.category == .worker }.count
        }
    }

    var filteredResources: [TrackedResource] {
        let now = Date()
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let filtered = resources.filter { item in
            switch filterScope {
            case .all: break
            case .needsAttention: if !item.needsAttention(relativeTo: now) { return false }
            case .databases: if item.category != .database { return false }
            case .models: if item.category != .model { return false }
            case .webUI: if item.category != .webUI { return false }
            case .servers: if item.category != .server && item.category != .worker { return false }
            }

            if !query.isEmpty {
                let portStr = item.ports.map { String($0) }.joined(separator: " ")
                let haystack = "\(item.pid) \(item.friendlyName) \(item.subtitle) \(portStr) \(item.spawnedBy ?? "") \(item.lastClientApp ?? "") \(item.workingDirectory) \(item.gitBranch ?? "")".lowercased()
                if !haystack.contains(query) { return false }
            }
            return true
        }

        switch sortMode {
        case .needsAttention:
            return filtered.sorted { lhs, rhs in
                let la = lhs.needsAttention(relativeTo: now)
                let ra = rhs.needsAttention(relativeTo: now)
                if la != ra { return la && !ra }
                return lhs.startDate < rhs.startDate
            }
        case .oldestFirst:
            return filtered.sorted { $0.startDate < $1.startDate }
        case .newestFirst:
            return filtered.sorted { $0.startDate > $1.startDate }
        case .heaviestRAM:
            return filtered.sorted { $0.rssBytes > $1.rssBytes }
        }
    }

    var totalMemoryBytes: UInt64 {
        resources.reduce(0) { $0 + $1.rssBytes }
    }

    var attentionResources: [TrackedResource] {
        let now = Date()
        return resources.filter { $0.needsAttention(relativeTo: now) }
    }

    var attentionCount: Int {
        attentionResources.count
    }

    var idleAIRuntimes: [TrackedResource] {
        resources.filter { $0.category == .model && !$0.ports.isEmpty }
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

    func selectAllAttention() {
        filterScope = .needsAttention
        selectedIDs = Set(attentionResources.map(\.id))
    }

    func selectAllVisible() {
        selectedIDs = Set(filteredResources.map(\.id))
    }

    func clearSelection() {
        selectedIDs.removeAll()
    }

    func requestStop(_ resource: TrackedResource, force: Bool = false) {
        if (resource.isProtected || resource.rssBytes >= 500 * 1024 * 1024) && !force {
            pendingProtectedStop = [resource]
            return
        }
        executeStop([resource], force: force)
    }

    func requestStopSelected() {
        let targets = selectedResources
        guard !targets.isEmpty else { return }
        if targets.contains(where: { $0.isProtected || $0.rssBytes >= 500 * 1024 * 1024 }) {
            pendingProtectedStop = targets
            return
        }
        executeStop(targets, force: false)
    }

    func confirmStopSafeOnly() {
        guard let targets = pendingProtectedStop else { return }
        let safe = targets.filter { !$0.isProtected }
        pendingProtectedStop = nil
        if !safe.isEmpty {
            executeStop(safe, force: false)
        }
    }

    func confirmStopAll() {
        guard let targets = pendingProtectedStop else { return }
        pendingProtectedStop = nil
        executeStop(targets, force: false)
    }

    func cancelProtectedStop() {
        pendingProtectedStop = nil
    }

    func forceStopPending() {
        guard let targets = retryForceTargets else { return }
        retryForceTargets = nil
        executeStop(targets, force: true)
    }

    private func executeStop(_ targets: [TrackedResource], force: Bool) {
        Task {
            let results = await Task.detached(priority: .userInitiated) {
                RustEngine.stopBatch(resources: targets, force: force)
            }.value

            let okCount = results.filter(\.succeeded).count
            let failedIDs = Set(results.filter { !$0.succeeded }.map(\.resourceID))
            let failedTargets = targets.filter { failedIDs.contains($0.id) }

            if failedTargets.isEmpty {
                retryForceTargets = nil
                showBanner(okCount == 1 ? (results.first?.message ?? "Stopped") : "Stopped \(okCount) background items")
            } else {
                retryForceTargets = failedTargets
                showBanner("Stopped \(okCount), \(failedTargets.count) still running — Force Stop?")
            }

            selectedIDs.subtract(targets.filter { !failedIDs.contains($0.id) }.map(\.id))
            try? await Task.sleep(for: .milliseconds(350))
            await refreshNow()
        }
    }

    func unloadModel(_ model: LoadedLLMModel) {
        Task {
            if model.runtime == "Ollama" {
                let ok = await Task.detached(priority: .userInitiated) {
                    RustEngine.unloadModel(name: model.name, port: model.port)
                }.value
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

    func revealInFinder(_ path: String) {
        guard !path.isEmpty else { return }
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
    }

    func copyToClipboard(_ text: String, label: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showBanner("Copied \(label)")
    }

    func togglePinnedMode() {
        isPinnedToDesktop.toggle()
        UserDefaults.standard.set(isPinnedToDesktop, forKey: "DockWatchPinnedToDesktop")
        onWindowLevelChanged?(isPinnedToDesktop)
        onGhostStateChanged?()
        if isPinnedToDesktop {
            showTransientBanner("Pinned to Wallpaper — press ⌥⌘D or click Dock icon to bring back On Top")
        } else {
            showTransientBanner("Floating On Top — stays above windows cleanly")
        }
    }

    func toggleGhostFade() {
        isGhostFadeEnabled.toggle()
        UserDefaults.standard.set(isGhostFadeEnabled, forKey: "DockWatchGhostFade")
        onGhostStateChanged?()
        showTransientBanner(
            isGhostFadeEnabled
                ? "Ghost ON — turns see-through until you hover"
                : "Ghost OFF — stays crystal clear while floating"
        )
    }

    func setHideDockIcon(_ hidden: Bool) {
        hideDockIcon = hidden
        UserDefaults.standard.set(hidden, forKey: "DockWatchHideDockIcon")
        onDockVisibilityChanged?(hidden)
    }

    func setGlassShade(_ shade: GlassShade) {
        glassShade = shade
        UserDefaults.standard.set(shade.rawValue, forKey: "DockWatchGlassShade")
    }

    func showTransientBanner(_ text: String) {
        showBanner(text)
    }

    private func showBanner(_ text: String) {
        bannerTask?.cancel()
        statusBanner = text
        bannerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.statusBanner = nil
            self?.retryForceTargets = nil
        }
    }
}
