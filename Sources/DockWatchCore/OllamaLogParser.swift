import Foundation

public struct OllamaLogResult: Sendable {
    public let runs: [LLMRunMetric]
    public let activeStreamingTokPerSec: Double?
    public let lastObservedModelName: String?
    public let logPath: String?
}

public final class OllamaLogParser: @unchecked Sendable {
    private let lock = NSLock()
    private var lastOffset: UInt64 = 0
    private var lastInode: UInt64?
    private var cachedRuns: [LLMRunMetric] = []
    private var currentModelName: String = "Local Model"
    private var pendingTiming: PendingSlotTiming?
    private var latestStreamingTokPerSec: Double?
    private var latestStreamingUpdatedAt: Date?

    private struct PendingSlotTiming {
        var taskID: String
        var contextSize: Int?
        var prefixCacheRatio: Double?
        var promptTokens: Int = 0
        var generatedTokens: Int = 0
        var prefillMs: Double = 0
        var prefillTokPerSec: Double = 0
        var decodeMs: Double = 0
        var decodeTokPerSec: Double = 0
        var totalMs: Double = 0
    }

    private let logDirectory: URL

    public init(logDirectory: URL? = nil) {
        if let logDirectory {
            self.logDirectory = logDirectory
        } else {
            self.logDirectory = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".ollama/logs", isDirectory: true)
        }
    }

    public func readUpdates(maxRuns: Int = 60) -> OllamaLogResult {
        lock.lock()
        defer { lock.unlock() }

        let serverLog = logDirectory.appendingPathComponent("server.log")
        guard FileManager.default.fileExists(atPath: serverLog.path) else {
            return OllamaLogResult(
                runs: Array(cachedRuns.prefix(maxRuns)),
                activeStreamingTokPerSec: nil,
                lastObservedModelName: nil,
                logPath: nil
            )
        }

        let attrs = try? FileManager.default.attributesOfItem(atPath: serverLog.path)
        let fileSize = (attrs?[.size] as? NSNumber)?.uint64Value ?? 0
        let inode = (attrs?[.systemFileNumber] as? NSNumber)?.uint64Value

        // Reset incremental pointer on log rotation or truncation
        if lastInode != inode || fileSize < lastOffset {
            lastOffset = 0
            lastInode = inode
            cachedRuns.removeAll()
            pendingTiming = nil

            // On initial read of very large logs (>10 MB), read the last 10 MB so startup stays fast & light
            if fileSize > 10_000_000 {
                lastOffset = fileSize - 10_000_000
            }
        }

        if fileSize > lastOffset, let handle = try? FileHandle(forReadingFrom: serverLog) {
            defer { try? handle.close() }
            try? handle.seek(toOffset: lastOffset)
            let chunk = handle.readDataToEndOfFile()
            lastOffset += UInt64(chunk.count)
            if let text = String(data: chunk, encoding: .utf8) ?? String(data: chunk, encoding: .ascii) {
                parseLines(text.components(separatedBy: .newlines))
            }
        }

        if let updated = latestStreamingUpdatedAt, Date().timeIntervalSince(updated) > 6 {
            latestStreamingTokPerSec = nil
        }

        let sorted = cachedRuns.sorted { $0.timestamp > $1.timestamp }
        return OllamaLogResult(
            runs: Array(sorted.prefix(maxRuns)),
            activeStreamingTokPerSec: latestStreamingTokPerSec,
            lastObservedModelName: currentModelName,
            logPath: serverLog.path
        )
    }

    /// Pure function helper for unit testing and log parsing
    public static func parse(logText: String, defaultModelName: String = "Local Model") -> [LLMRunMetric] {
        let parser = OllamaLogParser(logDirectory: URL(fileURLWithPath: "/nonexistent"))
        parser.currentModelName = defaultModelName
        parser.parseLines(logText.components(separatedBy: .newlines))
        return parser.cachedRuns.sorted { $0.timestamp > $1.timestamp }
    }

    private func parseLines(_ lines: [String]) {
        let ginFormatter = DateFormatter()
        ginFormatter.locale = Locale(identifier: "en_US_POSIX")
        ginFormatter.dateFormat = "yyyy/MM/dd - HH:mm:ss"

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        var lastTimestamp = Date()

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            // Track timestamps from structured Go logs (`time=2026-12-23T22:10:52.319-08:00`)
            if line.hasPrefix("time="), let space = line.firstIndex(of: " ") {
                let tsText = String(line[line.index(line.startIndex, offsetBy: 5)..<space])
                if let parsed = isoFormatter.date(from: tsText) {
                    lastTimestamp = parsed
                }
            }

            // Detect loaded model architecture, size, or tag hints
            if line.contains("general.architecture"), let eq = line.range(of: " = ") {
                let arch = line[eq.upperBound...].trimmingCharacters(in: .whitespaces)
                if !arch.isEmpty, arch.lowercased() != "n/a" {
                    currentModelName = arch
                }
            }
            if line.contains("print_info: model type"), let eq = line.range(of: " = ") {
                let modelSize = line[eq.upperBound...].trimmingCharacters(in: .whitespaces)
                if !modelSize.isEmpty, modelSize.lowercased() != "n/a", !currentModelName.contains(modelSize) {
                    currentModelName = "\(currentModelName) (\(modelSize))"
                }
            }
            if line.contains("general.name"), let eq = line.range(of: " = ") {
                let name = line[eq.upperBound...].trimmingCharacters(in: .whitespaces)
                let lower = name.lowercased()
                if !name.isEmpty, lower != "n/a", lower != "none", lower != "unknown" {
                    currentModelName = name
                }
            }

            // Capture KV prefix reuse (`srv   find_better:    - prompt with length   14551, lcp =    2077, f_keep = 0.143`)
            if line.contains("f_keep = "), let val = extractDouble(after: "f_keep = ", in: line) {
                if pendingTiming == nil {
                    pendingTiming = PendingSlotTiming(taskID: UUID().uuidString)
                }
                pendingTiming?.prefixCacheRatio = val
            }

            // Capture context size (`slot   operator(): id  0 | task 18464 | new prompt, n_ctx_slot = 32768`)
            if line.contains("new prompt, n_ctx_slot = ") {
                let taskID = extractTaskID(in: line) ?? UUID().uuidString
                var pending = pendingTiming ?? PendingSlotTiming(taskID: taskID)
                pending.taskID = taskID
                if let ctx = extractInt(after: "n_ctx_slot = ", in: line) {
                    pending.contextSize = ctx
                }
                pendingTiming = pending
            }

            // Live streaming decode token rate (`slot print_timing: id  0 | task 18464 | n_gen =    100, tg =  18.12 t/s`)
            if line.contains("slot print_timing:"), line.contains("tg = "), let tg = extractDouble(after: "tg = ", in: line) {
                latestStreamingTokPerSec = tg
                latestStreamingUpdatedAt = Date()
            }

            // Prompt eval (Prefill / TTFT proxy)
            if line.contains("prompt eval time = ") {
                let taskID = extractTaskID(in: line) ?? UUID().uuidString
                var pending = pendingTiming ?? PendingSlotTiming(taskID: taskID)
                pending.taskID = taskID
                pending.prefillMs = extractDouble(after: "prompt eval time = ", in: line) ?? 0
                pending.promptTokens = extractInt(after: " / ", in: line) ?? 0
                pending.prefillTokPerSec = extractDoubleBefore(marker: " tokens per second", in: line) ?? 0
                pendingTiming = pending
            }

            // Decode eval
            if line.contains("eval time = "), !line.contains("prompt eval time = ") {
                var pending = pendingTiming ?? PendingSlotTiming(taskID: extractTaskID(in: line) ?? UUID().uuidString)
                pending.decodeMs = extractDouble(after: "eval time = ", in: line) ?? 0
                pending.generatedTokens = extractInt(after: " / ", in: line) ?? 0
                pending.decodeTokPerSec = extractDoubleBefore(marker: " tokens per second", in: line) ?? 0
                pendingTiming = pending
            }

            // Total time closes out the slot measurement
            if line.contains("total time = "), var pending = pendingTiming {
                pending.totalMs = extractDouble(after: "total time = ", in: line) ?? (pending.prefillMs + pending.decodeMs)
                pendingTiming = pending
            }

            // `[GIN] 2026/12/26 - 19:11:19 | 200 |   48.92s |       127.0.0.1 | POST     "/v1/responses"`
            if line.hasPrefix("[GIN] ") {
                let parts = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count >= 5 else { continue }
                let datePart = String(parts[0].dropFirst("[GIN] ".count)).trimmingCharacters(in: .whitespaces)
                let reqTime = ginFormatter.date(from: datePart) ?? lastTimestamp
                lastTimestamp = reqTime
                let endpointPart = parts[4]

                // Only record real inference endpoints (skip noisy `/api/ps` or `/` health pings)
                let isInference = endpointPart.contains("/chat")
                    || endpointPart.contains("/generate")
                    || endpointPart.contains("/responses")
                    || endpointPart.contains("/completions")
                    || endpointPart.contains("/messages")

                guard isInference else { continue }
                let endpointClean = endpointPart
                    .replacingOccurrences(of: "POST", with: "")
                    .replacingOccurrences(of: "\"", with: "")
                    .trimmingCharacters(in: .whitespaces)

                if let pending = pendingTiming, (pending.promptTokens > 0 || pending.generatedTokens > 0) {
                    let metric = LLMRunMetric(
                        id: "\(pending.taskID)-\(reqTime.timeIntervalSince1970)",
                        timestamp: reqTime,
                        modelName: currentModelName,
                        endpoint: endpointClean.isEmpty ? "/api/chat" : endpointClean,
                        promptTokens: pending.promptTokens,
                        generatedTokens: pending.generatedTokens,
                        prefillMs: pending.prefillMs,
                        prefillTokensPerSec: pending.prefillTokPerSec,
                        decodeMs: pending.decodeMs,
                        decodeTokensPerSec: pending.decodeTokPerSec,
                        totalMs: pending.totalMs > 0 ? pending.totalMs : (pending.prefillMs + pending.decodeMs),
                        prefixCacheRatio: pending.prefixCacheRatio,
                        contextSize: pending.contextSize
                    )
                    cachedRuns.append(metric)
                    if cachedRuns.count > 200 {
                        cachedRuns.removeFirst(cachedRuns.count - 200)
                    }
                    pendingTiming = nil
                    latestStreamingTokPerSec = nil
                }
            }
        }
    }

    private func extractTaskID(in line: String) -> String? {
        guard let range = line.range(of: "task ") else { return nil }
        let suffix = line[range.upperBound...]
        let digits = suffix.prefix { $0.isNumber }
        return digits.isEmpty ? nil : String(digits)
    }

    private func extractDouble(after prefix: String, in line: String) -> Double? {
        guard let range = line.range(of: prefix) else { return nil }
        let rest = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
        let token = rest.prefix { $0.isNumber || $0 == "." || $0 == "-" }
        return Double(token)
    }

    private func extractInt(after prefix: String, in line: String) -> Int? {
        guard let range = line.range(of: prefix) else { return nil }
        let rest = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
        let token = rest.prefix { $0.isNumber }
        return Int(token)
    }

    private func extractDoubleBefore(marker: String, in line: String) -> Double? {
        guard let range = line.range(of: marker) else { return nil }
        let prefix = line[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
        guard let lastSegment = prefix.split(whereSeparator: { $0 == "," || $0 == "(" || $0 == " " }).last else {
            return nil
        }
        return Double(lastSegment)
    }
}
