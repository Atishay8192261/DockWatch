import CRustDockWatch
import Foundation

public enum RustEngine {
    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }

    public static func scan(includeSystemProcesses: Bool = false) -> [TrackedResource] {
        guard let ptr = dw_rust_scan_json(includeSystemProcesses) else { return [] }
        defer { dw_rust_free_str(ptr) }
        let json = String(cString: ptr)
        guard let data = json.data(using: .utf8) else { return [] }
        return (try? makeDecoder().decode([TrackedResource].self, from: data)) ?? []
    }

    public static func localAISnapshot(from resources: [TrackedResource]) -> LocalAISnapshot {
        let encodedResources = (try? makeEncoder().encode(resources))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let ptr: UnsafeMutablePointer<CChar>? = encodedResources.withCString { cStr in
            dw_rust_local_ai_json(cStr)
        }
        guard let ptr else { return .empty }
        defer { dw_rust_free_str(ptr) }
        let json = String(cString: ptr)
        guard let data = json.data(using: .utf8) else { return .empty }
        return (try? makeDecoder().decode(LocalAISnapshot.self, from: data)) ?? .empty
    }

    public static func stopBatch(resources: [TrackedResource], force: Bool = false) -> [TerminationResult] {
        let ids = resources.map(\.id)
        guard !ids.isEmpty,
              let idData = try? JSONEncoder().encode(ids),
              let idsJSON = String(data: idData, encoding: .utf8)
        else { return [] }

        let ptr: UnsafeMutablePointer<CChar>? = idsJSON.withCString { cStr in
            dw_rust_stop_batch_json(cStr, force)
        }
        guard let ptr else { return [] }
        defer { dw_rust_free_str(ptr) }
        let json = String(cString: ptr)
        guard let data = json.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([TerminationResult].self, from: data)) ?? []
    }

    public static func unloadModel(name: String, port: UInt16) -> Bool {
        name.withCString { cStr in
            dw_rust_unload_model(cStr, port)
        }
    }
}
