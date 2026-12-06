import Foundation

/// Face landmarks in portrait pixel coordinates (origin top-left). On Apple devices these come from
/// Vision's VNDetectFaceLandmarksRequest; tests supply them directly.
public struct FaceLandmarks: Codable, Equatable, Sendable {
    public var faceBox: [Double]            // x, y, w, h
    public var outerLips: [Point2]
    public var innerLips: [Point2]
    public var leftEye: [Point2]
    public var rightEye: [Point2]
    public var faceContour: [Point2]         // jaw line, ear to ear
    public var noseTip: Point2?
    public init(faceBox: [Double], outerLips: [Point2], innerLips: [Point2], leftEye: [Point2], rightEye: [Point2], faceContour: [Point2], noseTip: Point2? = nil) {
        self.faceBox = faceBox; self.outerLips = outerLips; self.innerLips = innerLips; self.leftEye = leftEye; self.rightEye = rightEye
        self.faceContour = faceContour; self.noseTip = noseTip
    }
    static func centroid(_ p: [Point2]) -> Point2 { Point2(p.map(\.x).reduce(0, +) / Double(max(1, p.count)), p.map(\.y).reduce(0, +) / Double(max(1, p.count))) }
    public var mouthCenter: Point2 { Self.centroid(outerLips) }
    public var mouthWidth: Double { (outerLips.map(\.x).max() ?? 0) - (outerLips.map(\.x).min() ?? 0) }
    public var faceHeight: Double { faceBox[3] }
}

/// Animates a single photoreal portrait: audio-driven jaw/lip deformation with a rendered mouth interior and teeth,
/// eyelid blinks, nods and idle head motion, all as a smooth image warp of the real pixels. This is a 2.5D
/// performance (head-and-shoulders dialogue coverage). It cannot turn the head far, walk or change the body pose.
public final class PhotorealPerformer {
    public let portrait: RGBAImage
    public let landmarks: FaceLandmarks
    let skin: RGB, lip: RGB
    public init(portrait: RGBAImage, landmarks: FaceLandmarks) {
        self.portrait = portrait; self.landmarks = landmarks
        func sample(_ p: Point2) -> RGB {
            let x = min(max(Int(p.x), 0), portrait.width - 1), y = min(max(Int(p.y), 0), portrait.height - 1)
            let px = portrait.pixel(x, y); return RGB(px.0, px.1, px.2)
        }
        let fb = landmarks.faceBox
        // Skin: cheek samples; lip: outer-lip midpoints.
        let cheeks = [Point2(fb[0] + fb[2] * 0.25, fb[1] + fb[3] * 0.55), Point2(fb[0] + fb[2] * 0.75, fb[1] + fb[3] * 0.55)]
        let cs = cheeks.map(sample)
        skin = RGB((cs[0].r + cs[1].r) / 2, (cs[0].g + cs[1].g) / 2, (cs[0].b + cs[1].b) / 2)
        let lc = landmarks.outerLips.map(sample)
        lip = RGB(lc.map(\.r).reduce(0, +) / Float(max(1, lc.count)), lc.map(\.g).reduce(0, +) / Float(max(1, lc.count)), lc.map(\.b).reduce(0, +) / Float(max(1, lc.count)))
    }

    public struct Frame: Sendable { public var mouth: MouthPose; public var blink: Double; public var nod: Double; public var t: Double; public var emotion: Emotion
        public init(mouth: MouthPose, blink: Double, nod: Double, t: Double, emotion: Emotion = .neutral) { self.mouth = mouth; self.blink = blink; self.nod = nod; self.t = t; self.emotion = emotion }
    }

    /// Displacement (dx, dy) applied at destination point p (inverse map: source = p - d).
    func displacement(_ p: Point2, _ f: Frame) -> (Double, Double) {
        let L = landmarks, fh = L.faceHeight, mc = L.mouthCenter, mw = max(1, L.mouthWidth)
        let open = f.mouth.open * fh * 0.075
        let widthDelta = (f.mouth.width - 0.5) * mw * 0.28 - f.mouth.round * mw * 0.12
        let smile = f.emotion.face.smile * fh * 0.012
        var dx = 0.0, dy = 0.0
        // Jaw + lower lip drop: points below the mouth centre within the lower face move down, falling off smoothly.
        let below = p.y - mc.y
        if below > -mw * 0.12 {
            let horiz = exp(-pow((p.x - mc.x) / (mw * 0.95), 2))
            let vert = below < mw * 0.12 ? (below + mw * 0.12) / (mw * 0.24) : exp(-pow((below - mw * 0.12) / (fh * 0.42), 2))
            let chinFade = p.y > (L.faceContour.map(\.y).max() ?? (mc.y + fh * 0.3)) + fh * 0.04 ? 0.0 : 1.0
            dy += open * horiz * min(1, vert) * (chinFade == 0 ? exp(-pow((p.y - mc.y) / (fh * 0.25), 2)) : 1)
        }
        // Upper lip lift (small).
        if below < 0 { dy -= open * 0.18 * exp(-pow((p.x - mc.x) / (mw * 0.7), 2)) * exp(-pow(below / (mw * 0.2), 2)) }
        // Mouth corners in/out and smile lift.
        let side = (p.x - mc.x) / (mw / 2)
        let cornerW = exp(-pow((abs(p.x - mc.x) - mw / 2) / (mw * 0.3), 2)) * exp(-pow((p.y - mc.y) / (mw * 0.25), 2))
        dx += widthDelta / 2 * (side >= 0 ? 1 : -1) * cornerW
        dy -= smile * cornerW
        // Head nod + idle drift: whole head region moves, fading toward the neck/background.
        let fb = L.faceBox, hc = Point2(fb[0] + fb[2] / 2, fb[1] + fb[3] / 2)
        let headW = exp(-(pow((p.x - hc.x) / (fb[2] * 0.85), 2) + pow((p.y - hc.y) / (fb[3] * 0.95), 2)))
        dy += (f.nod * fh * 0.02 + sin(f.t * 0.8) * fh * 0.004) * headW
        dx += sin(f.t * 0.53 + 1) * fh * 0.005 * headW
        return (dx, dy)
    }

    public func render(_ f: Frame) -> RGBAImage {
        var out = portrait
        let L = landmarks, fb = L.faceBox
        // Warp only within the expanded head region.
        let x0 = max(0, Int(fb[0] - fb[2] * 0.6)), x1 = min(portrait.width - 1, Int(fb[0] + fb[2] * 1.6))
        let y0 = max(0, Int(fb[1] - fb[3] * 0.6)), y1 = min(portrait.height - 1, Int(fb[1] + fb[3] * 1.7))
        if x0 < x1 && y0 < y1 {
            for y in y0...y1 {
                for x in x0...x1 {
                    let d = displacement(Point2(Double(x), Double(y)), f)
                    if abs(d.0) < 0.05 && abs(d.1) < 0.05 { continue }
                    let s = bilinear(Double(x) - d.0, Double(y) - d.1)
                    let i = out.index(x, y); out.pixels[i] = s.0; out.pixels[i + 1] = s.1; out.pixels[i + 2] = s.2
                }
            }
        }
        var cv = Canvas(image: out)
        // Mouth interior between the displaced inner lips.
        if f.mouth.open > 0.04 {
            let inner = L.innerLips.map { p -> Point2 in let d = displacement(p, f); return Point2(p.x + d.0, p.y + d.1) }
            let mc = FaceLandmarks.centroid(inner)
            let gap = f.mouth.open * L.faceHeight * 0.075
            // Build an opening polygon: upper inner lip stays, lower follows the jaw.
            let upper = inner.filter { $0.y <= mc.y }.sorted { $0.x < $1.x }, lower = inner.filter { $0.y > mc.y }.sorted { $0.x > $1.x }
            var poly = upper + lower
            if poly.count < 4 {
                let w = L.mouthWidth * 0.4 * (0.6 + f.mouth.width * 0.6)
                poly = Canvas.ellipse(mc.x, mc.y + gap * 0.1, w, max(1, gap * 0.55), segments: 24)
            }
            let dark = lip.scaled(0.22).mix(RGB(0.08, 0.02, 0.03), 0.6)
            cv.fill(poly, dark, alpha: 0.96)
            if f.mouth.teeth || f.mouth.open > 0.25 {
                let ux = poly.map(\.x), uy = poly.map(\.y)
                let top = uy.min() ?? mc.y, left = ux.min() ?? mc.x, right = ux.max() ?? mc.x
                let tw = (right - left) * 0.72, th = max(1, min(gap * 0.38, L.faceHeight * 0.022))
                cv.fill(Canvas.roundedRect((left + right) / 2 - tw / 2, top + 0.5, tw, th, th * 0.4), RGB(0.86, 0.84, 0.78).mix(skin, 0.08), alpha: 0.9)
            }
            // Soft tongue hint for wide-open vowels.
            if f.mouth.open > 0.55 {
                cv.fill(Canvas.ellipse(mc.x, (poly.map(\.y).max() ?? mc.y) - gap * 0.18, L.mouthWidth * 0.18, gap * 0.16), RGB(0.55, 0.22, 0.24), alpha: 0.6)
            }
        }
        // Blinks: cover the eye with skin sampled just above it, then add a lash line.
        if f.blink > 0.05 {
            for eye in [L.leftEye, L.rightEye] where eye.count >= 4 {
                let c = FaceLandmarks.centroid(eye)
                let w = (eye.map(\.x).max()! - eye.map(\.x).min()!) * 0.62, h = (eye.map(\.y).max()! - eye.map(\.y).min()!) * 0.75 + 1
                let lid = sampleRGB(c.x, c.y - h * 1.6)
                let closedH = h * f.blink
                cv.fill(Canvas.ellipse(c.x, c.y - h + closedH * 0.9, w * 1.08, closedH + 0.5, segments: 28), lid, alpha: Float(min(1, f.blink * 1.15)))
                if f.blink > 0.6 { cv.line(Point2(c.x - w, c.y + h * 0.15), Point2(c.x + w, c.y + h * 0.15), width: max(1, h * 0.18), RGB(0.08, 0.06, 0.06), alpha: 0.75) }
            }
        }
        return cv.image
    }

    func sampleRGB(_ x: Double, _ y: Double) -> RGB { let s = bilinear(x, y); return RGB(s.0, s.1, s.2) }

    func bilinear(_ x: Double, _ y: Double) -> (Float, Float, Float) {
        let W = portrait.width, H = portrait.height
        let fx = min(max(x, 0), Double(W - 1)), fy = min(max(y, 0), Double(H - 1))
        let xa = Int(fx), ya = Int(fy), xb = min(xa + 1, W - 1), yb = min(ya + 1, H - 1)
        let tx = Float(fx - Double(xa)), ty = Float(fy - Double(ya))
        let p = portrait.pixels
        func ch(_ c: Int) -> Float {
            let a = p[portrait.index(xa, ya) + c] + (p[portrait.index(xb, ya) + c] - p[portrait.index(xa, ya) + c]) * tx
            let b = p[portrait.index(xa, yb) + c] + (p[portrait.index(xb, yb) + c] - p[portrait.index(xa, yb) + c]) * tx
            return a + (b - a) * ty
        }
        return (ch(0), ch(1), ch(2))
    }

    /// Renders a full dialogue line to frames with lip-sync from the audio, blinks and word-onset nods.
    public func render(text: String, audio: AudioClip, fps: Double = 24, emotion: Emotion = .neutral, seed: UInt64 = 1, tail: Double = 0.6,
                       sink: FrameSink, shouldStop: () -> Bool = { false }, progress: (Double) -> Void = { _ in }) throws -> URL {
        let track = LipSyncTrack.build(text: text, audio: audio)
        let dur = audio.duration + tail
        let blinks = BlinkSchedule(duration: dur + 1, seed: seed)
        let n = Int((dur * fps).rounded(.up))
        for i in 0..<n {
            if shouldStop() { break }
            let t = Double(i) / fps
            var nod = 0.0
            if let on = track.wordOnsets.last(where: { $0 <= t }), t - on < 0.25 { nod = sin((t - on) / 0.25 * .pi) * 0.5 }
            let frame = render(Frame(mouth: t < audio.duration ? track.pose(at: t) : .rest, blink: blinks.closure(at: t), nod: nod, t: t, emotion: emotion))
            try sink.append(frame, index: i)
            progress(Double(i + 1) / Double(n))
        }
        return try sink.finish(audio: audio)
    }
}

public extension AudioClip {
    /// 16-bit PCM mono WAV.
    func wavData() -> Data { Synthesizer.wav(left: samples, right: nil, sampleRate: sampleRate) }
}

/// Screens actor prompts: digital actors must be original or a consenting person. Prompts asking to resemble a
/// named/real person are refused. (Wording-based: it cannot recognise every real name, so consent records stay required
/// for any photo-based double.)
public enum LikenessGuard {
    static let phrases = ["look like", "looks like", "lookalike", "look-alike", "resembling", "resembles", "doppelganger", "deepfake", "as played by",
                          "same face as", "identical to", "clone of", "twin of", "the actress from", "the actor from", "celebrity"]
    public static func check(_ prompt: String) -> String? {
        let t = prompt.lowercased()
        if let p = phrases.first(where: { t.contains($0) }) {
            return "Digital actors must be original people. The prompt asks to resemble someone (\"\(p)\"); describe an original look instead, or use a consenting person's own photos via the Actor Network."
        }
        return nil
    }
}

/// Builds a photoreal portrait prompt for an original digital actor from casting fields.
public enum PortraitPrompt {
    public static func make(age: String, gender: String, look: String, wardrobe: String, setting: String, mood: Emotion = .neutral) -> (prompt: String, negative: String) {
        let expr: String = {
            switch mood {
            case .happy: return "warm genuine smile"; case .sad: return "melancholy expression, glassy eyes"; case .angry: return "intense stern expression"
            case .tender: return "soft affectionate expression"; case .nervous: return "uncertain anxious expression"; case .determined: return "resolute focused expression"
            case .surprised: return "surprised expression"; case .neutral: return "calm neutral expression, mouth closed"
            }
        }()
        let p = "cinematic film still, close-up portrait of an original \(age) \(gender), \(look), \(wardrobe), \(expr), facing camera, \(setting) in soft focus background, "
            + "shallow depth of field, 85mm lens, natural skin texture, film grain, professional color grading, photorealistic"
        let n = "cartoon, illustration, anime, 3d render, painting, deformed face, extra fingers, blurry face, text, watermark, logo, open mouth, teeth showing, sunglasses, hands on face"
        return (p, n)
    }
}
