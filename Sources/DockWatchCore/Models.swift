import Foundation

public enum ResourceCategory: String, CaseIterable, Codable, Sendable, Identifiable {
    case model = "Models"
    case database = "Databases"
    case webUI = "Web UI"
    case server = "Servers"
    case worker = "Workers"

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .model: return "brain.head.profile"
        case .database: return "cylinder.split.1x2"
        case .webUI: return "globe"
        case .server: return "server.rack"
        case .worker: return "gearshape.2"
        }
    }

    public var simpleLabel: String {
        switch self {
        case .model: return "Local AI"
        case .database: return "Database"
        case .webUI: return "Local Web UI"
        case .server: return "Server / API"
        case .worker: return "Background Task"
        }
    }
}

public enum HealthTone: String, Codable, Sendable {
    case active
    case idle
    case orphaned
    case protectedDB
}

public enum SortMode: String, CaseIterable, Sendable, Identifiable {
    case needsAttention = "Left Behind First"
    case oldestFirst = "Oldest First"
    case newestFirst = "Newest First"
    case heaviestRAM = "Most RAM"

    public var id: String { rawValue }
}

public enum FilterScope: String, CaseIterable, Sendable, Identifiable {
    case all = "All"
    case needsAttention = "Left Behind"
    case databases = "DBs"
    case models = "AI"
    case webUI = "Web UI"
    case servers = "Servers"

    public var id: String { rawValue }
}

public struct TrackedResource: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let pid: Int32
    public let ppid: Int32
    public let friendlyName: String
    public let subtitle: String
    public let category: ResourceCategory
    public let ports: [UInt16]
    public let primaryPort: UInt16?
    public let startDate: Date
    public let rssBytes: UInt64
    public let isOrphaned: Bool
    public let isProtected: Bool
    public let isSystemProcess: Bool
    public let isPersistentDaemon: Bool
    public let isDockerContainer: Bool
    public let dockerContainerID: String?
    public let activeClientCount: Int
    public let spawnedBy: String?
    public let lastClientApp: String?
    public let lastActiveAt: Date
    public let workingDirectory: String
    public let gitBranch: String?
    public let commandLine: String
    public let childPIDs: [Int32]
    public let serviceManager: String?
    public let plainPurpose: String

    public var primaryURL: URL? {
        guard category == .webUI, let port = primaryPort else { return nil }
        return URL(string: "http://127.0.0.1:\(port)")
    }

    public var brewStopCommand: String? {
        guard let mgr = serviceManager,
              mgr.hasPrefix("Homebrew ("),
              let range = mgr.range(of: "brew services stop "),
              let endIdx = mgr.lastIndex(of: ")")
        else { return nil }
        return String(mgr[range.lowerBound..<endIdx])
    }

    public func ageDays(relativeTo now: Date = Date()) -> Double {
        max(0, now.timeIntervalSince(startDate)) / 86_400.0
    }

    /// Single consistent definition used everywhere: badge, counts, filter, and Select Left Behind.
    public func needsAttention(relativeTo now: Date = Date()) -> Bool {
        if isProtected || isPersistentDaemon || category == .database { return false }
        return isOrphaned || (ageDays(relativeTo: now) >= 6.0 && activeClientCount == 0)
    }

    public var tone: HealthTone {
        if isProtected || category == .database { return .protectedDB }
        if needsAttention() { return .orphaned }
        if activeClientCount > 0 { return .active }
        return .idle
    }
}

public struct LoadedLLMModel: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let runtime: String
    public let port: UInt16
    public let sizeBytes: UInt64
    public let vramBytes: UInt64
    public let parameterSize: String?
    public let quantization: String?
    public let contextLength: Int?
    public let expiresAt: Date?
    public let startedAt: Date?
    public let pid: Int32?
}

public struct LLMRunMetric: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let timestamp: Date
    public let modelName: String
    public let endpoint: String
    public let promptTokens: Int
    public let generatedTokens: Int
    public let prefillMs: Double
    public let prefillTokensPerSec: Double
    public let decodeMs: Double
    public let decodeTokensPerSec: Double
    public let totalMs: Double
    public let prefixCacheRatio: Double?
    public let contextSize: Int?

    public var ttftSeconds: Double { prefillMs / 1000.0 }

    public var speedLabel: String {
        if decodeTokensPerSec >= 35 { return "Very Fast" }
        if decodeTokensPerSec >= 18 { return "Smooth" }
        if decodeTokensPerSec >= 8 { return "Steady" }
        return "Slow"
    }

    public var waitLabel: String {
        if ttftSeconds <= 1.0 { return "Instant" }
        if ttftSeconds <= 3.0 { return "Quick" }
        if ttftSeconds <= 8.0 { return "Thinking" }
        return "Heavy Prompt"
    }
}

public struct LocalChatSummary: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let modelName: String
    public let messageCount: Int
    public let lastUpdatedAt: Date
    public let lastPreview: String
    public let source: String
}

public struct LocalAISnapshot: Codable, Sendable, Equatable {
    public let loadedModels: [LoadedLLMModel]
    public let recentRuns: [LLMRunMetric]
    public let localChats: [LocalChatSummary]
    public let activeStreamingTokPerSec: Double?
    public let serverLogPath: String?

    public init(
        loadedModels: [LoadedLLMModel],
        recentRuns: [LLMRunMetric],
        localChats: [LocalChatSummary],
        activeStreamingTokPerSec: Double?,
        serverLogPath: String?
    ) {
        self.loadedModels = loadedModels
        self.recentRuns = recentRuns
        self.localChats = localChats
        self.activeStreamingTokPerSec = activeStreamingTokPerSec
        self.serverLogPath = serverLogPath
    }

    public static let empty = LocalAISnapshot(
        loadedModels: [],
        recentRuns: [],
        localChats: [],
        activeStreamingTokPerSec: nil,
        serverLogPath: nil
    )
}

public struct TerminationResult: Codable, Sendable, Equatable {
    public let resourceID: String
    public let succeeded: Bool
    public let message: String
}
