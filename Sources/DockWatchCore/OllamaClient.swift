import Foundation

public actor OllamaClient {
    private let session: URLSession

    public init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 1.2
        config.timeoutIntervalForResource = 1.8
        self.session = URLSession(configuration: config)
    }

    /// Probes ONLY ports that are already listening (discovered via ProcessScanner). Never starts stopped daemons.
    public func fetchLoadedModels(from resources: [TrackedResource]) async -> [LoadedLLMModel] {
        let modelResources = resources.filter { $0.category == .model && !$0.ports.isEmpty }
        guard !modelResources.isEmpty else { return [] }

        var results: [LoadedLLMModel] = []
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoBasic = ISO8601DateFormatter()

        for res in modelResources {
            let lower = res.friendlyName.lowercased()
            for port in res.ports {
                if lower.contains("ollama") {
                    guard let url = URL(string: "http://127.0.0.1:\(port)/api/ps") else { continue }
                    guard let (data, response) = try? await session.data(from: url),
                          (response as? HTTPURLResponse)?.statusCode == 200,
                          let decoded = try? JSONDecoder().decode(OllamaPSResponse.self, from: data)
                    else { continue }

                    for m in decoded.models {
                        let expDate = m.expiresAt.flatMap { iso.date(from: $0) ?? isoBasic.date(from: $0) }
                        results.append(
                            LoadedLLMModel(
                                id: "ollama:\(port):\(m.name)",
                                name: m.name,
                                runtime: "Ollama",
                                port: port,
                                sizeBytes: m.size ?? 0,
                                vramBytes: m.sizeVram ?? m.size ?? 0,
                                parameterSize: m.details?.parameterSize,
                                quantization: m.details?.quantizationLevel,
                                contextLength: m.contextLength,
                                expiresAt: expDate,
                                startedAt: res.startDate,
                                pid: res.pid
                            )
                        )
                    }
                } else if lower.contains("omlx") || lower.contains("lm studio") || lower.contains("llama") {
                    guard let url = URL(string: "http://127.0.0.1:\(port)/v1/models") else { continue }
                    guard let (data, response) = try? await session.data(from: url),
                          (response as? HTTPURLResponse)?.statusCode == 200,
                          let decoded = try? JSONDecoder().decode(OpenAIModelsResponse.self, from: data)
                    else { continue }

                    for m in decoded.data {
                        results.append(
                            LoadedLLMModel(
                                id: "openai:\(port):\(m.id)",
                                name: m.id,
                                runtime: res.friendlyName,
                                port: port,
                                sizeBytes: res.rssBytes,
                                vramBytes: res.rssBytes,
                                parameterSize: nil,
                                quantization: nil,
                                contextLength: nil,
                                expiresAt: nil,
                                startedAt: res.startDate,
                                pid: res.pid
                            )
                        )
                    }
                }
            }
        }

        return results
    }

    public func unloadOllamaModel(name: String, port: UInt16) async -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)/api/generate") else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload: [String: Any] = ["model": name, "keep_alive": 0]
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        guard let (_, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse
        else { return false }
        return (200..<300).contains(http.statusCode)
    }
}

private struct OllamaPSResponse: Decodable {
    let models: [OllamaPSModel]
}

private struct OllamaPSModel: Decodable {
    let name: String
    let size: UInt64?
    let sizeVram: UInt64?
    let expiresAt: String?
    let contextLength: Int?
    let details: OllamaPSDetails?

    enum CodingKeys: String, CodingKey {
        case name, size, details
        case sizeVram = "size_vram"
        case expiresAt = "expires_at"
        case contextLength = "context_length"
    }
}

private struct OllamaPSDetails: Decodable {
    let parameterSize: String?
    let quantizationLevel: String?

    enum CodingKeys: String, CodingKey {
        case parameterSize = "parameter_size"
        case quantizationLevel = "quantization_level"
    }
}

private struct OpenAIModelsResponse: Decodable {
    let data: [OpenAIModelEntry]
}

private struct OpenAIModelEntry: Decodable {
    let id: String
}
