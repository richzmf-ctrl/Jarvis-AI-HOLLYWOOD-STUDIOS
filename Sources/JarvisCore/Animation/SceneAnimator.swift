import Foundation

public enum SetStyle: String, Codable, CaseIterable, Sendable { case studio, poolDeck, snowyCampus, dormRoom, livingRoom, forest, cityNight, northPole, stage }

public struct Move: Codable, Equatable, Sendable {
    public var start: Double, end: Double, fromX: Double, toX: Double, pose: BodyPose
    public init(start: Double, end: Double, fromX: Double, toX: Double, pose: BodyPose = .walk) { self.start = start; self.end = end; self.fromX = fromX; self.toX = toX; self.pose = pose }
}

public struct PerformerSpec: Sendable {
    public var appearance: ActorAppearance
    public var x: Double                 // 0…1 of frame width (world)
    public var heightFraction: Double    // of frame height
    public var facing: Double
    public var basePose: BodyPose
    public var moves: [Move]
    public var seed: UInt64
    public var heldEmotion: Emotion?     // expression held when the scene has no dialogue (stills, promo photos)
    public init(appearance: ActorAppearance, x: Double, heightFraction: Double = 0.78, facing: Double = 0, basePose: BodyPose = .stand, moves: [Move] = [], seed: UInt64 = 1, heldEmotion: Emotion? = nil) {
        self.heldEmotion = heldEmotion; self.appearance = appearance; self.x = x; self.heightFraction = heightFraction; self.facing = facing; self.basePose = basePose; self.moves = moves; self.seed = seed
    }
}

public struct DialogueLineSpec: Sendable {
    public var performer: Int
    public var text: String
    public var audio: AudioClip
    public var start: Double
    public var emotion: Emotion
    public init(performer: Int, text: String, audio: AudioClip, start: Double, emotion: Emotion = .neutral) {
        self.performer = performer; self.text = text; self.audio = audio; self.start = start; self.emotion = emotion
    }
}

public struct AnimatedSceneSpec: Sendable {
    public var width: Int, height: Int, fps: Double
    public var set: SetStyle
    public var plate: RGBAImage?                 // a photographed/generated background replaces the procedural set
    public var light: RGB
    public var snow: Bool
    public var performers: [PerformerSpec]
    public var lines: [DialogueLineSpec]
    public var tail: Double
    public var autoCamera: Bool
    public var foregroundOcclusion: Bool         // e.g. pool railing / counter in front of the actors
    public var title: String?
    public init(width: Int = 1280, height: Int = 720, fps: Double = 24, set: SetStyle = .studio, plate: RGBAImage? = nil, light: RGB = RGB(1, 1, 1),
                snow: Bool = false, performers: [PerformerSpec], lines: [DialogueLineSpec], tail: Double = 1.0, autoCamera: Bool = true,
                foregroundOcclusion: Bool = false, title: String? = nil) {
        self.width = width; self.height = height; self.fps = fps; self.set = set; self.plate = plate; self.light = light; self.snow = snow
        self.performers = performers; self.lines = lines; self.tail = tail; self.autoCamera = autoCamera; self.foregroundOcclusion = foregroundOcclusion; self.title = title
    }
    public var duration: Double {
        max((lines.map { $0.start + $0.audio.duration }.max() ?? 0), performers.flatMap { $0.moves.map(\.end) }.max() ?? 0) + tail
    }
}

/// Receives rendered frames. The iPhone writes them with AVAssetWriter; the companion pipes them to ffmpeg.
public protocol FrameSink: AnyObject {
    func append(_ frame: RGBAImage, index: Int) throws
    func finish(audio: AudioClip?) throws -> URL
}

public struct CameraShot: Equatable, Sendable { public var zoom: Double; public var centerX: Double; public var centerY: Double }

/// Renders stylised digital performers with lip-sync, blinks, head motion, gestures, blocking, camera coverage,
/// set lighting, contact shadows and foreground occlusion.
public final class SceneAnimator {
    public let spec: AnimatedSceneSpec
    let tracks: [LipSyncTrack]
    let blinks: [BlinkSchedule]
    public init(_ spec: AnimatedSceneSpec) {
        self.spec = spec
        tracks = spec.lines.map { LipSyncTrack.build(text: $0.text, audio: $0.audio) }
        blinks = spec.performers.map { BlinkSchedule(duration: spec.duration + 1, seed: $0.seed) }
    }
    public var frameCount: Int { Int((spec.duration * spec.fps).rounded(.up)) }

    /// Index of the line being spoken at time t.
    public func activeLine(at t: Double) -> Int? { spec.lines.indices.last { t >= spec.lines[$0].start && t < spec.lines[$0].start + spec.lines[$0].audio.duration } }

    /// Mouth openness of a performer at time t (used by tests to verify sync).
    public func mouthOpen(performer p: Int, at t: Double) -> Double { state(performer: p, at: t).mouth.open }

    public func shot(at t: Double) -> CameraShot {
        guard spec.autoCamera, spec.performers.count > 1 else { return CameraShot(zoom: 1 + 0.03 * t / max(1, spec.duration), centerX: 0.5, centerY: 0.5) }
        // Coverage: establishing two-shot for the first line, then alternate singles on the speaker with a two-shot every third line.
        let li = spec.lines.indices.last { t >= spec.lines[$0].start - 0.15 } ?? 0
        if li == 0 || li % 3 == 2 { return CameraShot(zoom: 1.0 + 0.04 * (t - (spec.lines[safe: li]?.start ?? 0)) / 6, centerX: 0.5, centerY: 0.5) }
        let p = spec.performers[spec.lines[li].performer]
        let x = position(p, t).x
        return CameraShot(zoom: 1.75, centerX: x, centerY: 1 - p.heightFraction * 0.82 - 0.1)
    }

    func position(_ p: PerformerSpec, _ t: Double) -> (x: Double, pose: BodyPose, facing: Double) {
        for m in p.moves where t >= m.start && t <= m.end {
            let f = (t - m.start) / max(0.001, m.end - m.start)
            return (m.fromX + (m.toX - m.fromX) * f, m.pose, m.toX >= m.fromX ? 1 : -1)
        }
        let done = p.moves.filter { $0.end < t }.max { $0.end < $1.end }
        return (done?.toX ?? p.x, done.map { $0.pose == .walk || $0.pose == .run ? p.basePose : $0.pose } ?? p.basePose, p.facing)
    }

    public func state(performer i: Int, at t: Double) -> RigState {
        let p = spec.performers[i]
        var s = RigState()
        let pos = position(p, t)
        s.pose = pos.pose; s.facing = pos.facing; s.light = spec.light
        s.phase = pos.pose == .walk ? t * 2 * .pi * 0.9 : (pos.pose == .run ? t * 2 * .pi * 1.5 : t * 2 * .pi * 0.25)
        s.blink = blinks[i].closure(at: t)
        let speaking = activeLine(at: t).flatMap { spec.lines[$0].performer == i ? $0 : nil }
        // Head motion: slow drift plus nods on word onsets while speaking.
        let seed = Double(p.seed % 97)
        s.headTilt = 0.025 * sin(t * 0.7 + seed) + 0.015 * sin(t * 1.9 + seed * 2)
        if let li = speaking {
            let line = spec.lines[li], lt = t - line.start
            s.mouth = tracks[li].pose(at: lt)
            s.emotion = line.emotion
            if let on = tracks[li].wordOnsets.last(where: { $0 <= lt }), lt - on < 0.25 { s.headNod = sin((lt - on) / 0.25 * .pi) * 0.5 }
            s.gesture = tracks[li].analysis.level(at: lt)
            if s.pose == .stand { s.pose = .talk }
            s.gaze = 0
        } else {
            // Listening: look toward the current speaker, react with the speaker's emotion softened.
            if let li = activeLine(at: t) {
                let sp = spec.lines[li].performer
                s.gaze = spec.performers[sp].x > pos.x ? 0.8 : -0.8
                s.emotion = spec.lines[li].emotion == .angry ? .nervous : (spec.lines[li].emotion == .happy ? .happy : .neutral)
                if Int(t * 2) % 5 == 0 { s.headNod = 0.25 * sin(t * 6) }
            } else if let prev = spec.lines.last(where: { $0.start <= t }) {
                s.emotion = prev.performer == i ? prev.emotion : .neutral
            } else if let held = p.heldEmotion { s.emotion = held }
        }
        if pos.pose == .walk || pos.pose == .run { s.facing = pos.facing } else if s.facing == 0, spec.performers.count > 1 {
            let others = spec.performers.indices.filter { $0 != i }.map { spec.performers[$0].x }
            let avg = others.reduce(0, +) / Double(others.count)
            s.facing = avg > pos.x ? 0.6 : -0.6
        }
        return s
    }

    public func renderFrame(_ index: Int) -> RGBAImage {
        let t = Double(index) / spec.fps
        let W = Double(spec.width), H = Double(spec.height)
        let cam = shot(at: t)
        var cv = Canvas(width: spec.width, height: spec.height, fill: RGB(0, 0, 0))
        // Camera transform: zoom about the shot centre, clamped so the frame stays inside the set.
        let z = cam.zoom
        let cx = min(max(cam.centerX * W, W / (2 * z)), W - W / (2 * z)), cy = min(max(cam.centerY * H, H / (2 * z)), H - H / (2 * z))
        let camT = Affine().translated(W / 2, H / 2).scaled(z, z).translated(-cx, -cy)
        cv.transform = camT
        drawSet(&cv, t: t, W: W, H: H, camera: (z, cx, cy))
        let ground = H * 0.93
        let order = spec.performers.indices.sorted { spec.performers[$0].heightFraction < spec.performers[$1].heightFraction }
        for i in order {
            let p = spec.performers[i]
            let s = state(performer: i, at: t)
            let x = position(p, t).x * W
            let hpx = p.heightFraction * H
            // Contact shadow
            cv.fill(Canvas.ellipse(x + 0.02 * hpx, ground + 0.004 * H, 0.13 * hpx * p.appearance.build, 0.022 * hpx), RGB(0, 0, 0), alpha: 0.32)
            ActorRig.draw(p.appearance, state: s, x: x, ground: ground, height: hpx, on: &cv)
        }
        if spec.foregroundOcclusion { drawForeground(&cv, W: W, H: H) }
        cv.transform = Affine()
        if spec.snow { cv.image = Compositor.snow(cv.image, flakes: spec.width * spec.height / 1400, seed: UInt64(index / 2 + 1)) }
        if let title = spec.title, t < 3 {
            let sc = max(2, spec.width / 320)
            PixelFont.draw(title, into: &cv.image, x: (spec.width - PixelFont.width(title, scale: sc)) / 2, y: spec.height / 12, scale: sc, color: RGB(1, 1, 1))
        }
        return cv.image
    }

    func drawSet(_ cv: inout Canvas, t: Double, W: Double, H: Double, camera: (Double, Double, Double)) {
        if let plate = spec.plate {
            // Sample the plate through the camera (inverse transform), so the plate zooms with the shot.
            let (z, cx, cy) = camera
            for y in 0..<spec.height { for x in 0..<spec.width {
                let wx = (Double(x) - W / 2) / z + cx, wy = (Double(y) - H / 2) / z + cy
                let px = min(plate.width - 1, max(0, Int(wx / W * Double(plate.width)))), py = min(plate.height - 1, max(0, Int(wy / H * Double(plate.height))))
                let s = plate.index(px, py), d = cv.image.index(x, y)
                cv.image.pixels[d] = plate.pixels[s]; cv.image.pixels[d + 1] = plate.pixels[s + 1]; cv.image.pixels[d + 2] = plate.pixels[s + 2]
            } }
            return
        }
        let L = spec.light
        func band(_ y0: Double, _ y1: Double, _ c: RGB) { cv.rect(-W, y0, W * 3, y1 - y0, c.tinted(L)) }
        switch spec.set {
        case .studio, .stage:
            band(0, H * 0.75, RGB(0.10, 0.12, 0.18)); band(H * 0.75, H, RGB(0.18, 0.16, 0.15))
            cv.fill(Canvas.ellipse(W * 0.5, H * 0.45, W * 0.35, H * 0.4), RGB(0.25, 0.28, 0.38), alpha: 0.5)
        case .poolDeck:
            band(0, H * 0.55, RGB(0.78, 0.82, 0.86)); band(H * 0.55, H * 0.8, RGB(0.10, 0.45, 0.70)); band(H * 0.8, H, RGB(0.82, 0.84, 0.86))
            for k in 0..<12 { cv.rect(W * Double(k) / 12, 0, 3, H * 0.55, RGB(0.7, 0.74, 0.78).tinted(L)) }
            for lane in 1..<4 { let y = H * (0.55 + 0.0625 * Double(lane)); for b in 0..<40 {
                cv.ellipse(W * Double(b) / 40 + sin(t * 2 + Double(lane)) * 3, y, W / 120, H / 160, (b % 2 == 0 ? RGB(0.9, 0.2, 0.2) : RGB(0.95, 0.95, 0.95)).tinted(L)) } }
            for k in 0..<8 { let yy = H * 0.57 + Double(k) * H * 0.028; cv.rect(-W, yy + sin(t * 1.5 + Double(k)) * 2, W * 3, 2, RGB(0.6, 0.85, 1).tinted(L), alpha: 0.35) }
        case .snowyCampus, .northPole:
            band(0, H * 0.7, RGB(0.05, 0.07, 0.16)); band(H * 0.7, H, RGB(0.88, 0.9, 0.95))
            for b in 0..<6 {
                let bx = W * (Double(b) / 6) - W * 0.05, bh = H * (0.25 + 0.08 * Double((b * 7) % 3))
                cv.rect(bx, H * 0.7 - bh, W * 0.15, bh, RGB(0.12, 0.12, 0.18).tinted(L))
                for wy in 0..<3 { for wx in 0..<3 where (b + wx + wy) % 3 != 0 { cv.rect(bx + W * 0.02 + Double(wx) * W * 0.04, H * 0.7 - bh + H * 0.04 + Double(wy) * H * 0.06, W * 0.02, H * 0.03, RGB(1, 0.85, 0.5)) } }
            }
            if spec.set == .northPole { cv.fill([Point2(W * 0.8, H * 0.7), Point2(W * 0.86, H * 0.3), Point2(W * 0.92, H * 0.7)], RGB(0.1, 0.4, 0.2).tinted(L)) }
            for k in 0..<30 { let lx = W * Double(k) / 30; cv.ellipse(lx, H * 0.12 + sin(Double(k)) * 8, 4, 4, [RGB(1, 0.2, 0.2), RGB(0.2, 1, 0.3), RGB(1, 0.85, 0.2), RGB(0.3, 0.6, 1)][k % 4], alpha: 0.6 + 0.4 * Float(sin(t * 3 + Double(k)) * 0.5 + 0.5)) }
        case .dormRoom, .livingRoom:
            band(0, H * 0.72, spec.set == .dormRoom ? RGB(0.55, 0.50, 0.62) : RGB(0.72, 0.62, 0.50)); band(H * 0.72, H, RGB(0.42, 0.30, 0.22))
            cv.rect(W * 0.06, H * 0.18, W * 0.2, H * 0.28, RGB(0.15, 0.2, 0.35).tinted(L)); cv.rect(W * 0.07, H * 0.19, W * 0.18, H * 0.26, RGB(0.05, 0.08, 0.2).tinted(L))
            cv.fill(Canvas.roundedRect(W * 0.62, H * 0.55, W * 0.32, H * 0.2, 12), RGB(0.35, 0.22, 0.25).tinted(L))
            for k in 0..<18 { cv.ellipse(W * (0.3 + Double(k) * 0.035), H * 0.1 + sin(Double(k) * 0.9) * 10, 3, 3, RGB(1, 0.9, 0.6)) }
        case .forest:
            band(0, H * 0.75, RGB(0.35, 0.55, 0.65)); band(H * 0.75, H, RGB(0.18, 0.30, 0.14))
            for k in 0..<9 { let tx = W * Double(k) / 8; cv.rect(tx - 8, H * 0.4, 16, H * 0.36, RGB(0.3, 0.2, 0.12).tinted(L))
                cv.fill([Point2(tx - W * 0.07, H * 0.5), Point2(tx, H * 0.08), Point2(tx + W * 0.07, H * 0.5)], RGB(0.1, 0.32, 0.16).tinted(L)) }
        case .cityNight:
            band(0, H * 0.75, RGB(0.04, 0.04, 0.10)); band(H * 0.75, H, RGB(0.15, 0.15, 0.17))
            for b in 0..<10 { let bh = H * (0.2 + 0.05 * Double((b * 5) % 7)); cv.rect(W * Double(b) / 10, H * 0.75 - bh, W * 0.09, bh, RGB(0.1, 0.1, 0.16).tinted(L)) }
        }
    }

    func drawForeground(_ cv: inout Canvas, W: Double, H: Double) {
        switch spec.set {
        case .poolDeck: cv.rect(-W, H * 0.86, W * 3, 6, RGB(0.75, 0.78, 0.8).tinted(spec.light)); for k in 0..<14 { cv.rect(W * Double(k) / 13, H * 0.86, 5, H * 0.14, RGB(0.7, 0.72, 0.75).tinted(spec.light)) }
        case .livingRoom, .dormRoom: cv.fill(Canvas.roundedRect(W * 0.3, H * 0.9, W * 0.4, H * 0.12, 10), RGB(0.3, 0.2, 0.14).tinted(spec.light))
        default: cv.rect(-W, H * 0.95, W * 3, H * 0.05, RGB(0.1, 0.1, 0.12).tinted(spec.light))
        }
    }

    /// All dialogue mixed onto one mono track at 48 kHz, aligned to line start times.
    public func mixedAudio(sampleRate: Int = 48_000, extra: [(AudioClip, Double, Float)] = []) -> AudioClip {
        let n = Int(spec.duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        for (clip, start, gain) in spec.lines.map({ ($0.audio, $0.start, Float(1)) }) + extra {
            let c = clip.resampled(to: sampleRate), off = Int(start * Double(sampleRate))
            for i in 0..<c.samples.count where off + i < n && off + i >= 0 { out[off + i] += c.samples[i] * gain }
        }
        let peak = out.map(abs).max() ?? 0
        if peak > 0.98 { out = out.map { $0 * 0.98 / peak } }
        return AudioClip(samples: out, sampleRate: sampleRate)
    }

    /// Renders every frame into the sink and returns the finished file.
    public func render(to sink: FrameSink, music: AudioClip? = nil, musicGain: Float = 0.25, progress: ((Double) -> Void)? = nil,
                       shouldStop: () -> Bool = { false }) throws -> URL {
        let n = frameCount
        for i in 0..<n {
            if shouldStop() { throw CancellationError() }
            try sink.append(renderFrame(i), index: i)
            if i % 12 == 0 { progress?(Double(i) / Double(n)) }
        }
        let audio = mixedAudio(extra: music.map { [($0, 0, musicGain)] } ?? [])
        progress?(1)
        return try sink.finish(audio: audio)
    }
}

extension Array { subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil } }
