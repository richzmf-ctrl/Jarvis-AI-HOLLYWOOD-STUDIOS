import Foundation

/// A local, on-device (or owner's-LAN) language model. Implementations:
///  - App/AI/FoundationModelsLLM.swift — Apple's on-device model (iOS 26+, Apple Intelligence).
///  - App/AI/LlamaCppLLM.swift — GGUF weights through llama.cpp (optional build flag).
///  - CompanionLLM (below) — llama.cpp/Ollama-compatible server on the owner's own computer, LAN only.
/// No implementation may call a cloud provider.
public protocol LocalLanguageModel: Sendable {
    var identifier: String { get }
    func complete(system: String, prompt: String, maxTokens: Int) async throws -> String
}

public enum LLMError: Error, CustomStringConvertible {
    case unavailable(String), badResponse(String)
    public var description: String {
        switch self { case .unavailable(let s): return "Local language model unavailable: \(s)"; case .badResponse(let s): return "Bad model response: \(s)" }
    }
}

/// Talks to an OpenAI-compatible endpoint (llama.cpp `llama-server`, Ollama, LM Studio) on the
/// owner's own computer. Every request passes the NetworkGate, which only admits paired private hosts.
public struct CompanionLLM: LocalLanguageModel {
    public let host: String
    public let port: Int
    public let model: String
    public let gate: NetworkGate
    public var identifier: String { "companion:\(host):\(model)" }
    public init(host: String, port: Int = 8080, model: String = "local", gate: NetworkGate) {
        self.host = host; self.port = port; self.model = model; self.gate = gate
    }

    public func complete(system: String, prompt: String, maxTokens: Int) async throws -> String {
        try gate.require(host: host, purpose: .companionProcessing)
        guard let url = URL(string: "http://\(host):\(port)/v1/chat/completions") else { throw LLMError.unavailable("bad url") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 300
        let body: [String: Any] = ["model": model, "max_tokens": maxTokens, "temperature": 0.7,
                                   "messages": [["role": "system", "content": system], ["role": "user", "content": prompt]]]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]], let msg = choices.first?["message"] as? [String: Any],
              let content = msg["content"] as? String else { throw LLMError.badResponse(String(decoding: data.prefix(200), as: UTF8.self)) }
        return content
    }
}

#if canImport(FoundationNetworking)
import FoundationNetworking
extension URLSession {
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await withCheckedThrowingContinuation { cont in
            dataTask(with: request) { d, r, e in
                if let e { cont.resume(throwing: e) } else { cont.resume(returning: (d ?? Data(), r!)) }
            }.resume()
        }
    }
}
#endif
