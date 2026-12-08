import Foundation
import CoreML
import CoreGraphics
import UIKit
import StableDiffusion

/// Local text-to-image / image-to-image using Apple's Core ML Stable Diffusion pipeline.
/// Model weights are NOT bundled (they are 1–2 GB). The user imports a compiled Core ML model folder
/// (TextEncoder.mlmodelc, Unet.mlmodelc or UnetChunk1/2, VAEDecoder.mlmodelc, vocab.json, merges.txt; optional VAEEncoder for img2img).
final class DiffusionImageEngine: @unchecked Sendable {
    let modelFolder: URL
    private var pipeline: StableDiffusionPipeline?
    private let lock = NSLock()

    init(modelFolder: URL) { self.modelFolder = modelFolder }

    /// Read without the lock so the UI never waits on a running generation.
    private(set) var isLoaded = false

    /// Devices with ≥ 6 GB (iPhone 15 Pro / 16 Pro) keep every sub-model resident between images. That removes the
    /// multi-second unload/reload of the text encoder, U-Net and decoder that `reduceMemory` costs on every image.
    static var keepResident: Bool { ProcessInfo.processInfo.physicalMemory >= 6 * 1_073_741_824 }

    static func validate(folder: URL) -> (ok: Bool, missing: [String], supportsImageToImage: Bool) {
        let fm = FileManager.default
        func exists(_ n: String) -> Bool { fm.fileExists(atPath: folder.appendingPathComponent(n).path) }
        var missing: [String] = []
        for req in ["TextEncoder.mlmodelc", "VAEDecoder.mlmodelc", "vocab.json", "merges.txt"] where !exists(req) { missing.append(req) }
        if !exists("Unet.mlmodelc") && !(exists("UnetChunk1.mlmodelc") && exists("UnetChunk2.mlmodelc")) {
            missing.append("Unet.mlmodelc (or UnetChunk1/2.mlmodelc)")
        }
        return (missing.isEmpty, missing, exists("VAEEncoder.mlmodelc"))
    }

    func load() throws {
        lock.lock(); defer { lock.unlock() }
        try loadLocked()
    }

    private func loadLocked() throws {
        guard pipeline == nil else { return }
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndNeuralEngine
        let p = try StableDiffusionPipeline(resourcesAt: modelFolder, controlNet: [], configuration: config,
                                            disableSafety: false, reduceMemory: !Self.keepResident)
        try p.loadResources()
        pipeline = p
        isLoaded = true
    }

    func unload() {
        lock.lock(); defer { lock.unlock() }
        pipeline?.unloadResources()
        pipeline = nil
        isLoaded = false
    }

    /// Generates real images on the Neural Engine. Returns nil entries for images rejected by the safety checker.
    func generate(prompt: String, negativePrompt: String, steps: Int, seed: UInt32, guidance: Float = 7.5,
                  startingImage: CGImage? = nil, strength: Float = 0.6,
                  progress: @escaping (Int, Int) -> Bool) throws -> [CGImage] {
        lock.lock(); defer { lock.unlock() }
        try loadLocked()
        guard let pipeline else { throw LanguageEngineError.unavailable("Diffusion pipeline not loaded") }
        var cfg = StableDiffusionPipeline.Configuration(prompt: prompt)
        cfg.negativePrompt = negativePrompt
        cfg.stepCount = steps
        cfg.seed = seed
        cfg.guidanceScale = guidance
        cfg.imageCount = 1
        cfg.schedulerType = .dpmSolverMultistepScheduler
        if let startingImage {
            cfg.startingImage = startingImage
            cfg.strength = strength
        }
        let images = try pipeline.generateImages(configuration: cfg) { p in
            progress(p.step, p.stepCount)
        }
        return images.compactMap { $0 }
    }
}

enum PromptBuilder {
    static let liveActionNegative = "cartoon, anime, illustration, painting, drawing, 3d render, cgi, doll, plastic skin, deformed hands, extra fingers, watermark, text, logo, blurry"

    static func headshot(for actor: DigitalActor) -> String {
        var parts = ["cinematic live-action headshot photograph of a \(actor.playingAgeLow)-\(actor.playingAgeHigh) year old actor"]
        for v in [actor.appearance, actor.faceShape, actor.hair, actor.eyeColor.isEmpty ? "" : "\(actor.eyeColor) eyes", actor.skin, actor.facialHair, actor.build, actor.wardrobeStyle] where !v.isEmpty {
            parts.append(v)
        }
        parts.append("85mm lens, shallow depth of field, soft key light, natural skin texture, film grain, photorealistic")
        if !actor.promptDNA.isEmpty { parts.append(actor.promptDNA) }
        return parts.joined(separator: ", ")
    }

    static func storyboard(shot: Shot, scene: SceneItem?, actorsByName: [String: DigitalActor]) -> String {
        var parts = ["film still", shot.type.rawValue.lowercased() + " shot", "\(shot.lens) lens"]
        if let scene { parts.append(scene.heading.lowercased()) }
        if !shot.action.isEmpty { parts.append(shot.action) }
        for name in shot.actorNames {
            if let a = actorsByName[name] { parts.append("\(name): \(a.appearance) \(a.hair)") }
        }
        if !shot.lighting.isEmpty { parts.append(shot.lighting) }
        if !shot.wardrobeNote.isEmpty { parts.append("wearing \(shot.wardrobeNote)") }
        parts.append("cinematic live-action, photorealistic, anamorphic, color graded")
        return parts.joined(separator: ", ")
    }
}
