#if canImport(CoreML) && canImport(StableDiffusion)
import CoreML
import CoreGraphics
import Foundation
import StableDiffusion

/// On-device photoreal image generation with Apple's Core ML Stable Diffusion (SD 1.5/2.x or SDXL resources
/// downloaded by the Model Center). No network access is used during generation.
public final class PortraitGenerator {
    public let resources: URL
    public let isXL: Bool
    let pipeline: StableDiffusionPipelineProtocol

    public static func isValidResourceFolder(_ url: URL) -> Bool {
        let fm = FileManager.default
        let hasUnet = fm.fileExists(atPath: url.appendingPathComponent("Unet.mlmodelc").path) || fm.fileExists(atPath: url.appendingPathComponent("UnetChunk1.mlmodelc").path)
        return hasUnet && fm.fileExists(atPath: url.appendingPathComponent("VAEDecoder.mlmodelc").path) && fm.fileExists(atPath: url.appendingPathComponent("merges.txt").path)
    }

    public init(resources: URL, computeUnits: MLComputeUnits = .cpuAndNeuralEngine, reduceMemory: Bool = true) throws {
        self.resources = resources
        let config = MLModelConfiguration(); config.computeUnits = computeUnits
        isXL = FileManager.default.fileExists(atPath: resources.appendingPathComponent("TextEncoder2.mlmodelc").path)
        if isXL {
            pipeline = try StableDiffusionXLPipeline(resourcesAt: resources, configuration: config, reduceMemory: reduceMemory)
        } else {
            pipeline = try StableDiffusionPipeline(resourcesAt: resources, controlNet: [], configuration: config, disableSafety: false, reduceMemory: reduceMemory)
        }
        try pipeline.loadResources()
    }

    public func generate(prompt: String, negative: String, seed: UInt32, steps: Int = 25, guidance: Float = 7,
                         progress: @escaping (Int, Int) -> Bool = { _, _ in true }) throws -> CGImage {
        var cfg = PipelineConfiguration(prompt: prompt)
        cfg.negativePrompt = negative
        cfg.stepCount = steps
        cfg.seed = seed
        cfg.guidanceScale = guidance
        cfg.imageCount = 1
        cfg.schedulerType = .dpmSolverMultistepScheduler
        if isXL { cfg.encoderScaleFactor = 0.13025; cfg.decoderScaleFactor = 0.13025; cfg.schedulerTimestepSpacing = .karras }
        let images = try pipeline.generateImages(configuration: cfg) { p in progress(p.step, p.stepCount) }
        guard let first = images.first, let img = first else {
            throw NSError(domain: "PortraitGenerator", code: 2, userInfo: [NSLocalizedDescriptionKey: "No image was produced (the safety checker may have filtered it)."])
        }
        if Self.isBlank(img) {
            throw NSError(domain: "PortraitGenerator", code: 3, userInfo: [NSLocalizedDescriptionKey: "The model produced a blank (black) image — a numeric precision failure on this compute unit. Try the Neural Engine or CPU setting."])
        }
        return img
    }

    /// True when every sampled pixel is (near) black — the signature of NaNs in half-precision decoding.
    public static func isBlank(_ img: CGImage) -> Bool {
        let w = 32, h = 32
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return stride(from: 0, to: px.count, by: 4).allSatisfy { px[$0] < 4 && px[$0 + 1] < 4 && px[$0 + 2] < 4 }
    }
}
#endif
