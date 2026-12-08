import Foundation
import AVFoundation
import CoreImage
import UIKit
import SwiftData

// MARK: - Options

enum BackdropSource: String, CaseIterable, Identifiable, Codable {
    case auto = "Automatic"
    case generatedPlate = "Generated location (image model)"
    case cgi = "CGI set (3D, SceneKit)"
    case storyboard = "Storyboard frame"
    var id: String { rawValue }
}

enum DialogueVoice: String, CaseIterable, Identifiable, Codable {
    case best = "Cloned voice (if consented)"
    case system = "iOS system voice"
    case silent = "No dialogue audio"
    var id: String { rawValue }
}

struct SFXCue: Codable, Hashable, Identifiable {
    var id = UUID()
    var effect: SoundEffects.Effect
    var at: Double
    var volume: Float = 0.9
    /// A sound designed by J.A.R.V.I.S. and synthesised from scratch (replaces `effect` when set).
    var custom: CustomSFX? = nil
    var label: String { custom.map { "\($0.name) (designed)" } ?? effect.rawValue }
}

struct FilmingOptions {
    var backdrop: BackdropSource = .auto
    var cgiSet: CGISet?            // nil → suggested from the scene
    var move: CameraMove?          // nil → suggested from the shot type
    var effects: [VFXEffect] = []
    /// Particle effects J.A.R.V.I.S. designed for this shot (colour, shape, motion…), drawn procedurally.
    var customVFX: [CustomVFX] = []
    var sfx: [SFXCue] = []
    var ambience: ProceduralAudio.Preset?
    var autoAmbience = true
    var grade = ColorGrade()
    var outputHeight = 720
    var voice: DialogueVoice = .best
    var fps: Int32 = 24            // cinema frame rate (also 20 % fewer frames to render than 30 fps)
    var aspect: AspectRatioOption = .widescreen

    /// J.A.R.V.I.S.'s suggestions from the scene and shot text (the director can change every one).
    static func suggested(for shot: Shot) -> FilmingOptions {
        var o = FilmingOptions()
        let text = VirtualProductionStudio.sceneText(shot)
        o.effects = VFXEffect.suggested(for: text)
        o.sfx = SoundEffects.suggested(for: shot.action).enumerated().map { SFXCue(effect: $0.element, at: 0.4 + Double($0.offset) * 1.1) }
        o.cgiSet = CGISet.suggested(for: text)
        o.move = CameraMove.suggested(for: shot.type)
        let lower = text.lowercased()
        if lower.contains("pool") || lower.contains("swim") { o.grade = ColorGrade.presets[1] }
        else if lower.contains("christmas") { o.grade = ColorGrade.presets[3] }
        else if lower.contains("sunset") || lower.contains("golden") { o.grade = ColorGrade.presets[2] }
        return o
    }
}

struct FilmingResult {
    let take: Take
    let url: URL
    let seconds: Double
    let notes: [String]
}

enum FilmingError: LocalizedError {
    case consent(String), noPerformer(String), render(String)
    var errorDescription: String? {
        switch self {
        case .consent(let s): return "Filming blocked: \(s)"
        case .noPerformer(let s): return "\(s) has no approved reference image or headshot yet. Generate or approve one in the Talent Agency."
        case .render(let s): return "Render failed: \(s)"
        }
    }
}

// MARK: - Stage layout

struct StageSlot {
    var centerX: Double
    var bottom: Double
    var height: Double
    var parallax: Double
    var blur: Double
    var dim: Double
    var z: Int
}

enum StagePlanner {
    static func heightFactor(_ type: ShotType) -> Double {
        switch type {
        case .establishing: return 0.32
        case .wide: return 0.58
        case .medium, .tracking, .handheld, .dolly, .staticShot, .pov: return 0.95
        case .overShoulder: return 1.05
        case .closeUp, .reaction: return 1.4
        case .extremeCloseUp: return 2.0
        }
    }

    /// Where each character stands in frame. Close-ups frame only the shot's subject (the first character).
    static func layout(count: Int, type: ShotType, canvas: CGSize) -> [StageSlot] {
        guard count > 0 else { return [] }
        let w = Double(canvas.width), h = Double(canvas.height)
        let ph = h * heightFactor(type)
        switch type {
        case .closeUp, .reaction, .extremeCloseUp:
            return [StageSlot(centerX: w * 0.5, bottom: -ph * (type == .extremeCloseUp ? 0.32 : 0.12), height: ph, parallax: 1, blur: 0, dim: 0, z: 0)]
        case .overShoulder where count >= 2:
            return [StageSlot(centerX: w * 0.62, bottom: 0, height: ph, parallax: 1, blur: 0, dim: 0, z: 0),
                    StageSlot(centerX: w * 0.14, bottom: -h * 0.3, height: ph * 1.5, parallax: 1.35, blur: h * 0.012, dim: 0.45, z: 1)]
        default:
            let n = min(count, 5)
            let ground = (type == .wide || type == .establishing) ? h * 0.1 : 0
            return (0..<n).map { i in
                let x = w * Double(i + 1) / Double(n + 1)
                let back = n > 2 && i % 2 == 1
                return StageSlot(centerX: x, bottom: ground + (back ? h * 0.03 : 0), height: ph * (back ? 0.9 : 1), parallax: back ? 0.92 : 1,
                                 blur: back ? h * 0.002 : 0, dim: back ? 0.08 : 0, z: back ? 0 : 1)
            }
        }
    }

    static func depthOfField(_ type: ShotType, height: Double) -> Double {
        switch type {
        case .extremeCloseUp: return height * 0.009
        case .closeUp, .reaction: return height * 0.007
        case .overShoulder: return height * 0.005
        case .medium, .tracking, .handheld, .dolly, .staticShot, .pov: return height * 0.0025
        case .wide, .establishing: return 0
        }
    }

    /// 2.5D camera: zoom/pan around the frame centre. Background layers use parallax < 1, foreground > 1.
    static func camera(_ move: CameraMove, p: Double, t: Double, canvas: CGSize, parallax: Double, seed: Int) -> CGAffineTransform {
        let e = p * p * (3 - 2 * p)
        let w = Double(canvas.width), h = Double(canvas.height)
        var zoom = 1.0, dx = 0.0, dy = 0.0
        switch move {
        case .still: break
        case .pushIn: zoom = 1 + 0.12 * e
        case .pullOut: zoom = 1.12 - 0.12 * e
        case .panLeft: dx = w * 0.06 * (e - 0.5)
        case .panRight: dx = -w * 0.06 * (e - 0.5)
        case .dolly: dx = -w * 0.09 * (e - 0.5)
        case .crane: dy = h * 0.08 * (1 - e) - h * 0.04; zoom = 1.04
        case .handheld:
            let o = VFXLibrary.shakeOffset(t: t * 0.35, amplitude: h * 0.008, seed: UInt64(seed))
            dx = Double(o.x); dy = Double(o.y); zoom = 1.03
        case .orbit: dx = -w * 0.1 * (e - 0.5); zoom = 1 + 0.05 * sin(e * .pi)
        }
        let z = 1 + (zoom - 1) * parallax
        return CGAffineTransform(translationX: -w / 2, y: -h / 2)
            .concatenating(CGAffineTransform(scaleX: z, y: z))
            .concatenating(CGAffineTransform(translationX: w / 2 + dx * parallax, y: h / 2 + dy * parallax))
    }
}

struct StagedPerformer {
    var slot: StageSlot
    var plate: PerformerPlate
    var castIndex: Int
    var phase: Double
}

// MARK: - Filming

/// One character on set: the name shown in the production (character name, or the actor's name in quick clips).
struct VPCastMember {
    var name: String
    var actor: DigitalActor
}

/// A line of dialogue, spoken by `speaker` (index into the cast).
struct VPLine {
    var speaker: Int
    var text: String
}

/// Everything the virtual stage needs to film one clip — a planned shot, a text prompt or an image.
struct VPRequest {
    var cast: [VPCastMember] = []
    var lines: [VPLine] = []
    var shotType: ShotType = .medium
    var minSeconds: Double = 4
    var text = ""                   // scene description: drives VFX/SFX/set/ambience suggestions
    var platePrompt: String?        // image-model prompt for the location
    var plateCacheKey: String?      // same key → same location (continuity across a scene)
    var backdropImage: CGImage?     // storyboard frame or the user's picture (image-to-video)
    var splitBackdropSubject = false
    var seed = 1
    var night = false
    var options = FilmingOptions()
}

struct VPRender {
    var url: URL
    var seconds: Double
    var notes: [String]
    var setDescription: String
    var reference: CGImage?
}

/// ZMF Virtual Production: films clips with the cast characters in them.
/// Performers come from their approved reference images (matted with on-device person segmentation), the set is a
/// generated location, the user's image, or a real-time 3D CGI set; the camera moves in 2.5D/3D, mouths move with the
/// dialogue, VFX and grading are applied per frame on the GPU, and dialogue + ambience + SFX are mixed into the clip.
/// Output is real H.264 video — honestly labelled as a rendered virtual-production clip, never as live-action footage.
@MainActor
enum VirtualProductionStudio {
    static let maxShotSeconds = 30.0
    /// Matted performers are cached, so every shot after the first one starts instantly.
    private static var plateCache: [String: PerformerPlate] = [:]

    nonisolated static func sceneText(_ shot: Shot) -> String {
        let s = shot.scene
        return [s?.heading ?? "", s?.location ?? "", s?.summary ?? "", s?.weather ?? "", s?.mood ?? "", shot.locationName, shot.action, shot.lighting]
            .joined(separator: " ")
    }

    nonisolated static func isNight(_ shot: Shot) -> Bool {
        let s = ((shot.scene?.timeOfDay ?? "") + " " + (shot.scene?.heading ?? "") + " " + shot.lighting).lowercased()
        return s.contains("night") || s.contains("evening") || s.contains("dusk")
    }

    /// Characters in the shot, by CHARACTER name (the billing rule), with the actor who plays each.
    nonisolated static func cast(of shot: Shot, in p: Production) -> [(name: String, actor: DigitalActor)] {
        shot.actorNames.compactMap { n in
            let key = n.uppercased()
            guard let actor = p.characters.first(where: { $0.name.uppercased() == key })?.actor else { return nil }
            return (key, actor)
        }
    }

    nonisolated static func blockers(for shot: Shot, in p: Production) -> [String] {
        blockers(cast(of: shot, in: p).map { VPCastMember(name: $0.name, actor: $0.actor) })
    }

    nonisolated static func blockers(_ cast: [VPCastMember]) -> [String] {
        cast.compactMap { c in
            let d = ConsentGuard.check(c.actor, for: .likeness)
            return d.allowed ? nil : "\(c.name): \(d.reason)"
        }
    }

    // MARK: Shots

    static func film(shot: Shot, production p: Production, options: FilmingOptions, jarvis: JarvisDirector, context: ModelContext,
                     progress: @escaping (Double, String) -> Void = { _, _ in }) async throws -> FilmingResult {
        var req = VPRequest()
        req.cast = cast(of: shot, in: p).map { VPCastMember(name: $0.name, actor: $0.actor) }
        if !shot.dialogue.isEmpty, !req.cast.isEmpty { req.lines = [VPLine(speaker: 0, text: shot.dialogue)] }
        req.shotType = shot.type
        req.minSeconds = shot.intendedSeconds
        req.text = sceneText(shot)
        req.platePrompt = PromptBuilder.locationPlate(scene: shot.scene, shot: shot)
        let wide = shot.type == .establishing || shot.type == .wide
        req.plateCacheKey = "\(p.title)|\(shot.scene?.heading ?? shot.locationName)|\(shot.scene?.timeOfDay ?? "")|\(wide ? "wide" : "mid")"
        if options.backdrop == .storyboard { req.backdropImage = MediaStore.image(shot.storyboardFile)?.cgImage }
        req.seed = shot.seed
        req.night = isNight(shot)
        req.options = options
        req.options.aspect = p.aspect
        let r = try await render(req, jarvis: jarvis, context: context, progress: progress)

        let take = Take(number: (shot.takes.map(\.number).max() ?? 0) + 1, mediaFile: MediaStore.relative(r.url), kind: .virtualProduction)
        take.shot = shot
        take.outPoint = r.seconds
        take.directorNote = "Virtual production render (\(r.setDescription)). " + r.notes.joined(separator: " ")
        context.insert(take)
        if shot.approvedTake == nil { shot.status = ShotStatus.rendered.rawValue }
        try? context.save()
        // Identity measurement runs after the take is ready — it never delays filming.
        let url = r.url, ref = r.reference
        Task {
            var q = await QualityAnalyzer.analyze(videoURL: url, reference: ref)
            q.notes.append("Virtual production render — not live-action footage.")
            take.quality = q
            try? context.save()
        }
        progress(1, "Filmed \(shot.code)")
        return FilmingResult(take: take, url: r.url, seconds: r.seconds, notes: [r.setDescription] + r.notes)
    }

    /// Films every shot of a scene in order. Stops at the first consent blocker.
    static func filmScene(_ scene: SceneItem, production p: Production, base: FilmingOptions? = nil, onlyUnfilmed: Bool = true,
                          jarvis: JarvisDirector, context: ModelContext, progress: @escaping (Double, String) -> Void = { _, _ in }) async throws -> [FilmingResult] {
        let shots = scene.sortedShots.filter { !onlyUnfilmed || $0.takes.allSatisfy { !$0.kind.coversShot } }
        var results: [FilmingResult] = []
        for (i, shot) in shots.enumerated() {
            try Task.checkCancellation()
            var o = FilmingOptions.designed(for: shot)
            if let base {
                if base.backdrop != .auto { o.backdrop = base.backdrop }
                o.outputHeight = base.outputHeight; o.voice = base.voice; o.fps = base.fps
                if base.cgiSet != nil { o.cgiSet = base.cgiSet }
                if !base.effects.isEmpty { o.effects = base.effects }
            }
            let r = try await film(shot: shot, production: p, options: o, jarvis: jarvis, context: context) { f, s in
                progress((Double(i) + f) / Double(max(1, shots.count)), "\(shot.code): \(s)")
            }
            results.append(r)
        }
        return results
    }

    // MARK: The virtual stage

    static func render(_ req: VPRequest, jarvis: JarvisDirector, context: ModelContext,
                       progress: @escaping (Double, String) -> Void = { _, _ in }) async throws -> VPRender {
        var notes: [String] = []
        let blocked = blockers(req.cast)
        guard blocked.isEmpty else { throw FilmingError.consent(blocked.joined(separator: "; ")) }
        let options = req.options
        let text = req.text
        let night = req.night
        let size = req.options.aspect.renderSize(height: options.outputHeight)
        let rect = CGRect(origin: .zero, size: size)

        // 1 · Performers (matted once, then cached).
        progress(0.04, "Bringing the cast to set")
        var plates: [PerformerPlate] = []
        var firstReference: CGImage?
        for member in req.cast {
            var cg = QualityAnalyzer.referenceImage(for: member.actor)
            if cg == nil, jarvis.models.diffusionModel != nil {
                progress(0.06, "Generating \(member.name)'s headshot")
                _ = await jarvis.generateHeadshots(for: [member.actor], context: context)
                cg = QualityAnalyzer.referenceImage(for: member.actor)
            }
            guard let source = cg else { throw FilmingError.noPerformer(member.name) }
            if firstReference == nil { firstReference = source }
            let key = "\(member.actor.uid)|\(member.actor.headshotFile ?? "")|\(member.actor.references.count)|\(source.width)x\(source.height)"
            let plate: PerformerPlate
            if let cached = plateCache[key] {
                plate = cached
            } else {
                plate = await Task.detached(priority: .userInitiated) { PerformerCutout.make(from: source) }.value
                plateCache[key] = plate
                if plateCache.count > 40 { plateCache.removeAll() }
            }
            if plate.mouth == nil { notes.append("\(member.name): no face landmarks found — no mouth animation.") }
            plates.append(plate)
        }

        // 2 · Set.
        var source = options.backdrop
        if source == .auto { source = req.backdropImage != nil ? .storyboard : (jarvis.models.diffusionModel != nil ? .generatedPlate : .cgi) }
        var still: CIImage?
        if source == .storyboard {
            if let img = req.backdropImage { still = CIImage(cgImage: img) } else { source = .generatedPlate }
        }
        if source == .generatedPlate {
            progress(0.12, "Building the location (image model)")
            if let prompt = req.platePrompt,
               let img = await locationPlate(prompt: prompt, cacheKey: req.plateCacheKey ?? prompt, seed: req.seed, jarvis: jarvis, context: context)?.cgImage {
                still = CIImage(cgImage: img)
            } else {
                source = .cgi
                notes.append("No image model available — built a 3D CGI set instead.")
            }
        }
        let set = options.cgiSet ?? CGISet.suggested(for: text)
        var cgi: CGISetBuilder.FrameRenderer?
        if source == .cgi {
            progress(0.15, "Building CGI set: \(set.rawValue)")
            cgi = CGISetBuilder.FrameRenderer(scene: CGISetBuilder.build(set, seed: req.seed, night: night))
            if cgi == nil { throw FilmingError.render("GPU (Metal) rendering is not available on this device.") }
        }

        // 3 · Dialogue (each line in its speaker's voice, one after another).
        let fps = Int(options.fps)
        struct TimedLine { var speaker: Int; var url: URL; var start: Double; var envelope: [Float] }
        var timed: [TimedLine] = []
        var cursor = 0.35
        if options.voice != .silent {
            for (n, line) in req.lines.enumerated() where req.cast.indices.contains(line.speaker) && !line.text.isEmpty {
                let member = req.cast[line.speaker]
                let consent = ConsentGuard.check(member.actor, for: .voice)
                guard consent.allowed else { notes.append("\(member.name)'s line skipped — \(consent.reason)"); continue }
                progress(0.18 + 0.06 * Double(n) / Double(max(1, req.lines.count)), "Recording \(member.name)'s line")
                var url: URL?
                if options.voice == .best, jarvis.models.voiceCloneModel != nil {
                    do { url = try await VoiceDirector.render(line.text, actor: member.actor, registry: jarvis.models).url }
                    catch { notes.append("\(member.name): cloned voice unavailable (\(error.localizedDescription)).") }
                }
                if url == nil { url = try? await TableReadPerformer().renderToFile(line.text, actor: member.actor) }
                guard let u = url else { continue }
                let env = AudioEnvelope.perFrame(url: u, fps: fps)
                timed.append(TimedLine(speaker: line.speaker, url: u, start: cursor, envelope: env))
                cursor += Double(env.count) / Double(fps) + 0.3
            }
            if !timed.isEmpty { notes.append("Dialogue: \(timed.count) line(s), \(options.voice == .best && jarvis.models.voiceCloneModel != nil ? "cloned voices" : "iOS voices") (synthetic, labelled).") }
        }
        let seconds = min(maxShotSeconds, max(req.minSeconds, cursor + 0.3, 1.5))

        // 4 · Plates, lighting match, staging.
        let ci = CIContext(options: [.cacheIntermediates: false, .priorityRequestLow: false])
        let move = options.move ?? CameraMove.suggested(for: req.shotType)
        let seed = req.seed
        let dof = StagePlanner.depthOfField(req.shotType, height: Double(size.height))
        var setStill: CIImage?
        var subject: CIImage?
        if let s = still {
            let cover = CGSize(width: size.width * 1.16, height: size.height * 1.16)
            let shift = CGAffineTransform(translationX: -size.width * 0.08, y: -size.height * 0.08)
            var bg = FootageVFX.aspectFill(s, to: cover).transformed(by: shift)
            if req.splitBackdropSubject, let mask = FootageVFX.personMask(for: s, quality: .accurate),
               averageColor(mask.cropped(to: s.extent), context: ci).0 > 0.02 {
                // Image-to-video: lift the person off the picture so they move against the background (2.5D parallax).
                let fullMask = FootageVFX.aspectFill(mask, to: cover).transformed(by: shift)
                let grown = fullMask.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: size.height * 0.02]).cropped(to: bg.extent)
                let smear = bg.clampedToExtent().applyingGaussianBlur(sigma: size.height * 0.05).cropped(to: bg.extent)
                subject = bg.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: bg.extent), kCIInputMaskImageKey: fullMask])
                bg = smear.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: bg, kCIInputMaskImageKey: grown]).cropped(to: bg.extent)
                notes.append("Image subject separated for parallax.")
            }
            if night { bg = bg.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -0.35]) }
            if dof > 0 && subject == nil { bg = bg.clampedToExtent().applyingGaussianBlur(sigma: dof).cropped(to: bg.extent) }
            setStill = bg
        }
        let probe: CIImage = setStill ?? cgi?.frame(at: 0, size: CGSize(width: 160, height: 90)).map { CIImage(cgImage: $0) } ?? CIImage(color: .gray).cropped(to: rect)
        let avg = averageColor(probe, context: ci)
        func gain(_ c: Double) -> Double { max(0.65, min(1.25, 0.78 + 0.44 * c)) * (night ? 0.85 : 1) }
        let tint = CIVector(x: gain(avg.0), y: gain(avg.1), z: gain(avg.2), w: 0)
        let slots = StagePlanner.layout(count: plates.count, type: req.shotType, canvas: size)
        let staged: [StagedPerformer] = zip(slots, plates.indices).map { (slot: StageSlot, i: Int) -> StagedPerformer in
            var plate = plates[i]
            plate.image = plate.image.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: tint.x, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: tint.y, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: tint.z, w: 0)])
            return StagedPerformer(slot: slot, plate: plate, castIndex: i, phase: Double(i) * 1.7)
        }.sorted { $0.slot.z < $1.slot.z }
        if plates.count > slots.count {
            notes.append("\(req.shotType.rawValue): framed on \(req.cast.first?.name ?? "the subject"); \(plates.count - slots.count) other character(s) off-frame.")
        }
        // Per-frame mouth openness for each cast member.
        let frameCount = max(1, Int(seconds * Double(fps)))
        var mouth = Array(repeating: [Float](repeating: 0, count: frameCount + 1), count: max(1, req.cast.count))
        for l in timed {
            let start = Int(l.start * Double(fps))
            for (k, v) in l.envelope.enumerated() where start + k <= frameCount { mouth[l.speaker][start + k] = v }
        }

        // 5 · Film the frames (Core Image → pixel buffers, on the GPU).
        progress(0.25, "Filming")
        let label = labelImage(size: size)
        let grainSource = CIFilter(name: "CIRandomGenerator")?.outputImage
        let grade = options.grade
        let effects = options.effects
        let customVFX = options.customVFX
        let aspect = options.aspect
        let total = seconds
        let silent = MediaStore.newURL(in: MediaStore.temp, ext: "mp4")
        let shotType = req.shotType
        let tight = shotType == .closeUp || shotType == .extremeCloseUp || shotType == .reaction
        let black = CIImage(color: .black).cropped(to: rect)
        try await TitleRenderer.writeMovieCI(to: silent, size: size, seconds: total, fps: options.fps, context: ci) { i, u in
            if i % 12 == 0 { let f = 0.25 + 0.6 * u; Task { @MainActor in progress(f, "Filming frame \(i)/\(frameCount)") } }
            let t = u * total
            var frame: CIImage
            if let r = cgi {
                CGISetBuilder.placeCamera(in: r.scene, move: move, type: shotType, p: u, t: t, seed: seed)
                frame = r.frame(at: t, size: size).map { CIImage(cgImage: $0) } ?? black
                if dof > 0 { frame = frame.clampedToExtent().applyingGaussianBlur(sigma: dof).cropped(to: rect) }
            } else if let bg = setStill {
                frame = bg.transformed(by: StagePlanner.camera(move, p: u, t: t, canvas: size, parallax: subject == nil ? 0.55 : 0.45, seed: seed))
                    .composited(over: black).cropped(to: rect)
                if let subj = subject {
                    frame = subj.transformed(by: StagePlanner.camera(move, p: u, t: t, canvas: size, parallax: 1.15, seed: seed))
                        .composited(over: frame).cropped(to: rect)
                }
            } else {
                frame = black
            }
            for s in staged {
                let open = i < mouth[s.castIndex].count ? Double(mouth[s.castIndex][i]) : 0
                var img = PerformerCutout.animateMouth(s.plate, openness: open)
                let breath = 1 + 0.006 * sin(2 * .pi * t / 3.4 + s.phase)
                let sway = Double(size.width) * 0.003 * sin(2 * .pi * t / 5.2 + s.phase)
                let scale = s.slot.height / Double(s.plate.size.height)
                img = img.transformed(by: CGAffineTransform(translationX: -s.plate.size.width / 2, y: 0)
                    .concatenating(CGAffineTransform(scaleX: scale * breath, y: scale * breath * (1 + 0.004 * sin(2 * .pi * t / 3.4 + s.phase))))
                    .concatenating(CGAffineTransform(translationX: s.slot.centerX + sway, y: s.slot.bottom))
                    .concatenating(StagePlanner.camera(move, p: u, t: t, canvas: size, parallax: tight ? 1.0 : s.slot.parallax, seed: seed)))
                if s.slot.blur > 0 { img = img.applyingGaussianBlur(sigma: s.slot.blur) }
                if s.slot.dim > 0 { img = img.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -s.slot.dim * 2]) }
                if s.slot.bottom > 0 {
                    let w = Double(s.plate.size.width) * scale * 0.45
                    let shadow = VFXLibrary.radial(center: .zero, radius: w, color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.5),
                                                   extent: CGRect(x: -w, y: -w, width: w * 2, height: w * 2))
                        .transformed(by: CGAffineTransform(scaleX: 1, y: 0.16).concatenating(CGAffineTransform(translationX: s.slot.centerX, y: s.slot.bottom + s.slot.height * 0.02)))
                    frame = shadow.composited(over: frame)
                }
                frame = img.composited(over: frame).cropped(to: rect)
            }
            frame = VFXLibrary.apply(effects, to: frame, t: t, duration: total, seed: UInt64(truncatingIfNeeded: seed))
            if !customVFX.isEmpty, let layer = VFXLibrary.customLayer(customVFX, t: t, size: size, seed: UInt64(truncatingIfNeeded: seed)) {
                frame = layer.composited(over: frame).cropped(to: rect)
            }
            frame = Grader.apply(grade, lut: nil, to: frame)
            if let ratio = aspect.letterboxRatio { frame = Grader.letterbox(frame, size: size, ratio: ratio) }
            if let g = grainSource {
                let grain = g.transformed(by: CGAffineTransform(translationX: CGFloat(i * 37 % 500), y: CGFloat(i * 91 % 500)))
                    .cropped(to: rect)
                    .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                                                                  "inputBVector": CIVector(x: 1, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.035)])
                frame = grain.composited(over: frame)
            }
            if let label { frame = label.composited(over: frame) }
            return frame.cropped(to: rect)
        }

        // 6 · Sound: dialogue + ambience + SFX.
        progress(0.88, "Mixing dialogue, ambience and sound effects")
        var tracks: [AudioMux.Track] = timed.map { .init(url: $0.url, start: $0.start, volume: 1) }
        let ambience = options.ambience ?? (options.autoAmbience ? suggestedAmbience(text) : nil)
        var temps: [URL] = [silent]
        if let amb = ambience {
            let u = MediaStore.newURL(in: MediaStore.temp, ext: "m4a")
            try? ProceduralAudio.render(amb, seconds: total + 0.5, to: u)
            tracks.append(.init(url: u, start: 0, volume: timed.isEmpty ? 0.55 : 0.28, loop: true))
            temps.append(u)
            notes.append("Ambience: \(amb.rawValue) (procedural).")
        }
        for cue in options.sfx where cue.at < total {
            let u = MediaStore.newURL(in: MediaStore.temp, ext: "m4a")
            if let c = cue.custom { try? SoundEffects.render(custom: c, seed: UInt64(truncatingIfNeeded: seed), to: u) }
            else { try? SoundEffects.render(cue.effect, seed: UInt64(truncatingIfNeeded: seed), to: u) }
            tracks.append(.init(url: u, start: cue.at, volume: cue.volume))
            temps.append(u)
        }
        if !options.sfx.isEmpty { notes.append("SFX: " + options.sfx.map(\.label).joined(separator: ", ") + ".") }
        let vfxNames = effects.map(\.rawValue) + options.customVFX.map { "\($0.name) (designed)" }
        if !vfxNames.isEmpty { notes.append("VFX: " + vfxNames.joined(separator: ", ") + ".") }
        let out = MediaStore.newURL(in: MediaStore.video, ext: "mp4")
        try await AudioMux.mux(video: silent, tracks: tracks, to: out)
        for u in temps { try? FileManager.default.removeItem(at: u) }

        let setDescription: String
        switch source {
        case .cgi: setDescription = "CGI set: \(set.rawValue)"
        case .storyboard: setDescription = subject != nil ? "your image, animated in 2.5D" : "set: supplied image"
        default: setDescription = "generated location"
        }
        progress(1, "Done")
        return VPRender(url: out, seconds: total, notes: ["\(setDescription) · camera: \(move.rawValue)"] + notes,
                        setDescription: setDescription, reference: firstReference)
    }

    // MARK: Helpers

    nonisolated static func suggestedAmbience(_ text: String) -> ProceduralAudio.Preset {
        let s = text.lowercased()
        if s.contains("underwater") || s.contains("pool") || s.contains("aquatic") || s.contains("swim") { return .pool }
        if s.contains("rain") || s.contains("storm") { return .rain }
        if s.contains("christmas") { return .christmas }
        if s.contains("street") || s.contains("city") || s.contains("road") { return .traffic }
        if s.contains("crowd") || s.contains("stadium") || s.contains("party") || s.contains("arena") { return .crowd }
        if s.contains("beach") || s.contains("lake") || s.contains("river") || s.contains("sea") { return .water }
        if s.contains("ext.") || s.contains("forest") || s.contains("field") || s.contains("roof") { return .wind }
        return .room
    }

    /// One location per cache key (e.g. per scene + framing), so every shot of the scene shares the same set (continuity).
    static func locationPlate(prompt: String, cacheKey: String, seed: Int, jarvis: JarvisDirector, context: ModelContext) async -> UIImage? {
        let key = stableHash(cacheKey)
        let rel = "Images/vp-set-\(key).jpg"
        if let cached = MediaStore.image(rel) { return cached }
        guard jarvis.models.diffusionModel != nil else { return nil }
        let (img, _) = await jarvis.generateImage(prompt: prompt,
                                                  negative: PromptBuilder.liveActionNegative + ", people, person, man, woman, child, face, crowd, figure",
                                                  seed: UInt32(truncatingIfNeeded: key % 4_000_000_000), context: context)
        if let img, let data = img.jpegData(compressionQuality: 0.92) {
            _ = MediaStore.images
            try? data.write(to: MediaStore.root.appendingPathComponent(rel), options: .atomic)
        }
        return img
    }

    nonisolated static func stableHash(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
        return h
    }

    nonisolated static func averageColor(_ img: CIImage, context: CIContext) -> (Double, Double, Double) {
        let avg = img.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: img.extent)])
        var px = [UInt8](repeating: 0, count: 4)
        context.render(avg, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        return (Double(px[0]) / 255, Double(px[1]) / 255, Double(px[2]) / 255)
    }

    /// Small, permanent in-frame label: the clip is rendered, not filmed.
    nonisolated static func labelImage(size: CGSize) -> CIImage? {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = false
        let img = UIGraphicsImageRenderer(size: size, format: f).image { _ in
            let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: max(9, size.height / 60), weight: .semibold),
                                                        .foregroundColor: UIColor(white: 1, alpha: 0.55), .kern: 1.5]
            let s = NSAttributedString(string: "ZMF VIRTUAL PRODUCTION · RENDERED, NOT FILMED", attributes: attrs)
            let w = s.size()
            s.draw(at: CGPoint(x: size.width - w.width - size.width * 0.025, y: size.height - w.height - size.height * 0.03))
        }
        return img.cgImage.map { CIImage(cgImage: $0) }
    }
}

extension PromptBuilder {
    static func locationPlate(scene: SceneItem?, shot: Shot) -> String {
        var parts = ["empty film set background plate", "no people"]
        if let s = scene {
            parts.append(s.heading.lowercased())
            for v in [s.location, s.timeOfDay.lowercased(), s.weather, s.mood.isEmpty ? "" : "\(s.mood) mood"] where !v.isEmpty { parts.append(v) }
        } else if !shot.locationName.isEmpty {
            parts.append(shot.locationName)
        }
        if !shot.lighting.isEmpty { parts.append(shot.lighting) }
        parts.append(shot.type == .establishing || shot.type == .wide ? "wide establishing view, 24mm lens" : "eye-level view, 35mm lens, shallow depth of field")
        parts.append("cinematic live-action location photograph, photorealistic, anamorphic, colour graded")
        return parts.joined(separator: ", ")
    }
}

/// Lays audio stems under a rendered clip.
enum AudioMux {
    struct Track { var url: URL; var start: Double; var volume: Float; var loop = false }

    static func mux(video: URL, tracks: [Track], to out: URL) async throws {
        let vAsset = AVURLAsset(url: video)
        let comp = AVMutableComposition()
        guard let src = try await vAsset.loadTracks(withMediaType: .video).first,
              let v = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw VideoComposer.ComposerError.noVideoTrack(video.lastPathComponent)
        }
        let vDur = try await vAsset.load(.duration)
        try v.insertTimeRange(CMTimeRange(start: .zero, duration: vDur), of: src, at: .zero)
        var params: [AVMutableAudioMixInputParameters] = []
        for tr in tracks {
            let a = AVURLAsset(url: tr.url)
            guard let s = try? await a.loadTracks(withMediaType: .audio).first,
                  let len = try? await a.load(.duration), len > .zero,
                  let track = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            var at = CMTime(seconds: tr.start, preferredTimescale: 600)
            repeat {
                let remaining = vDur - at
                guard remaining > .zero else { break }
                let piece = CMTimeMinimum(len, remaining)
                try? track.insertTimeRange(CMTimeRange(start: .zero, duration: piece), of: s, at: at)
                at = at + piece
            } while tr.loop && at < vDur
            let pm = AVMutableAudioMixInputParameters(track: track)
            pm.setVolume(tr.volume, at: .zero)
            params.append(pm)
        }
        try? FileManager.default.removeItem(at: out)
        if params.isEmpty {
            try FileManager.default.copyItem(at: video, to: out)
            return
        }
        let mix = AVMutableAudioMix()
        mix.inputParameters = params
        guard let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
            throw VideoComposer.ComposerError.exportFailed("no export session")
        }
        session.audioMix = mix
        try await session.export(to: out, as: .mp4)
    }
}
