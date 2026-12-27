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
    case oldestFirst = "Oldest First"
    case newestFirst = "Newest First"
    case heaviestRAM = "Most RAM"

    public var id: String { rawValue }
}

public enum FilterScope: String, CaseIterable, Sendable, Identifiable {
    case all = "All"
    case models = "Models"
    case databases = "Databases"
    case webUI = "Web UI"
    case servers = "Servers"
    case orphaned = "Orphaned"

    public var id: String { rawValue }
}

public struct RawProcessSnapshot: Sendable {
    public let pid: Int32
    public let ppid: Int32
    public let uid: UInt32
    public let startDate: Date
    public let rssBytes: UInt64
    public let cpuTotalNs: UInt64
    public let name: String
    public let execPath: String
    public let cwd: String
    public let cmdline: String
    public let listeningPorts: [UInt16]
    public let establishedLocalPorts: [UInt16]
    public let establishedRemotePorts: [UInt16]

    public init(
        pid: Int32,
        ppid: Int32,
        uid: UInt32,
        startDate: Date,
        rssBytes: UInt64,
        cpuTotalNs: UInt64,
        name: String,
        execPath: String,
        cwd: String,
        cmdline: String,
        listeningPorts: [UInt16],
        establishedLocalPorts: [UInt16] = [],
        establishedRemotePorts: [UInt16] = []
    ) {
        self.pid = pid
        self.ppid = ppid
        self.uid = uid
        self.startDate = startDate
        self.rssBytes = rssBytes
        self.cpuTotalNs = cpuTotalNs
        self.name = name
        self.execPath = execPath
        self.cwd = cwd
        self.cmdline = cmdline
        self.listeningPorts = listeningPorts
        self.establishedLocalPorts = establishedLocalPorts
        self.establishedRemotePorts = establishedRemotePorts
    }
}

public struct OwnershipRecord: Codable, Sendable, Equatable {
    public let identityKey: String
    public var spawnedBy: String?
    public var lastClientApp: String?
    public var firstSeenAt: Date
    public var lastActiveAt: Date

    public init(
        identityKey: String,
        spawnedBy: String?,
        lastClientApp: String?,
        firstSeenAt: Date,
        lastActiveAt: Date
    ) {
        self.identityKey = identityKey
        self.spawnedBy = spawnedBy
        self.lastClientApp = lastClientApp
        self.firstSeenAt = firstSeenAt
        self.lastActiveAt = lastActiveAt
    }
}

public struct TrackedResource: Identifiable, Sendable, Equatable {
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

    public var primaryURL: URL? {
        guard category == .webUI, let port = primaryPort else { return nil }
        return URL(string: "http://127.0.0.1:\(port)")
    }

    public var tone: HealthTone {
        if isOrphaned { return .orphaned }
        if category == .database { return .protectedDB }
        if activeClientCount > 0 { return .active }
        return .idle
    }

    public func ageDays(relativeTo now: Date = Date()) -> Double {
        max(0, now.timeIntervalSince(startDate)) / 86_400.0
    }
}

public struct LoadedLLMModel: Identifiable, Sendable, Equatable {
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

    public init(
        id: String,
        name: String,
        runtime: String,
        port: UInt16,
        sizeBytes: UInt64,
        vramBytes: UInt64,
        parameterSize: String?,
        quantization: String?,
        contextLength: Int?,
        expiresAt: Date?,
        startedAt: Date?,
        pid: Int32?
    ) {
        self.id = id
        self.name = name
        self.runtime = runtime
        self.port = port
        self.sizeBytes = sizeBytes
        self.vramBytes = vramBytes
        self.parameterSize = parameterSize
        self.quantization = quantization
        self.contextLength = contextLength
        self.expiresAt = expiresAt
        self.startedAt = startedAt
        self.pid = pid
    }
}

public struct LLMRunMetric: Identifiable, Sendable, Equatable {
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

public struct LocalChatSummary: Identifiable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let modelName: String
    public let messageCount: Int
    public let lastUpdatedAt: Date
    public let lastPreview: String
    public let source: String

    public init(
        id: String,
        title: String,
        modelName: String,
        messageCount: Int,
        lastUpdatedAt: Date,
        lastPreview: String,
        source: String
    ) {
        self.id = id
        self.title = title
        self.modelName = modelName
        self.messageCount = messageCount
        self.lastUpdatedAt = lastUpdatedAt
        self.lastPreview = lastPreview
        self.source = source
    }
}

public struct LocalAISnapshot: Sendable, Equatable {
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
