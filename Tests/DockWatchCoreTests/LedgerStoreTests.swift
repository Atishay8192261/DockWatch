import DockWatchCore
import Foundation
import Testing

@Suite("LedgerStore Tests")
struct LedgerStoreTests {
    @Test("Preserves initial spawner even after parent exits and updates last client app")
    func remembersSpawnerAcrossOrphaning() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DockWatchTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = LedgerStore(databaseURL: tempDir.appendingPathComponent("ledger.db"))
        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = t1.addingTimeInterval(3600)

        let first = store.recordObservation(
            identityKey: "pid:9001:1700000000",
            observedSpawner: "Claude Code",
            observedClientApp: nil,
            isActiveNow: true,
            now: t1
        )
        #expect(first.spawnedBy == "Claude Code")

        // Simulate Claude exiting later (spawner now nil), while Cursor connects
        let second = store.recordObservation(
            identityKey: "pid:9001:1700000000",
            observedSpawner: nil,
            observedClientApp: "Cursor",
            isActiveNow: true,
            now: t2
        )
        #expect(second.spawnedBy == "Claude Code")
        #expect(second.lastClientApp == "Cursor")
        #expect(abs(second.firstSeenAt.timeIntervalSince(t1)) < 1.0)
        #expect(abs(second.lastActiveAt.timeIntervalSince(t2)) < 1.0)
    }
}
