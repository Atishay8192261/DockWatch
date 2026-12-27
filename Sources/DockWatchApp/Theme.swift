import DockWatchCore
import SwiftUI

enum AppPage: String, CaseIterable, Identifiable {
    case running = "Running"
    case localAI = "Local AI"

    var id: String { rawValue }
}

enum GlassShade: String, CaseIterable, Identifiable {
    case clear = "Ultra Clear"
    case frosted = "Balanced Frost"
    case highContrast = "High Contrast"

    var id: String { rawValue }

    var materialAlpha: CGFloat {
        switch self {
        case .clear: return 0.72
        case .frosted: return 0.84
        case .highContrast: return 0.95
        }
    }

    var overlayOpacity: Double {
        switch self {
        case .clear: return 0.34
        case .frosted: return 0.44
        case .highContrast: return 0.66
        }
    }
}

enum Formatters {
    private static let dateTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MMM d, h:mm a"
        return df
    }()

    private static let shortDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MMM d"
        return df
    }()

    private static let timeOnlyFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "h:mm a"
        return df
    }()

    private static let integerFormatter: NumberFormatter = {
        let nf = NumberFormatter()
        nf.numberStyle = .decimal
        return nf
    }()

    static func memory(_ bytes: UInt64, isDocker: Bool = false) -> String {
        if bytes == 0 { return isDocker ? "Docker" : "—" }
        let mb = Double(bytes) / 1_048_576.0
        if mb >= 1024 {
            return String(format: "%.1f GB", mb / 1024.0)
        }
        return String(format: "%.0f MB", max(1, mb))
    }

    static func ageBadge(_ date: Date, now: Date = Date()) -> String {
        let secs = max(0, now.timeIntervalSince(date))
        if secs < 60 { return "now" }
        let mins = Int(secs / 60)
        if mins < 60 { return "\(mins)m" }
        let hours = mins / 60
        if hours < 24 { return "\(hours)h" }
        let days = hours / 24
        return "\(days)d"
    }

    static func count(_ value: Int) -> String {
        integerFormatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    static func exactDate(_ date: Date) -> String {
        dateTimeFormatter.string(from: date)
    }

    static func shortDate(_ date: Date) -> String {
        shortDateFormatter.string(from: date)
    }

    static func timeOnly(_ date: Date) -> String {
        timeOnlyFormatter.string(from: date)
    }

    static func seconds(_ sec: Double) -> String {
        if sec < 0.1 { return String(format: "%.0f ms", sec * 1000) }
        if sec < 10 { return String(format: "%.1fs", sec) }
        return String(format: "%.0fs", sec)
    }

    static func tokPerSec(_ rate: Double) -> String {
        if rate >= 100 { return String(format: "%.0f tok/s", rate) }
        return String(format: "%.1f tok/s", rate)
    }
}

extension HealthTone {
    var color: Color {
        switch self {
        case .active: return .green
        case .idle: return .yellow
        case .orphaned: return .orange
        case .protectedDB: return .blue
        }
    }

    var pillLabel: String {
        switch self {
        case .active: return "Active"
        case .idle: return "Standing By"
        case .orphaned: return "Left Behind"
        case .protectedDB: return "Protected DB"
        }
    }
}

extension ResourceCategory {
    var tint: Color {
        switch self {
        case .model: return .purple
        case .database: return .blue
        case .webUI: return .teal
        case .server: return .secondary
        case .worker: return .orange
        }
    }
}
