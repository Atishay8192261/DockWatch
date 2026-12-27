import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public final class LedgerStore: @unchecked Sendable {
    private var db: OpaquePointer?
    private let lock = NSLock()

    public init(databaseURL: URL? = nil) {
        let url: URL
        if let databaseURL {
            url = databaseURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            let folder = appSupport.appendingPathComponent("DockWatch", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            url = folder.appendingPathComponent("ledger.db")
        }

        if sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK {
            sqlite3_busy_timeout(db, 500)
            exec("PRAGMA journal_mode=WAL;")
            exec("""
                CREATE TABLE IF NOT EXISTS process_ledger (
                    identity_key TEXT PRIMARY KEY,
                    spawned_by TEXT,
                    last_client_app TEXT,
                    first_seen_at REAL NOT NULL,
                    last_active_at REAL NOT NULL
                );
            """)
        }
    }

    deinit {
        lock.lock()
        if let db {
            sqlite3_close(db)
        }
        lock.unlock()
    }

    public func recordObservation(
        identityKey: String,
        observedSpawner: String?,
        observedClientApp: String?,
        isActiveNow: Bool,
        now: Date = Date()
    ) -> OwnershipRecord {
        lock.lock()
        defer { lock.unlock() }

        let existing = fetchLocked(identityKey: identityKey)
        let spawner = existing?.spawnedBy ?? observedSpawner
        let client = observedClientApp ?? existing?.lastClientApp
        let firstSeen = existing?.firstSeenAt ?? now
        let lastActive = (isActiveNow || observedClientApp != nil) ? now : (existing?.lastActiveAt ?? firstSeen)

        let record = OwnershipRecord(
            identityKey: identityKey,
            spawnedBy: spawner,
            lastClientApp: client,
            firstSeenAt: firstSeen,
            lastActiveAt: lastActive
        )

        upsertLocked(record)
        return record
    }

    public func fetch(identityKey: String) -> OwnershipRecord? {
        lock.lock()
        defer { lock.unlock() }
        return fetchLocked(identityKey: identityKey)
    }

    public func prune(olderThan days: Double = 30, now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { return }
        let cutoff = now.timeIntervalSince1970 - (days * 86_400.0)
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "DELETE FROM process_ledger WHERE last_active_at < ?;", -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_double(stmt, 1, cutoff)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }

    private func fetchLocked(identityKey: String) -> OwnershipRecord? {
        guard let db else { return nil }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(
            db,
            "SELECT identity_key, spawned_by, last_client_app, first_seen_at, last_active_at FROM process_ledger WHERE identity_key = ?;",
            -1,
            &stmt,
            nil
        ) == SQLITE_OK else { return nil }

        sqlite3_bind_text(stmt, 1, identityKey, -1, sqliteTransient)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }

        let key = columnString(stmt, 0) ?? identityKey
        let spawner = columnString(stmt, 1)
        let client = columnString(stmt, 2)
        let firstSeen = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3))
        let lastActive = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4))
        return OwnershipRecord(
            identityKey: key,
            spawnedBy: spawner,
            lastClientApp: client,
            firstSeenAt: firstSeen,
            lastActiveAt: lastActive
        )
    }

    private func upsertLocked(_ record: OwnershipRecord) {
        guard let db else { return }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = """
            INSERT INTO process_ledger (identity_key, spawned_by, last_client_app, first_seen_at, last_active_at)
            VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(identity_key) DO UPDATE SET
                spawned_by = COALESCE(process_ledger.spawned_by, excluded.spawned_by),
                last_client_app = COALESCE(excluded.last_client_app, process_ledger.last_client_app),
                last_active_at = MAX(process_ledger.last_active_at, excluded.last_active_at);
        """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        sqlite3_bind_text(stmt, 1, record.identityKey, -1, sqliteTransient)
        bindOptionalText(stmt, index: 2, value: record.spawnedBy)
        bindOptionalText(stmt, index: 3, value: record.lastClientApp)
        sqlite3_bind_double(stmt, 4, record.firstSeenAt.timeIntervalSince1970)
        sqlite3_bind_double(stmt, 5, record.lastActiveAt.timeIntervalSince1970)
        sqlite3_step(stmt)
    }

    private func bindOptionalText(_ stmt: OpaquePointer?, index: Int32, value: String?) {
        if let value, !value.isEmpty {
            sqlite3_bind_text(stmt, index, value, -1, sqliteTransient)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func columnString(_ stmt: OpaquePointer?, _ idx: Int32) -> String? {
        guard let cStr = sqlite3_column_text(stmt, idx) else { return nil }
        return String(cString: cStr)
    }

    private func exec(_ sql: String) {
        guard let db else { return }
        sqlite3_exec(db, sql, nil, nil, nil)
    }
}
