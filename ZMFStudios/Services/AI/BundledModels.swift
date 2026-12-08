import Foundation

/// Discovers the AI models that the GitHub Actions build copied into the app bundle.
///
/// The build downloads them on the runner (never on the phone) and writes `BundledModels/bundle-info.json`
/// describing where each came from. The app performs no network access to obtain models.
enum BundledModels {
    struct Info: Codable {
        var id: String
        var displayName: String
        var source: String
        var license: String
    }

    static let stableDiffusionFolder = "StableDiffusion"
    static let pocketTTSFolder = "PocketTTS"
    static let llmFolder = "LLM"

    static let pocketFiles = ["lm_flow.int8.onnx", "lm_main.int8.onnx", "encoder.onnx", "decoder.int8.onnx",
                              "text_conditioner.onnx", "vocab.json", "token_scores.json"]

    static func info() -> [String: Info] {
        let url = ModelRegistry.bundleRoot.appendingPathComponent("bundle-info.json")
        guard let data = try? Data(contentsOf: url), let list = try? JSONDecoder().decode([Info].self, from: data) else { return [:] }
        return Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    static func exists(_ m: ModelManifest) -> Bool {
        guard let f = m.folderName, f.hasPrefix(ModelRegistry.bundlePrefix) else { return false }
        let name = String(f.dropFirst(ModelRegistry.bundlePrefix.count))
        return FileManager.default.fileExists(atPath: ModelRegistry.bundleRoot.appendingPathComponent(name).path)
    }

    static func pocketIsComplete(_ folder: URL) -> Bool {
        pocketFiles.allSatisfy { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
    }

    static func discover() -> [ModelManifest] {
        let root = ModelRegistry.bundleRoot
        let infos = info()
        var out: [ModelManifest] = []

        let sd = root.appendingPathComponent(stableDiffusionFolder, isDirectory: true)
        let check = DiffusionImageEngine.validate(folder: sd)
        if check.ok {
            let i = infos["builtin-sd"]
            let size = MediaStore.folderSize(sd)
            out.append(ModelManifest(
                id: "builtin-sd", displayName: i?.displayName ?? "Stable Diffusion (built-in, Core ML)", category: .textToImage,
                operations: check.supportsImageToImage ? ["text-to-image", "image-to-image"] : ["text-to-image"],
                folderName: ModelRegistry.bundlePrefix + stableDiffusionFolder, fileSizeBytes: size,
                estimatedMemoryMB: Int(Double(size) / 1_048_576 * 0.9), resolutions: ["512x512 (model native)"], maxFrames: nil,
                dependencies: ["apple/ml-stable-diffusion (Core ML)"],
                license: i?.license ?? "CreativeML OpenRAIL-M (see BundledModels/StableDiffusion/LICENSE)",
                source: i?.source ?? "Bundled by the GitHub Actions build", benchmarkSeconds: nil, benchmarkNote: nil,
                verifiedDevice: nil, builtIn: true))
        }

        let pocket = root.appendingPathComponent(pocketTTSFolder, isDirectory: true)
        if pocketIsComplete(pocket) {
            let i = infos["builtin-pocket-tts"]
            out.append(ModelManifest(
                id: "builtin-pocket-tts", displayName: i?.displayName ?? "Pocket TTS int8 (built-in, sherpa-onnx)",
                category: .voiceCloning, operations: ["reference-conditioned speech", "voice cloning (English)"],
                folderName: ModelRegistry.bundlePrefix + pocketTTSFolder, fileSizeBytes: MediaStore.folderSize(pocket),
                estimatedMemoryMB: 450, resolutions: ["24 kHz mono"], maxFrames: nil,
                dependencies: ["k2-fsa/sherpa-onnx 2.0.3", "onnxruntime"],
                license: i?.license ?? "Weights CC-BY-4.0 (Kyutai Pocket TTS); code Apache-2.0",
                source: i?.source ?? "github.com/k2-fsa/sherpa-onnx releases (tts-models)", benchmarkSeconds: nil,
                benchmarkNote: nil, verifiedDevice: nil, builtIn: true))
        }
        if let gguf = LlamaEngine.modelURL {
            let i = infos["builtin-llm"]
            let size = (try? FileManager.default.attributesOfItem(atPath: gguf.path)[.size] as? Int64) ?? 0
            out.append(ModelManifest(
                id: "builtin-llm", displayName: i?.displayName ?? "Qwen3 4B Instruct (built-in, llama.cpp)", category: .language,
                operations: ["screenplays", "development-plan reading", "book analysis", "shot, VFX & SFX design", "dialogue notes"],
                folderName: ModelRegistry.bundlePrefix + llmFolder, fileSizeBytes: size,
                estimatedMemoryMB: Int(Double(size) / 1_048_576) + 900, resolutions: ["6,144-token context"], maxFrames: nil,
                dependencies: ["ggml-org/llama.cpp (Metal)"], license: i?.license ?? "Apache-2.0 (Qwen3)",
                source: i?.source ?? "Bundled by the GitHub Actions build", benchmarkSeconds: nil, benchmarkNote: nil,
                verifiedDevice: nil, builtIn: true))
        }
        return out
    }
}
