import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// A local text-generation backend. All implementations run on the iPhone.
protocol LanguageEngine: Sendable {
    var name: String { get }
    var isGenerative: Bool { get }
    /// Approximate context budget in characters for one prompt (model context minus response headroom).
    var promptBudgetCharacters: Int { get }
    func generate(system: String, prompt: String, maxTokens: Int, temperature: Double) async throws -> String
}

enum LanguageEngineError: LocalizedError {
    case unavailable(String)
    case generationFailed(String)
    var errorDescription: String? {
        switch self {
        case .unavailable(let s): return "Local language model unavailable: \(s)"
        case .generationFailed(let s): return "Generation failed: \(s)"
        }
    }
}

/// Apple's on-device foundation model (Apple Intelligence). Free, offline, no download.
/// Requires iOS 26+, an Apple Intelligence–capable iPhone (iPhone 16 Pro qualifies) with Apple Intelligence enabled.
struct AppleOnDeviceEngine: LanguageEngine {
    let name = "Apple On-Device Foundation Model"
    let isGenerative = true
    let promptBudgetCharacters = 9_000 // ~4k-token context shared by instructions, prompt and response

    static func availability() -> (available: Bool, reason: String) {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return (true, "Ready on this iPhone")
            case .unavailable(let reason):
                return (false, "Unavailable: \(String(describing: reason))")
            @unknown default:
                return (false, "Unknown availability state")
            }
        }
        return (false, "Requires iOS 26 or later")
        #else
        return (false, "This build's SDK does not include FoundationModels")
        #endif
    }

    func generate(system: String, prompt: String, maxTokens: Int, temperature: Double) async throws -> String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            guard AppleOnDeviceEngine.availability().available else {
                throw LanguageEngineError.unavailable(AppleOnDeviceEngine.availability().reason)
            }
            let session = LanguageModelSession(instructions: system)
            let options = GenerationOptions(temperature: temperature, maximumResponseTokens: maxTokens)
            do {
                let response = try await session.respond(to: prompt, options: options)
                return response.content
            } catch {
                throw LanguageEngineError.generationFailed(error.localizedDescription)
            }
        }
        #endif
        throw LanguageEngineError.unavailable("Requires iOS 26 with Apple Intelligence")
    }
}

/// Deterministic, rule-based writer used when no generative model is available.
/// It is NOT an AI model: it assembles structure, templates and extracted source sentences. The UI labels it as such.
struct StructuredDraftEngine: LanguageEngine {
    let name = "Structured Draft Engine (rule-based, not AI)"
    let isGenerative = false
    let promptBudgetCharacters = 200_000

    func generate(system: String, prompt: String, maxTokens: Int, temperature: Double) async throws -> String {
        // The production pipeline calls dedicated template functions instead of free-form prompts when this engine is active.
        return ""
    }
}

/// Picks the best available local engine.
enum LanguageEngineRouter {
    /// 1. The built-in Qwen3 model (llama.cpp, ships inside the IPA, works on any iOS 18 iPhone).
    /// 2. Apple's on-device model (iOS 26 + Apple Intelligence).  3. The rule-based fallback (labelled "not AI").
    static func best() -> any LanguageEngine {
        if LlamaEngine.isAvailable { return LlamaEngine() }
        if AppleOnDeviceEngine.availability().available { return AppleOnDeviceEngine() }
        return StructuredDraftEngine()
    }

    /// Engines to try in order when one fails (e.g. low memory): the caller falls through to the next.
    static func chain() -> [any LanguageEngine] {
        var out: [any LanguageEngine] = []
        if LlamaEngine.isAvailable { out.append(LlamaEngine()) }
        if AppleOnDeviceEngine.availability().available { out.append(AppleOnDeviceEngine()) }
        return out
    }
}
