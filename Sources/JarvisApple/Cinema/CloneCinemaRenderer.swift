#if canImport(CoreImage) && canImport(Vision) && canImport(AVFoundation)
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreGraphics
import Vision
import AVFoundation
import Foundation
import JarvisCore

/// Renders Clone Cinema scenes: each consented clone is performed from their own photo (photoreal 2.5D face
/// performance with lip-sync, blinks and nods), cut out with Vision person segmentation, colour-matched into a
/// real location photo with shallow depth of field and camera moves, then finished with the film look.
/// No 3D actors are used. Limits: faces/upper bodies perform; bodies do not walk or gesture.
public final class CloneCinemaRenderer {
    public struct Talent {
        public let name: String
        let image: CIImage                 // photo (bottom-left origin, CI space)
        let mask: CIImage                  // soft person alpha at photo size
        let performer: PhotorealPerformer?
        let landmarks: FaceLandmarks?
        let size: CGSize
        let personBox: CGRect              // top-left pixel coords
        let croppedAtBottom: Bool
        let meanColour: [CGFloat]
        public var canSpeak: Bool { performer != nil }
    }

    public enum CinemaError: Error, LocalizedError {
        case noPerson(String), missingTalent(String)
        public var errorDescription: String? {
            switch self {
            case .noPerson(let n): return "No person was found in \(n)'s photo."
            case .missingTalent(let n): return "No clone photo for \(n)."
            }
        }
    }

    static let ctx = CIContext(options: [.cacheIntermediates: false])

    /// Prepares a clone's photo: downscale, person segmentation, face landmarks, colour statistics.
    public static func prepare(name: String, photo full: CGImage, maxHeight: Int = 1400) throws -> Talent {
        var cg = full
        if cg.height > maxHeight {
            let k = Double(maxHeight) / Double(cg.height)
            cg = ImageBridge.cgImage(ImageBridge.rgba(cg, maxSide: Int(Double(max(cg.width, cg.height)) * k)))
        }
        let size = CGSize(width: cg.width, height: cg.height)
        let req = VNGeneratePersonSegmentationRequest()
        req.qualityLevel = .accurate; req.outputPixelFormat = kCVPixelFormatType_OneComponent8
        try VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        guard let buf = req.results?.first?.pixelBuffer else { throw CinemaError.noPerson(name) }
        var mask = CIImage(cvPixelBuffer: buf)
        mask = mask.transformed(by: CGAffineTransform(scaleX: size.width / mask.extent.width, y: size.height / mask.extent.height))
        mask = mask.applyingGaussianBlur(sigma: 1.2).cropped(to: CGRect(origin: .zero, size: size))
        // Person box from the mask (top-left coords) and whether the person is cut off by the photo's bottom edge.
        let (box, bottom) = maskBox(buf)
        guard box.width > 4, box.height > 4 else { throw CinemaError.noPerson(name) }
        let sx = size.width / CGFloat(CVPixelBufferGetWidth(buf)), sy = size.height / CGFloat(CVPixelBufferGetHeight(buf))
        let personBox = CGRect(x: box.minX * sx, y: box.minY * sy, width: box.width * sx, height: box.height * sy)
        let lm = try? FaceLandmarkDetector.detect(cg)
        let performer = lm.map { PhotorealPerformer(portrait: ImageBridge.rgba(cg), landmarks: $0) }
        let image = CIImage(cgImage: cg)
        let mean = average(image.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: mask]), ext: image.extent, weight: average(mask, ext: image.extent)[0])
        return Talent(name: name, image: image, mask: mask, performer: performer, landmarks: lm, size: size, personBox: personBox, croppedAtBottom: bottom, meanColour: mean)
    }

    static func maskBox(_ buf: CVPixelBuffer) -> (CGRect, Bool) {
        CVPixelBufferLockBaseAddress(buf, .readOnly); defer { CVPixelBufferUnlockBaseAddress(buf, .readOnly) }
        let w = CVPixelBufferGetWidth(buf), h = CVPixelBufferGetHeight(buf), row = CVPixelBufferGetBytesPerRow(buf)
        let p = CVPixelBufferGetBaseAddress(buf)!.assumingMemoryBound(to: UInt8.self)
        var x0 = w, y0 = h, x1 = -1, y1 = -1
        for y in 0..<h { for x in 0..<w where p[y * row + x] > 127 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        guard x1 >= 0 else { return (.zero, false) }
        return (CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1), y1 >= h - 3)
    }

    /// Mean RGB of an image (optionally normalised by the mean of a mask, for masked averages).
    static func average(_ img: CIImage, ext: CGRect, weight: CGFloat = 1) -> [CGFloat] {
        let f = CIFilter.areaAverage(); f.inputImage = img; f.extent = ext
        var px = [Float](repeating: 0, count: 4)
        ctx.render(f.outputImage!, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        let w = max(0.0001, weight)
        return [CGFloat(px[0]) / w, CGFloat(px[1]) / w, CGFloat(px[2]) / w]
    }

    public let look: FilmLook
    public let width: Int, height: Int, fps: Double
    let grader: FilmGrader

    public init(look: FilmLook, width: Int = 1920, height: Int = 1080, fps: Double = 24) {
        self.look = look; self.width = width; self.height = height; self.fps = fps
        grader = FilmGrader(look: look)
    }

    /// Face height as a fraction of frame height for each shot kind.
    static func faceFraction(_ k: CloneShot.Kind, cropped: Bool) -> CGFloat {
        switch k {
        case .establishing: return cropped ? 0.11 : 0.065
        case .twoShot: return 0.15
        case .single, .reaction: return 0.27
        }
    }

    /// One composited, graded frame of the plan at time t.
    func frame(_ t: Double, shot s: CloneShot, plan: ClonePlan, talents: [String: Talent], plate: CIImage, plateMean: [CGFloat],
               tracks: [Int: LipSyncTrack], blinks: [String: BlinkSchedule]) -> CIImage {
        let W = CGFloat(width), H = CGFloat(height), out = CGRect(x: 0, y: 0, width: W, height: H)
        let local = (t - s.start) / max(0.001, s.duration)
        let push = CGFloat(s.pushFrom + (s.pushTo - s.pushFrom) * smooth(local))
        let (dx, dy) = CloneCinema.drift(t, seed: Double(s.start))
        // Background plate: fill the frame, camera push and drift (parallax: plate moves less than the actors).
        let pScale = max(W / plate.extent.width, H / plate.extent.height) * (1 + (push - 1) * 0.6)
        var bg = plate.transformed(by: CGAffineTransform(scaleX: pScale, y: pScale))
        bg = bg.transformed(by: CGAffineTransform(translationX: (W - bg.extent.width) / 2 + CGFloat(dx) * W * 0.6, y: (H - bg.extent.height) / 2 + CGFloat(dy) * H * 0.6))
        let blur: CGFloat = {
            switch s.kind { case .establishing: return 0.003; case .twoShot: return 0.007; case .single, .reaction: return 0.013 }
        }() * H * CGFloat(look.defocus)
        if blur > 0.5 { bg = bg.clampedToExtent().applyingGaussianBlur(sigma: Double(blur)).cropped(to: out) }
        var frame = bg.cropped(to: out)
        // Actors, back to front (left to right is fine for 2-person coverage).
        for (i, name) in s.subjects.enumerated() {
            guard let tal = talents[name] else { continue }
            var img = tal.image
            if let perf = tal.performer {
                var mouth = MouthPose.rest, nod = 0.0, emotion = Emotion.neutral
                if let cue = CloneCinema.cue(for: name, at: t, in: plan), let tr = tracks[cue.lineIndex] {
                    let lt = t - cue.start
                    mouth = tr.pose(at: lt); emotion = cue.emotion
                    if let on = tr.wordOnsets.last(where: { $0 <= lt }), lt - on < 0.25 { nod = sin((lt - on) / 0.25 * .pi) * 0.5 }
                } else if s.kind == .reaction {
                    nod = max(0, sin(local * .pi * 2)) * 0.35   // listening nod
                }
                let f = perf.render(PhotorealPerformer.Frame(mouth: mouth, blink: blinks[name]?.closure(at: t) ?? 0, nod: nod, t: t, emotion: emotion))
                img = CIImage(cgImage: ImageBridge.cgImage(f))
            }
            // Colour match into the plate's light (subtle), then cut out with the person mask.
            let tl = max(0.01, (tal.meanColour[0] * 0.2126 + tal.meanColour[1] * 0.7152 + tal.meanColour[2] * 0.0722))
            let pl = max(0.01, (plateMean[0] * 0.2126 + plateMean[1] * 0.7152 + plateMean[2] * 0.0722))
            let bright = pow(pl / tl, 0.2)
            func gain(_ c: Int) -> CGFloat { bright * (1 + 0.35 * (plateMean[c] / pl - tal.meanColour[c] / tl)) }
            img = img.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: gain(0), y: 0, z: 0, w: 0),
                                                                   "inputGVector": CIVector(x: 0, y: gain(1), z: 0, w: 0),
                                                                   "inputBVector": CIVector(x: 0, y: 0, z: gain(2), w: 0)])
            var cut = img.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: tal.mask])
            // Placement: scale by face height (or body height), face on the eye line, person's cut edge below frame.
            let ff = Self.faceFraction(s.kind, cropped: tal.croppedAtBottom) * push
            let faceH = tal.landmarks.map { CGFloat($0.faceBox[3]) } ?? tal.personBox.height / 7
            let k = ff * H / faceH
            let breathe = 1 + 0.003 * CGFloat(sin(t * 1.7 + Double(i)))
            let faceCx = tal.landmarks.map { CGFloat($0.faceBox[0] + $0.faceBox[2] / 2) } ?? tal.personBox.midX
            let faceCyTop = tal.landmarks.map { CGFloat($0.faceBox[1] + $0.faceBox[3] * 0.45) } ?? (tal.personBox.minY + faceH * 0.6)
            let faceCy = tal.size.height - faceCyTop                       // CI (bottom-left) coords
            let eyeLine: CGFloat = s.kind == .establishing ? 0.60 : 0.64    // eyes in the upper third
            var tx = CGFloat(s.positions[min(i, s.positions.count - 1)]) * W - faceCx * k
            var ty = eyeLine * H - faceCy * k * breathe
            if tal.croppedAtBottom {
                let bottomInFrame = ty + (tal.size.height - tal.personBox.maxY) * k
                if bottomInFrame > 0 { ty -= bottomInFrame + 2 }           // the photo's cut edge sits below frame
            }
            tx += CGFloat(dx) * W; ty += CGFloat(dy) * H
            cut = cut.transformed(by: CGAffineTransform(scaleX: k, y: k * breathe).concatenating(CGAffineTransform(translationX: tx, y: ty)))
            frame = cut.composited(over: frame)
        }
        return grader.grade(frame.cropped(to: out), time: t)
    }

    func smooth(_ x: Double) -> Double { let c = min(1, max(0, x)); return c * c * (3 - 2 * c) }

    /// Mixes the scene's dialogue at its cue times over a quiet room tone.
    public static func sceneAudio(plan: ClonePlan, voices: [Int: AudioClip], sampleRate: Int = 48_000, roomTone: Float = 0.0025) -> AudioClip {
        let n = Int(plan.duration * Double(sampleRate)) + 1
        var s = [Float](repeating: 0, count: n)
        var rng = SplitMix64(seed: 99), pink: Float = 0
        for i in 0..<n { pink = pink * 0.97 + (Float(rng.unit()) - 0.5) * 0.03; s[i] = pink * roomTone * 12 }
        for cue in plan.dialogue {
            guard let v = voices[cue.lineIndex] else { continue }
            let start = Int(cue.start * Double(sampleRate)), ratio = Double(v.sampleRate) / Double(sampleRate)
            let len = Int(Double(v.samples.count) / ratio)
            for j in 0..<len where start + j < n {
                let src = Double(j) * ratio, a = Int(src), f = Float(src - Double(a))
                let x0 = v.samples[min(a, v.samples.count - 1)], x1 = v.samples[min(a + 1, v.samples.count - 1)]
                s[start + j] += x0 + (x1 - x0) * f
            }
        }
        return AudioClip(samples: s, sampleRate: sampleRate)
    }

    /// Renders a whole planned scene to an MP4 with its dialogue mix.
    public func render(plan: ClonePlan, talents: [String: Talent], plate cgPlate: CGImage, voices: [Int: AudioClip], to url: URL,
                       tap: ((CIImage, Int) -> Void)? = nil, progress: (Double) -> Void = { _ in }) throws -> URL {
        for s in plan.shots { for n in s.subjects where talents[n] == nil { throw CinemaError.missingTalent(n) } }
        let plate = CIImage(cgImage: cgPlate)
        let plateMean = Self.average(plate, ext: plate.extent)
        var tracks: [Int: LipSyncTrack] = [:]
        for cue in plan.dialogue { if let v = voices[cue.lineIndex] { tracks[cue.lineIndex] = LipSyncTrack.build(text: cue.text, audio: v) } }
        var blinks: [String: BlinkSchedule] = [:]
        for (i, n) in talents.keys.sorted().enumerated() { blinks[n] = BlinkSchedule(duration: plan.duration + 1, seed: UInt64(17 + i * 31)) }
        let sink = try AVFrameSink(url: url, width: width, height: height, fps: fps)
        let frames = Int((plan.duration * fps).rounded(.up))
        for i in 0..<frames {
            let t = Double(i) / fps
            guard let shot = plan.shots.first(where: { t >= $0.start && t < $0.end }) ?? plan.shots.last else { break }
            let img = frame(t, shot: shot, plan: plan, talents: talents, plate: plate, plateMean: plateMean, tracks: tracks, blinks: blinks)
            tap?(img, i)
            try sink.append(img, index: i, context: Self.ctx)
            progress(Double(i + 1) / Double(frames))
        }
        return try sink.finish(audio: Self.sceneAudio(plan: plan, voices: voices))
    }
}
#endif
