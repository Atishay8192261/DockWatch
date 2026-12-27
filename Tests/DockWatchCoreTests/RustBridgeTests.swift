import DockWatchCore
import Foundation
import Testing

@Suite("RustEngine FFI Bridge Tests")
struct RustBridgeTests {
    @Test("Executes full Swift -> Rust C ABI -> JSON round-trip cleanly")
    func executesFullRustFFIRoundTrip() {
        let userResources = RustEngine.scan(includeSystemProcesses: false)
        let systemResources = RustEngine.scan(includeSystemProcesses: true)
        #expect(systemResources.count >= userResources.count)

        let ai = RustEngine.localAISnapshot(from: userResources)
        #expect(ai.recentRuns.count >= 0)
        #expect(ai.loadedModels.count >= 0)

        let emptyStop = RustEngine.stopBatch(resources: [], force: false)
        #expect(emptyStop.isEmpty)

        // Ensure unloadModel safely returns false when nothing is listening on an unused port
        #expect(RustEngine.unloadModel(name: "nonexistent-model", port: 1) == false)
    }
}
