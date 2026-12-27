import Foundation
import SQLite3

public final class LocalChatStore: @unchecked Sendable {
    private let dbURL: URL

    public init(databaseURL: URL? = nil) {
        if let databaseURL {
            self.dbURL = databaseURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
            self.dbURL = appSupport.appendingPathComponent("Ollama/db.sqlite")
        }
    }

    public func readRecentOllamaChats(limit: Int = 20) -> [LocalChatSummary] {
        guard FileManager.default.fileExists(atPath: dbURL.path) else { return [] }

        var db: OpaquePointer?
        // Open strictly read-only so Ollama.app's live WAL database is never touched or locked
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(dbURL.path, &db, flags, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return []
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 200)

        let sql = """
            SELECT
                c.id,
                c.title,
                COALESCE(MAX(m.model_name), 'Ollama'),
                COUNT(m.id) AS msg_count,
                COALESCE(MAX(m.updated_at), c.created_at) AS last_ts,
                COALESCE((
                    SELECT m2.content
                    FROM messages m2
                    WHERE m2.chat_id = c.id AND length(trim(m2.content)) > 0
                    ORDER BY m2.id DESC
                    LIMIT 1
                ), '') AS last_preview
            FROM chats c
            LEFT JOIN messages m ON m.chat_id = c.id
            GROUP BY c.id
            ORDER BY last_ts DESC
            LIMIT ?;
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(limit))

        var items: [LocalChatSummary] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = columnText(stmt, 0) ?? UUID().uuidString
            let rawTitle = columnText(stmt, 1)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let model = columnText(stmt, 2) ?? "Ollama"
            let count = Int(sqlite3_column_int(stmt, 3))
            let tsText = columnText(stmt, 4) ?? ""
            let previewRaw = columnText(stmt, 5)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            let title = rawTitle.isEmpty ? "Untitled Local Chat" : rawTitle
            let preview = previewRaw
                .replacingOccurrences(of: "\n", with: " ")
                .prefix(120)

            items.append(
                LocalChatSummary(
                    id: id,
                    title: title,
                    modelName: model,
                    messageCount: count,
                    lastUpdatedAt: parseSQLiteTimestamp(tsText),
                    lastPreview: String(preview),
                    source: "Ollama App"
                )
            )
        }
        return items
    }

    private func columnText(_ stmt: OpaquePointer?, _ idx: Int32) -> String? {
        guard let ptr = sqlite3_column_text(stmt, idx) else { return nil }
        return String(cString: ptr)
    }

    private func parseSQLiteTimestamp(_ text: String) -> Date {
        if let unix = Double(text), unix > 1_000_000 {
            return Date(timeIntervalSince1970: unix)
        }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: text) { return d }

        let basic = ISO8601DateFormatter()
        if let d = basic.date(from: text) { return d }

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df.date(from: text) ?? Date()
    }
}
