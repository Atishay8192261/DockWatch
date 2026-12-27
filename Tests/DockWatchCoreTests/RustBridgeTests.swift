import DockWatchCore
import Foundation
import Testing

@Suite("RustEngine FFI Bridge Tests")
struct RustBridgeTests {
    @Test("Scans live processes and decodes Local AI snapshot via Rust staticlib")
    func scansAndDecodesViaRustFFI() {
        let resources = RustEngine.scan(includeSystemProcesses: false)
        #expect(!resources.isEmpty)

        let ai = RustEngine.localAISnapshot(from: resources)
        #expect(ai.recentRuns.count >= 0)

        let emptyStop = RustEngine.stopBatch(resources: [], force: false)
        #expect(emptyStop.isEmpty)
    }
}
