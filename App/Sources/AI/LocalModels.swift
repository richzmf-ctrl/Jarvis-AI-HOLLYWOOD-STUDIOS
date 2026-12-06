import Foundation
import JarvisCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// On-device language model selection. Only local runtimes are considered; there is no cloud fallback.
enum LocalModels {
    static func foundationModelAvailable() -> Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability { return true }
        }
        #endif
        return false
    }

    static func languageModelStatus() -> String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return "Apple on-device foundation model: available"
            case .unavailable(let reason): return "Apple on-device model unavailable: \(reason). JARVIS uses its rules engine."
            }
        }
        #endif
        return "No on-device language model on this OS version. JARVIS uses its rules engine."
    }

    static func bestLanguageModel() -> LocalLanguageModel? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), foundationModelAvailable() { return FoundationModelsLLM() }
        #endif
        return nil
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
struct FoundationModelsLLM: LocalLanguageModel {
    let identifier = "apple.foundation-models.system"
    func complete(system: String, prompt: String, maxTokens: Int) async throws -> String {
        let session = LanguageModelSession(instructions: system)
        let response = try await session.respond(to: prompt, options: GenerationOptions(maximumResponseTokens: maxTokens))
        return response.content
    }
}
#endif
