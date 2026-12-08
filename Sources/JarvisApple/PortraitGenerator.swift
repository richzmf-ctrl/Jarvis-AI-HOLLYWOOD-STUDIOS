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

    public func generate(prompt: String, negative: String, seed: UInt32, steps: Int = 25, guidance: Float = 7, pndm: Bool = false,
                         checkBlank: Bool = true, intermediate: ((Int, CGImage) -> Void)? = nil,
                         progress: @escaping (Int, Int) -> Bool = { _, _ in true }) throws -> CGImage {
        var cfg = PipelineConfiguration(prompt: prompt)
        cfg.negativePrompt = negative
        cfg.stepCount = steps
        cfg.seed = seed
        cfg.guidanceScale = guidance
        cfg.imageCount = 1
        cfg.schedulerType = pndm ? .pndmScheduler : .dpmSolverMultistepScheduler
        cfg.useDenoisedIntermediates = intermediate != nil
        if isXL { cfg.encoderScaleFactor = 0.13025; cfg.decoderScaleFactor = 0.13025; cfg.schedulerTimestepSpacing = .karras }
        let images = try pipeline.generateImages(configuration: cfg) { p in
            if let cb = intermediate, let first = p.currentImages.first, let im = first { cb(p.step, im) }
            return progress(p.step, p.stepCount)
        }
        guard let first = images.first, let img = first else {
            throw NSError(domain: "PortraitGenerator", code: 2, userInfo: [NSLocalizedDescriptionKey: "No image was produced (the safety checker may have filtered it)."])
        }
        if checkBlank && Self.isBlank(img) {
            throw NSError(domain: "PortraitGenerator", code: 3, userInfo: [NSLocalizedDescriptionKey: "The model produced a blank (black) image — a numeric precision failure on this compute unit. Try the Neural Engine or CPU setting."])
        }
        return img
    }

    /// Mean and max of each RGB channel on a 64×64 downsample, for diagnostics.
    public static func stats(_ img: CGImage) -> String {
        let w = 64, h = 64
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return "no context" }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        var sum = [0.0, 0.0, 0.0], mx = [0, 0, 0]
        for i in stride(from: 0, to: px.count, by: 4) { for c in 0..<3 { sum[c] += Double(px[i + c]); mx[c] = max(mx[c], Int(px[i + c])) } }
        let n = Double(w * h)
        return String(format: "%dx%d bpp=%d alpha=%d mean=(%.1f, %.1f, %.1f) max=(%d, %d, %d)", img.width, img.height, img.bitsPerPixel,
                      Int(img.alphaInfo.rawValue), sum[0] / n, sum[1] / n, sum[2] / n, mx[0], mx[1], mx[2])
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
