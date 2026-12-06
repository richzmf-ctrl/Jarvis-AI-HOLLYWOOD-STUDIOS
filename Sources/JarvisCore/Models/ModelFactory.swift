import Foundation

public enum AITask: String, Codable, CaseIterable, Sendable {
    case languageModel, imageUnderstanding, speechRecognition, voiceSynthesis, imageGeneration, videoAnalysis,
         videoGeneration, facialAnimation, poseEstimation, motionTracking, objectTracking, depthEstimation,
         subjectSegmentation, backgroundRemoval, environmentReconstruction, lipSync, audioSeparation, musicGeneration
}

public enum InferenceRuntime: String, Codable, Sendable {
    case appleFoundationModels   // on-device Apple Intelligence LLM (iOS 26+), no weights to download
    case appleVision             // Vision framework built-ins (segmentation, pose, tracking, saliency)
    case appleSpeech             // SFSpeechRecognizer with requiresOnDeviceRecognition
    case avSpeechSynthesis       // AVSpeechSynthesizer (system voices / Personal Voice when the owner authorises)
    case coreML                  // .mlpackage / .mlmodelc imported by the owner
    case llamaCpp                // GGUF via llama.cpp (requires the optional llama.cpp package in the build)
    case companion               // owner's own Mac/PC on the LAN
}

public struct HardwareProfile: Codable, Equatable, Sendable {
    public var deviceModel: String
    public var physicalMemoryBytes: UInt64
    public var processorCount: Int
    public var hasNeuralEngine: Bool
    public var supportsAppleIntelligence: Bool
    public var freeDiskBytes: UInt64
    public var thermalState: ThermalState
    public var lowPowerMode: Bool
    public enum ThermalState: String, Codable, Sendable { case nominal, fair, serious, critical }

    public init(deviceModel: String, physicalMemoryBytes: UInt64, processorCount: Int, hasNeuralEngine: Bool,
                supportsAppleIntelligence: Bool, freeDiskBytes: UInt64, thermalState: ThermalState, lowPowerMode: Bool) {
        self.deviceModel = deviceModel; self.physicalMemoryBytes = physicalMemoryBytes; self.processorCount = processorCount
        self.hasNeuralEngine = hasNeuralEngine; self.supportsAppleIntelligence = supportsAppleIntelligence
        self.freeDiskBytes = freeDiskBytes; self.thermalState = thermalState; self.lowPowerMode = lowPowerMode
    }

    /// Generic detection usable on any platform; the iOS app overrides fields from UIDevice/ProcessInfo.
    public static func detectGeneric() -> HardwareProfile {
        let pi = ProcessInfo.processInfo
        var free: UInt64 = 0
        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory()),
           let n = attrs[.systemFreeSize] as? NSNumber { free = n.uint64Value }
        return HardwareProfile(deviceModel: "generic", physicalMemoryBytes: pi.physicalMemory, processorCount: pi.activeProcessorCount,
                               hasNeuralEngine: false, supportsAppleIntelligence: false, freeDiskBytes: free,
                               thermalState: .nominal, lowPowerMode: false)
    }

    /// iPhone 16 Pro reference: A18 Pro, 8 GB RAM, 16-core Neural Engine, Apple Intelligence capable.
    public static let iPhone16Pro = HardwareProfile(deviceModel: "iPhone17,1", physicalMemoryBytes: 8 << 30, processorCount: 6,
                                                    hasNeuralEngine: true, supportsAppleIntelligence: true,
                                                    freeDiskBytes: 64 << 30, thermalState: .nominal, lowPowerMode: false)

    /// Working-memory budget for a single model, by production mode, after thermal/power throttling.
    public func memoryBudget(for mode: ProductionMode) -> UInt64 {
        let fraction: Double
        switch mode { case .eco: fraction = 0.20; case .studio: fraction = 0.35; case .cinematic: fraction = 0.50 }
        var budget = Double(physicalMemoryBytes) * fraction
        switch thermalState { case .serious: budget *= 0.5; case .critical: budget *= 0.25; default: break }
        if lowPowerMode { budget *= 0.6 }
        return UInt64(budget)
    }

    /// The mode JARVIS should actually run in, given the requested mode and device conditions.
    public func effectiveMode(requested: ProductionMode) -> ProductionMode {
        if thermalState == .critical || (lowPowerMode && requested == .cinematic) { return .eco }
        if thermalState == .serious && requested == .cinematic { return .studio }
        return requested
    }
}

public struct ModelManifest: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var displayName: String
    public var tasks: [AITask]
    public var runtime: InferenceRuntime
    public var version: String
    public var license: String
    public var licenseURL: String?
    public var sourceURL: String?          // where the owner may obtain it; never fetched without authorisation
    public var sha256: String?             // required for imported weights
    public var sizeBytes: UInt64
    public var peakMemoryBytes: UInt64
    public var quantization: String?
    public var minimumOS: String?
    public var requiresAppleIntelligence: Bool
    public var qualityTier: Int            // 1 = basic … 3 = best
    public var builtIn: Bool               // part of the OS; nothing to install
    public var notes: String

    public init(id: String, displayName: String, tasks: [AITask], runtime: InferenceRuntime, version: String,
                license: String, licenseURL: String? = nil, sourceURL: String? = nil, sha256: String? = nil,
                sizeBytes: UInt64 = 0, peakMemoryBytes: UInt64, quantization: String? = nil, minimumOS: String? = nil,
                requiresAppleIntelligence: Bool = false, qualityTier: Int, builtIn: Bool, notes: String = "") {
        self.id = id; self.displayName = displayName; self.tasks = tasks; self.runtime = runtime; self.version = version
        self.license = license; self.licenseURL = licenseURL; self.sourceURL = sourceURL; self.sha256 = sha256
        self.sizeBytes = sizeBytes; self.peakMemoryBytes = peakMemoryBytes; self.quantization = quantization
        self.minimumOS = minimumOS; self.requiresAppleIntelligence = requiresAppleIntelligence
        self.qualityTier = qualityTier; self.builtIn = builtIn; self.notes = notes
    }
}

public enum ModelInstallError: Error, Equatable, CustomStringConvertible {
    case hashMismatch(expected: String, actual: String), missingHash, insufficientDisk, unknownModel(String)
    public var description: String {
        switch self {
        case .hashMismatch(let e, let a): return "Model file hash mismatch (expected \(e.prefix(12))…, got \(a.prefix(12))…)"
        case .missingHash: return "Imported weights must declare a SHA-256 in their manifest"
        case .insufficientDisk: return "Not enough free storage for this model"
        case .unknownModel(let id): return "Unknown model \(id)"
        }
    }
}

/// Model management: catalogue, hardware-aware selection and verified offline installation.
public final class ModelRegistry: @unchecked Sendable {
    public private(set) var catalogue: [ModelManifest]
    private var installed: [String: URL] = [:]
    public let modelsDirectory: URL

    public init(modelsDirectory: URL, catalogue: [ModelManifest] = ModelRegistry.defaultCatalogue) {
        self.modelsDirectory = modelsDirectory
        self.catalogue = catalogue
        try? FileManager.default.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)
        // Rediscover previously installed weights.
        for m in catalogue where !m.builtIn {
            let dir = modelsDirectory.appendingPathComponent(m.id)
            if let f = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).first { installed[m.id] = f }
        }
    }

    public func register(_ manifest: ModelManifest) {
        catalogue.removeAll { $0.id == manifest.id }
        catalogue.append(manifest)
    }

    public func isAvailable(_ m: ModelManifest, on hw: HardwareProfile) -> Bool {
        if m.requiresAppleIntelligence && !hw.supportsAppleIntelligence { return false }
        if m.runtime == .companion { return false }   // available only when a companion is paired (checked by caller)
        return m.builtIn || installed[m.id] != nil
    }

    public func installedURL(_ id: String) -> URL? { installed[id] }

    /// Picks the best available model for a task that fits the mode's memory budget.
    public func select(task: AITask, hardware: HardwareProfile, mode: ProductionMode,
                       builtInAvailability: (ModelManifest) -> Bool = { _ in true }) -> ModelManifest? {
        let effective = hardware.effectiveMode(requested: mode)
        let budget = hardware.memoryBudget(for: effective)
        let candidates = catalogue.filter { m in
            m.tasks.contains(task) && isAvailable(m, on: hardware) && m.peakMemoryBytes <= budget && (!m.builtIn || builtInAvailability(m))
        }
        switch effective {
        case .eco: return candidates.min { ($0.peakMemoryBytes, -$0.qualityTier) < ($1.peakMemoryBytes, -$1.qualityTier) }
        case .studio, .cinematic: return candidates.max { ($0.qualityTier, -Int64($0.peakMemoryBytes)) < ($1.qualityTier, -Int64($1.peakMemoryBytes)) }
        }
    }

    /// Imports weights from a local file (AirDrop, Files, USB) — no network involved. Verifies SHA-256.
    @discardableResult
    public func installFromFile(modelID: String, file: URL, expectedSHA256: String? = nil, freeDiskBytes: UInt64? = nil) throws -> URL {
        guard let m = catalogue.first(where: { $0.id == modelID }) else { throw ModelInstallError.unknownModel(modelID) }
        guard let expected = (m.sha256 ?? expectedSHA256)?.lowercased() else { throw ModelInstallError.missingHash }
        let size = (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.uint64Value ?? 0
        if let free = freeDiskBytes, size > free { throw ModelInstallError.insufficientDisk }
        let actual = try SHA256.hexOfFile(at: file)
        guard actual == expected else { throw ModelInstallError.hashMismatch(expected: expected, actual: actual) }
        let dir = modelsDirectory.appendingPathComponent(m.id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(file.lastPathComponent)
        if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
        try FileManager.default.copyItem(at: file, to: dest)
        installed[m.id] = dest
        return dest
    }

    public func uninstall(_ id: String) throws {
        try? FileManager.default.removeItem(at: modelsDirectory.appendingPathComponent(id))
        installed[id] = nil
    }

    /// Built-in OS capabilities plus optional owner-installed models. Weights are NOT bundled.
    public static let defaultCatalogue: [ModelManifest] = [
        ModelManifest(id: "apple.foundation-models.system", displayName: "Apple on-device foundation model",
                      tasks: [.languageModel], runtime: .appleFoundationModels, version: "system",
                      license: "Apple OS framework (iOS SDK license)", peakMemoryBytes: 0, minimumOS: "iOS 26",
                      requiresAppleIntelligence: true, qualityTier: 2, builtIn: true,
                      notes: "Runs entirely on device; requires Apple Intelligence enabled in Settings and the model downloaded by iOS."),
        ModelManifest(id: "apple.vision.person-segmentation", displayName: "Vision person segmentation",
                      tasks: [.subjectSegmentation, .backgroundRemoval], runtime: .appleVision, version: "system",
                      license: "Apple OS framework", peakMemoryBytes: 150 << 20, minimumOS: "iOS 15", qualityTier: 2, builtIn: true,
                      notes: "VNGeneratePersonSegmentationRequest (fast/balanced/accurate)."),
        ModelManifest(id: "apple.vision.foreground-instance-mask", displayName: "Vision foreground instance mask",
                      tasks: [.subjectSegmentation, .backgroundRemoval], runtime: .appleVision, version: "system",
                      license: "Apple OS framework", peakMemoryBytes: 300 << 20, minimumOS: "iOS 17", qualityTier: 3, builtIn: true,
                      notes: "VNGenerateForegroundInstanceMaskRequest — any salient subject, not only people."),
        ModelManifest(id: "apple.vision.body-pose", displayName: "Vision human body pose",
                      tasks: [.poseEstimation, .motionTracking], runtime: .appleVision, version: "system",
                      license: "Apple OS framework", peakMemoryBytes: 120 << 20, minimumOS: "iOS 14", qualityTier: 2, builtIn: true),
        ModelManifest(id: "apple.vision.object-tracking", displayName: "Vision object tracking",
                      tasks: [.objectTracking, .motionTracking, .videoAnalysis], runtime: .appleVision, version: "system",
                      license: "Apple OS framework", peakMemoryBytes: 80 << 20, minimumOS: "iOS 11", qualityTier: 2, builtIn: true),
        ModelManifest(id: "apple.vision.face-landmarks", displayName: "Vision face landmarks",
                      tasks: [.facialAnimation, .imageUnderstanding], runtime: .appleVision, version: "system",
                      license: "Apple OS framework", peakMemoryBytes: 60 << 20, qualityTier: 1, builtIn: true,
                      notes: "Landmarks and capture quality only; does not synthesise faces."),
        ModelManifest(id: "apple.speech.on-device", displayName: "On-device speech recognition",
                      tasks: [.speechRecognition], runtime: .appleSpeech, version: "system",
                      license: "Apple OS framework", peakMemoryBytes: 200 << 20, qualityTier: 2, builtIn: true,
                      notes: "requiresOnDeviceRecognition = true; refuses rather than falling back to server recognition."),
        ModelManifest(id: "apple.avspeech.system-voices", displayName: "System speech synthesis",
                      tasks: [.voiceSynthesis], runtime: .avSpeechSynthesis, version: "system",
                      license: "Apple OS framework", peakMemoryBytes: 50 << 20, qualityTier: 1, builtIn: true,
                      notes: "Placeholder/temp dialogue voices. Personal Voice only with the voice owner's own authorisation in iOS."),
        ModelManifest(id: "gguf.llama-3.2-3b-instruct-q4km", displayName: "Llama 3.2 3B Instruct (Q4_K_M GGUF)",
                      tasks: [.languageModel], runtime: .llamaCpp, version: "3.2",
                      license: "Llama 3.2 Community License", licenseURL: "https://www.llama.com/llama3_2/license/",
                      sourceURL: "https://huggingface.co/bartowski/Llama-3.2-3B-Instruct-GGUF", sha256: nil,
                      sizeBytes: 2_020_000_000, peakMemoryBytes: 2_600 << 20, quantization: "Q4_K_M", qualityTier: 2, builtIn: false,
                      notes: "Optional. Owner supplies the file and its SHA-256; requires building with the llama.cpp package."),
        ModelManifest(id: "gguf.qwen2.5-1.5b-instruct-q4km", displayName: "Qwen2.5 1.5B Instruct (Q4_K_M GGUF)",
                      tasks: [.languageModel], runtime: .llamaCpp, version: "2.5",
                      license: "Apache-2.0", licenseURL: "https://www.apache.org/licenses/LICENSE-2.0",
                      sourceURL: "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF", sha256: nil,
                      sizeBytes: 1_100_000_000, peakMemoryBytes: 1_500 << 20, quantization: "Q4_K_M", qualityTier: 1, builtIn: false,
                      notes: "Optional ECO-mode language model."),
        ModelManifest(id: "coreml.depth-anything-v2-small", displayName: "Depth Anything V2 Small (Core ML)",
                      tasks: [.depthEstimation], runtime: .coreML, version: "2.0",
                      license: "Apache-2.0", sourceURL: "https://huggingface.co/apple/coreml-depth-anything-v2-small", sha256: nil,
                      sizeBytes: 50_000_000, peakMemoryBytes: 400 << 20, quantization: "F16", qualityTier: 2, builtIn: false,
                      notes: "Optional monocular depth for occlusion ordering. LiDAR depth used when captured instead."),
    ]
}
