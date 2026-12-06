import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision
import JarvisCore

/// Per-shot compositing instruction: owner's take (segmented) over a plate, optional digital co-star layer at its marker.
final class JarvisCompositionInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    enum Segmentation { case person(VNGeneratePersonSegmentationRequest.QualityLevel), chroma, none }
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID: CMPersistentTrackID = kCMPersistentTrackID_Invalid
    let takeTrackID: CMPersistentTrackID
    let coStarTrackID: CMPersistentTrackID?
    let plate: CIImage?
    let marker: CoStarMarker?
    let segmentation: Segmentation
    let snow: Bool
    let shadow: Bool
    var lookGains: (CGFloat, CGFloat, CGFloat)?          // computed from the first frame, then reused (stable grade)

    init(timeRange: CMTimeRange, takeTrackID: CMPersistentTrackID, coStarTrackID: CMPersistentTrackID?, plate: CIImage?,
         marker: CoStarMarker?, segmentation: Segmentation, snow: Bool, shadow: Bool = true) {
        self.timeRange = timeRange; self.takeTrackID = takeTrackID; self.coStarTrackID = coStarTrackID
        self.plate = plate; self.marker = marker; self.segmentation = segmentation; self.snow = snow; self.shadow = shadow
        var ids = [NSNumber(value: takeTrackID)]; if let c = coStarTrackID { ids.append(NSNumber(value: c)) }
        requiredSourceTrackIDs = ids
    }
}

final class JarvisVideoCompositor: NSObject, AVVideoCompositing {
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let sequence = VNSequenceRequestHandler()
    private let queue = DispatchQueue(label: "jarvis.compositor")
    private var renderContext: AVVideoCompositionRenderContext?

    let sourcePixelBufferAttributes: [String: Any]? = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    let requiredPixelBufferAttributesForRenderContext: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) { queue.sync { renderContext = newRenderContext } }
    func cancelAllPendingVideoCompositionRequests() {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        queue.async {
            autoreleasepool {
                do { request.finish(withComposedVideoFrame: try self.render(request)) }
                catch { request.finish(with: error) }
            }
        }
    }

    private func render(_ request: AVAsynchronousVideoCompositionRequest) throws -> CVPixelBuffer {
        guard let ins = request.videoCompositionInstruction as? JarvisCompositionInstruction,
              let takeBuffer = request.sourceFrame(byTrackID: ins.takeTrackID),
              let out = request.renderContext.newPixelBuffer() else { throw MediaError(description: "missing source frame") }
        let size = request.renderContext.size
        let extent = CGRect(origin: .zero, size: size)
        var fg = CIImage(cvPixelBuffer: takeBuffer)
        fg = fg.transformed(by: CGAffineTransform(scaleX: size.width / fg.extent.width, y: size.height / fg.extent.height))
        var frame: CIImage
        switch ins.segmentation {
        case .none:
            frame = fg
        case .person(let quality):
            let mask = try personMask(takeBuffer, quality: quality, size: size)
            frame = try composite(fg: fg, mask: mask, ins: ins, extent: extent)
        case .chroma:
            let keyed = fg.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": 32, "inputCubeData": ChromaCube.green])
            frame = try composite(fg: fg, mask: alphaMask(keyed, extent: extent), ins: ins, extent: extent)
        }
        if let csID = ins.coStarTrackID, let csBuffer = request.sourceFrame(byTrackID: csID) {
            frame = placeCoStar(CIImage(cvPixelBuffer: csBuffer), over: frame, marker: ins.marker, size: size)
        }
        if ins.snow { frame = SnowLayer.apply(to: frame, time: request.compositionTime.seconds, extent: extent) }
        context.render(frame.cropped(to: extent), to: out)
        return out
    }

    private func personMask(_ buffer: CVPixelBuffer, quality: VNGeneratePersonSegmentationRequest.QualityLevel, size: CGSize) throws -> CIImage {
        let req = VNGeneratePersonSegmentationRequest()
        req.qualityLevel = quality
        req.outputPixelFormat = kCVPixelFormatType_OneComponent8
        try sequence.perform([req], on: buffer)          // sequence handler gives temporally stable masks
        guard let maskBuffer = req.results?.first?.pixelBuffer else { throw MediaError(description: "no person found") }
        let m = CIImage(cvPixelBuffer: maskBuffer)
        return m.transformed(by: CGAffineTransform(scaleX: size.width / m.extent.width, y: size.height / m.extent.height))
    }

    private func alphaMask(_ keyed: CIImage, extent: CGRect) -> CIImage {
        // Alpha channel of the keyed image → greyscale mask.
        keyed.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 1), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 1), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)]).cropped(to: extent)
    }

    private func composite(fg: CIImage, mask: CIImage, ins: JarvisCompositionInstruction, extent: CGRect) throws -> CIImage {
        guard let plate = ins.plate else { return fg }
        let bg = plate.transformed(by: CGAffineTransform(scaleX: extent.width / plate.extent.width, y: extent.height / plate.extent.height)).cropped(to: extent)
        // Lighting / colour match: per-channel gains from subject mean vs plate mean (computed once per shot).
        if ins.lookGains == nil {
            let subjectMean = mean(fg.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: CIImage(color: .black).cropped(to: extent), kCIInputMaskImageKey: mask]), extent: extent)
            let coverage = max(0.02, mean(mask, extent: extent).0)
            let subject = (subjectMean.0 / coverage, subjectMean.1 / coverage, subjectMean.2 / coverage)   // mean over subject pixels only
            let plateMean = mean(bg, extent: extent)
            let sL = max(1e-3, (subject.0 + subject.1 + subject.2) / 3), pL = max(1e-3, (plateMean.0 + plateMean.1 + plateMean.2) / 3)
            // Match chromaticity (white balance) toward the plate at 40% strength, clamped.
            func g(_ s: CGFloat, _ p: CGFloat) -> CGFloat { min(1.6, max(0.6, 1 + ((p / pL) / max(1e-3, s / sL) - 1) * 0.4)) }
            ins.lookGains = (g(subject.0, plateMean.0), g(subject.1, plateMean.1), g(subject.2, plateMean.2))
        }
        let gains = ins.lookGains!
        let graded = fg.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: gains.0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: gains.1, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: gains.2, w: 0)])
        var base = bg
        if ins.shadow {
            let shadowMask = mask.transformed(by: CGAffineTransform(translationX: extent.width * 0.006, y: -extent.height * 0.006))
                .applyingGaussianBlur(sigma: 8).cropped(to: extent)
                .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0.4, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0.4, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0.4, w: 0)])
            base = CIImage(color: .black).cropped(to: extent).applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: bg, kCIInputMaskImageKey: shadowMask])
        }
        let feathered = mask.applyingGaussianBlur(sigma: 1.2).cropped(to: extent)
        return graded.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: base, kCIInputMaskImageKey: feathered])
    }

    private func placeCoStar(_ cs: CIImage, over frame: CIImage, marker: CoStarMarker?, size: CGSize) -> CIImage {
        let m = marker ?? CoStarMarker(character: "co-star", x: 0.66, y: 0.55, heightFraction: 0.62, eyelineX: 0.66, eyelineY: 0.3)
        let keyed = cs.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": 32, "inputCubeData": ChromaCube.green])
        let scale = size.height * m.heightFraction / cs.extent.height
        let w = cs.extent.width * scale, h = cs.extent.height * scale
        // Marker coordinates are top-left based; Core Image is bottom-left based.
        let tx = size.width * m.x - w / 2, ty = size.height * (1 - m.y) - h / 2
        let placed = keyed.transformed(by: CGAffineTransform(scaleX: scale, y: scale).concatenating(CGAffineTransform(translationX: tx, y: ty)))
        return placed.composited(over: frame)
    }

    private func mean(_ image: CIImage, extent: CGRect) -> (CGFloat, CGFloat, CGFloat) {
        let avg = image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: extent)])
        var px = [UInt8](repeating: 0, count: 4)
        context.render(avg, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        return (CGFloat(px[0]) / 255, CGFloat(px[1]) / 255, CGFloat(px[2]) / 255)
    }
}

/// Colour cube that makes green-screen pixels transparent (the standard Core Image chroma-key technique).
enum ChromaCube {
    static let green: Data = {
        let size = 32
        var cube = [Float](); cube.reserveCapacity(size * size * size * 4)
        for z in 0..<size { for y in 0..<size { for x in 0..<size {
            let r = Float(x) / Float(size - 1), g = Float(y) / Float(size - 1), b = Float(z) / Float(size - 1)
            let maxC = max(r, g, b), minC = min(r, g, b)
            var hue: Float = 0
            if maxC != minC {
                if maxC == g { hue = 120 + 60 * (b - r) / (maxC - minC) }
                else if maxC == r { hue = 60 * (g - b) / (maxC - minC) } else { hue = 240 + 60 * (r - g) / (maxC - minC) }
            }
            let sat = maxC == 0 ? 0 : (maxC - minC) / maxC
            let alpha: Float = (hue > 80 && hue < 160 && sat > 0.35 && g > 0.25) ? 0 : 1
            cube += [r * alpha, g * alpha, b * alpha, alpha]
        } } }
        return cube.withUnsafeBufferPointer { Data(buffer: $0) }
    }()
}

/// Procedural snowfall: sparse noise thresholded into flakes, drifting with composition time.
enum SnowLayer {
    static func apply(to image: CIImage, time: Double, extent: CGRect) -> CIImage {
        let noise = CIFilter.randomGenerator().outputImage!
        let flakes = noise.transformed(by: CGAffineTransform(scaleX: 3, y: 3).translatedBy(x: CGFloat(time * 4), y: CGFloat(-time * 30)))
            .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                                                          "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 1, w: 0),
                                                          "inputBiasVector": CIVector(x: 1, y: 1, z: 1, w: -0.985)])
            .applyingFilter("CIColorClamp").applyingGaussianBlur(sigma: 1.0).cropped(to: extent)
        return flakes.applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 6]).composited(over: image)
    }
}

/// Builds and exports a per-shot composite.
enum ShotCompositor {
    static func render(take: URL, coStar: URL?, plate: URL?, marker: CoStarMarker?, mode: ProductionMode, snow: Bool,
                       chroma: Bool, to out: URL) async throws -> URL {
        let comp = AVMutableComposition()
        let takeAsset = AVURLAsset(url: take)
        guard let tv = try await takeAsset.loadTracks(withMediaType: .video).first else { throw MediaError(description: "take has no video") }
        let duration = try await takeAsset.load(.duration)
        let range = CMTimeRange(start: .zero, duration: duration)
        let vTrack = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
        try vTrack.insertTimeRange(range, of: tv, at: .zero)
        if let ta = try await takeAsset.loadTracks(withMediaType: .audio).first {
            try comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!.insertTimeRange(range, of: ta, at: .zero)
        }
        var csID: CMPersistentTrackID?
        if let coStar, let cv = try await AVURLAsset(url: coStar).loadTracks(withMediaType: .video).first {
            let csDur = try await AVURLAsset(url: coStar).load(.duration)
            let t = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
            try t.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(csDur, duration)), of: cv, at: .zero)
            csID = t.trackID
        }
        let (size, transform, fps) = try await tv.load(.naturalSize, .preferredTransform, .nominalFrameRate)
        let oriented = CGRect(origin: .zero, size: size).applying(transform).size
        let quality: VNGeneratePersonSegmentationRequest.QualityLevel = mode == .eco ? .fast : (mode == .studio ? .balanced : .accurate)
        let plateImage = plate.flatMap { CIImage(contentsOf: $0) }
        let ins = JarvisCompositionInstruction(timeRange: range, takeTrackID: vTrack.trackID, coStarTrackID: csID, plate: plateImage, marker: marker,
                                               segmentation: plateImage == nil ? .none : (chroma ? .chroma : .person(quality)), snow: snow)
        let vc = AVMutableVideoComposition()
        vc.customVideoCompositorClass = JarvisVideoCompositor.self
        vc.instructions = [ins]
        vc.renderSize = CGSize(width: abs(oriented.width), height: abs(oriented.height))
        vc.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, fps.rounded())))
        try? FileManager.default.removeItem(at: out)
        guard let export = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else { throw MediaError(description: "export session") }
        export.videoComposition = vc
        export.outputURL = out
        export.outputFileType = .mov
        await export.export()
        if let e = export.error { throw e }
        guard export.status == .completed else { throw MediaError(description: "composite export status \(export.status.rawValue)") }
        return out
    }
}
