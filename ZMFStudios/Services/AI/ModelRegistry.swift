import Foundation

enum EngineCategory: String, CaseIterable, Identifiable, Codable {
    case language = "Language Model (screenwriting, analysis)"
    case textToImage = "A. Text-to-Image"
    case referenceImage = "B. Reference-Conditioned Image"
    case imageToVideo = "C. Image-to-Video"
    case textToVideo = "D. Text-to-Video"
    case poseConditioned = "E. Pose-Conditioned Generation"
    case facialPerformance = "F. Facial Performance"
    case lipSync = "G. Lip Synchronization"
    case videoToVideo = "H. Video-to-Video"
    case compositing = "I. Compositing"
    case enhancement = "J. Frame Enhancement"
    case virtualProduction = "K. Virtual Production Filming"
    case cgi = "L. CGI Sets (3D)"
    case vfx = "M. Visual Effects"
    case soundEffects = "N. Sound Effects"
    case speechSynthesis = "Speech Synthesis"
    case voiceCloning = "Reference-Conditioned Voice"
    case speechRecognition = "Speech Recognition"
    case visionAnalysis = "Vision Analysis (faces, poses, OCR)"
    case musicGeneration = "Music Generation"
    var id: String { rawValue }
}

enum CapabilityStatus: String, Codable {
    case verified = "Verified on device"
    case available = "Available"
    case needsModel = "Needs model import"
    case unavailable = "Not available"
    case notSupported = "Not supported in V0.2.0"

    var isUsable: Bool { self == .verified || self == .available }
}

/// One installed or built-in model / engine. Persisted as JSON in Documents/ZMF/Models/manifests.json.
struct ModelManifest: Codable, Identifiable, Hashable {
    var id: String
    var displayName: String
    var category: EngineCategory
    var operations: [String]
    var folderName: String?
    var fileSizeBytes: Int64
    var estimatedMemoryMB: Int
    var resolutions: [String]
    var maxFrames: Int?
    var dependencies: [String]
    var license: String
    var source: String
    var benchmarkSeconds: Double?
    var benchmarkNote: String?
    var verifiedDevice: String?
    var builtIn: Bool
}

struct CapabilityEntry: Identifiable {
    let category: EngineCategory
    let status: CapabilityStatus
    let engine: String
    let explanation: String
    let alternative: String
    var id: String { category.id }
}

@Observable
final class ModelRegistry {
    private(set) var manifests: [ModelManifest] = []
    private var fileURL: URL { MediaStore.models.appendingPathComponent("manifests.json") }

    init() { load() }

    /// Models shipped inside the IPA (copied into ZMFStudios.app/BundledModels by the GitHub Actions build).
    static var bundleRoot: URL { Bundle.main.bundleURL.appendingPathComponent("BundledModels", isDirectory: true) }
    static let bundlePrefix = "bundle:"

    func load() {
        var list: [ModelManifest] = []
        if let data = try? Data(contentsOf: fileURL), let saved = try? JSONDecoder().decode([ModelManifest].self, from: data) {
            list = saved
        }
        // Drop manifests whose folders were deleted.
        list.removeAll { m in
            guard let f = m.folderName, !f.hasPrefix(Self.bundlePrefix) else { return false }
            return !FileManager.default.fileExists(atPath: MediaStore.models.appendingPathComponent(f).path)
        }
        // Refresh built-in entries from what is actually inside the app bundle, keeping benchmark results.
        for var b in BundledModels.discover() {
            if let old = list.first(where: { $0.id == b.id }) {
                b.benchmarkSeconds = old.benchmarkSeconds; b.benchmarkNote = old.benchmarkNote; b.verifiedDevice = old.verifiedDevice
            }
            list.removeAll { $0.id == b.id }
            list.insert(b, at: 0)
        }
        list.removeAll { $0.builtIn && !BundledModels.exists($0) }
        manifests = list
    }

    func save() {
        if let data = try? JSONEncoder().encode(manifests) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    func upsert(_ m: ModelManifest) {
        manifests.removeAll { $0.id == m.id }
        manifests.append(m)
        save()
    }

    func remove(_ m: ModelManifest) {
        guard !m.builtIn else { return } // Built-in models live inside the signed app bundle.
        if let f = m.folderName { try? FileManager.default.removeItem(at: MediaStore.models.appendingPathComponent(f)) }
        manifests.removeAll { $0.id == m.id }
        save()
    }

    var diffusionModel: ModelManifest? { manifests.first { $0.category == .textToImage } }
    var voiceCloneModel: ModelManifest? { manifests.first { $0.category == .voiceCloning } }
    var languageModel: ModelManifest? { manifests.first { $0.category == .language } }
    func folder(for m: ModelManifest) -> URL? {
        guard let f = m.folderName else { return nil }
        if f.hasPrefix(Self.bundlePrefix) {
            return Self.bundleRoot.appendingPathComponent(String(f.dropFirst(Self.bundlePrefix.count)), isDirectory: true)
        }
        return MediaStore.models.appendingPathComponent(f)
    }

    /// Imports a compiled Core ML Stable Diffusion folder chosen in Files. No code is executed — only Core ML weights are loaded.
    func importDiffusionFolder(_ source: URL) throws -> ModelManifest {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let check = DiffusionImageEngine.validate(folder: source)
        guard check.ok else {
            throw LanguageEngineError.unavailable("Folder is missing: " + check.missing.joined(separator: ", "))
        }
        let name = "sd-" + UUID().uuidString.prefix(8)
        let dest = MediaStore.models.appendingPathComponent(String(name), isDirectory: true)
        try FileManager.default.copyItem(at: source, to: dest)
        let size = MediaStore.folderSize(dest)
        let m = ModelManifest(id: String(name), displayName: source.lastPathComponent, category: .textToImage,
                              operations: check.supportsImageToImage ? ["text-to-image", "image-to-image"] : ["text-to-image"],
                              folderName: String(name), fileSizeBytes: size, estimatedMemoryMB: Int(Double(size) / 1_048_576 * 0.9),
                              resolutions: ["512x512 (model native)"], maxFrames: nil, dependencies: ["apple/ml-stable-diffusion (Core ML)"],
                              license: "See the model card you downloaded (e.g. CreativeML OpenRAIL-M)", source: "Manual import",
                              benchmarkSeconds: nil, benchmarkNote: nil, verifiedDevice: nil, builtIn: false)
        upsert(m)
        return m
    }

    private var voiceCloneStatus: CapabilityStatus {
        guard let v = voiceCloneModel else { return .needsModel }
        return v.benchmarkSeconds != nil ? .verified : .available
    }

    /// The truthful capability report shown throughout the app.
    func capabilityReport() -> [CapabilityEntry] {
        let llm = AppleOnDeviceEngine.availability()
        let sd = diffusionModel
        let sdStatus: CapabilityStatus = sd == nil ? .needsModel : (sd?.benchmarkSeconds != nil ? .verified : .available)
        let img2img = sd?.operations.contains("image-to-image") ?? false
        return [
            .init(category: .language, status: LlamaEngine.isAvailable || llm.available ? .available : .unavailable,
                  engine: LlamaEngine.isAvailable ? LlamaRuntime.shared.displayName : "Apple On-Device Foundation Model",
                  explanation: LlamaEngine.isAvailable
                    ? "Built into this IPA: reads your development plan and books, writes outlines and full screenplays, designs shots, VFX and SFX — on the iPhone's GPU, offline, free. 6k-token context, so long books are processed chapter by chapter."
                    : (llm.available ? "Writes outlines, screenplays and analysis on-device. ~4k-token context, so books are processed hierarchically." : llm.reason),
                  alternative: "Structured Draft Engine (rule-based, clearly labelled — not AI) builds scene skeletons from your source text."),
            .init(category: .textToImage, status: sdStatus, engine: sd?.displayName ?? "Core ML Stable Diffusion",
                  explanation: sd == nil ? "This build has no bundled image model. Import a compiled Core ML Stable Diffusion model (e.g. a 6-bit palettized SD 1.5/2.1 'split-einsum' build) from Files." : "Generates 512px live-action stills, headshots, posters and storyboards on the Neural Engine.",
                  alternative: "Import photographs or capture with the camera."),
            .init(category: .referenceImage, status: img2img ? .available : (sd == nil ? .needsModel : .unavailable), engine: "Core ML SD image-to-image",
                  explanation: img2img ? "Uses an approved reference photo as the starting image (strength-controlled). This is reference conditioning, not exact identity replication." : "Needs a model folder that includes VAEEncoder.mlmodelc.",
                  alternative: "Use approved reference photos directly as stills."),
            .init(category: .imageToVideo, status: .unavailable, engine: "—",
                  explanation: "No image-to-video model has been verified to run within iPhone 16 Pro memory (8 GB) and thermal limits. ZMF will not fake it.",
                  alternative: "Virtual Production (K) films shots with your cast on generated/CGI sets as labelled 2.5D renders; Motion Preview for animatics; real footage via camera or import."),
            .init(category: .textToVideo, status: .unavailable, engine: "—",
                  explanation: "Photorealistic text-to-video at the quality of your reference trailer currently needs data-centre GPUs. Not possible on-device today.",
                  alternative: "Film or import live-action footage; J.A.R.V.I.S. plans, edits, grades, mixes and assembles it."),
            .init(category: .poseConditioned, status: .notSupported, engine: "Vision body-pose (analysis only)",
                  explanation: "Pose extraction from reference video works (Vision). Pose-conditioned generation needs a ControlNet Core ML model; not wired in V0.2.0.",
                  alternative: "Motion references are stored for the stunt-double profile."),
            .init(category: .facialPerformance, status: .unavailable, engine: "—", explanation: "No verified on-device facial reenactment model.", alternative: "Film the performance."),
            .init(category: .lipSync, status: .unavailable, engine: "—", explanation: "No verified on-device photoreal lip-sync model.", alternative: "Virtual Production animates the performer's mouth from the dialogue's loudness (2.5D puppet, labelled). Or record dialogue on set."),
            .init(category: .videoToVideo, status: .available, engine: "Core Image grading pipeline",
                  explanation: "Real footage transformation: colour grade, LUT-style looks, exposure, reframing, letterboxing. Not generative restyling.",
                  alternative: "—"),
            .init(category: .compositing, status: .available, engine: "AVFoundation + Core Image", explanation: "Titles, credits, subtitles, letterbox, multi-track audio.", alternative: "—"),
            .init(category: .enhancement, status: .available, engine: "Core Image (Lanczos + sharpen)",
                  explanation: "Upscaling is labelled as upscaled; it never claims native resolution.", alternative: "—"),
            .init(category: .virtualProduction, status: .available, engine: "ZMF Virtual Stage (Vision + Core Image + AVFoundation)",
                  explanation: "Films a planned shot with the characters in it: each performer's approved reference is matted with on-device person segmentation, staged by shot type, given breathing/sway and dialogue-driven mouth movement, lit to match the set, moved with a 2.5D camera and mixed with dialogue, ambience and SFX. Real H.264 video, always labelled 'Virtual Production Render' — never counted as live-action footage. It is not photoreal generated video: bodies do not walk, swim or act.",
                  alternative: "Film or import live-action footage for full performances."),
            .init(category: .cgi, status: CGISetBuilder.isAvailable ? .available : .unavailable, engine: "SceneKit on Metal",
                  explanation: "Procedural 3D sets (pool, Christmas living room, night street, stadium, space station, fantasy portal, forest, underwater) with PBR materials, lights, shadows, bloom, fog and particle systems — rendered frame by frame on the GPU. Stylised CGI, not photoreal.",
                  alternative: "Generated location plates from the image model."),
            .init(category: .vfx, status: .available, engine: "Core Image + Core Graphics + Vision",
                  explanation: "Rain, snow, sparks, embers, magic particles, bubbles, underwater caustics, fog, dust, lightning, explosion flash, lens flare, light leak, film burn, camera shake, hologram glitch, night vision; green-screen keying, person-segmentation background replacement and slow motion on real footage.",
                  alternative: "—"),
            .init(category: .soundEffects, status: .available, engine: "Procedural synthesis (Accelerate)",
                  explanation: "Whoosh, impact, punch, splash, explosion, thunder, magic shimmer, riser, heartbeat, laser, sword clash, glass break, engine, portal hum, crowd cheer, whistle, race beep, body fall — synthesised from oscillators and noise, free forever.",
                  alternative: "Import licensed SFX."),
            .init(category: .speechSynthesis, status: .available, engine: "iOS on-device voices (AVSpeechSynthesizer)",
                  explanation: "Offline table reads and temp dialogue. Install Enhanced/Premium voices in iOS Settings › Accessibility › Spoken Content.",
                  alternative: "Record the actor."),
            .init(category: .voiceCloning, status: voiceCloneStatus, engine: voiceCloneModel?.displayName ?? "Pocket TTS (sherpa-onnx)",
                  explanation: voiceCloneModel == nil
                    ? "The voice-cloning model is not inside this build. GitHub Actions bundles it; a build without it cannot clone voices."
                    : "Zero-shot, reference-conditioned English speech from an actor's authorised voice sample (5–15 s). Runs on the CPU, fully offline, free. Every output is labelled synthetic and is never used as a human reference. Consent for voice synthesis is required.",
                  alternative: "Apple Personal Voice (your own voice, created in iOS Settings) or system voices."),
            .init(category: .speechRecognition, status: .available, engine: "Apple Speech (on-device only)",
                  explanation: "Transcribes voice samples with requiresOnDeviceRecognition = true. Fails rather than falls back to the server.",
                  alternative: "Type the transcript."),
            .init(category: .visionAnalysis, status: .available, engine: "Apple Vision", explanation: "Face detection, identity feature-prints, OCR for scanned PDFs, body pose.", alternative: "—"),
            .init(category: .musicGeneration, status: .notSupported, engine: "—", explanation: "No verified local music model. ZMF never pretends.", alternative: "Import licensed music; procedural ambience is generated on-device."),
        ]
    }
}
