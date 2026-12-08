import Foundation
import SwiftData
import UIKit

// MARK: - Clip library

/// A clip filmed in the Film tab (text-to-video or image-to-video). Productions keep their shots as Takes.
@Model
final class FilmClip {
    @Attribute(.unique) var uid: UUID = UUID()
    var title: String = ""
    var mode: String = ""
    var prompt: String = ""
    var fileName: String = ""
    var sourceImageFile: String?
    var seconds: Double = 0
    var castNames: [String] = []
    var productionTitle: String = ""
    var notes: String = ""
    var createdAt: Date = Date()

    init(title: String, mode: FilmMode, prompt: String, fileName: String) {
        self.title = title
        self.mode = mode.rawValue
        self.prompt = prompt
        self.fileName = fileName
    }
}

// MARK: - @mentions

/// Someone who can be @mentioned: a character of the selected production (played by their actor) or an actor.
struct MentionCandidate: Identifiable, Hashable {
    var id: String { token }
    var token: String          // what is typed after @ (letters/digits only)
    var display: String        // name used on screen and in the clip (character name inside a production)
    var subtitle: String
    var actorID: UUID?

    static func == (a: MentionCandidate, b: MentionCandidate) -> Bool { a.token == b.token }
    func hash(into h: inout Hasher) { h.combine(token) }
}

enum MentionParser {
    static func normalize(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    static func tokenText(_ name: String) -> String {
        name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }.joined()
    }

    /// Everyone who can be mentioned. Characters of the production come first and use CHARACTER names (billing rule).
    static func candidates(production: Production?, actors: [DigitalActor]) -> [MentionCandidate] {
        var out: [MentionCandidate] = []
        if let p = production {
            for c in p.characters.sorted(by: { $0.name < $1.name }) {
                out.append(MentionCandidate(token: tokenText(c.name), display: c.name.uppercased(),
                                            subtitle: c.actor == nil ? "character · not cast yet" : "character", actorID: c.actor?.uid))
            }
        }
        for a in actors {
            let name = a.stageName.isEmpty ? a.fullName : a.stageName
            let token = tokenText(name)
            guard !token.isEmpty, !out.contains(where: { $0.token == token }) else { continue }
            out.append(MentionCandidate(token: token, display: name, subtitle: a.isDemoActor ? "demo actor" : "actor", actorID: a.uid))
        }
        return out
    }

    /// `@Name` tokens in order of first appearance (normalised).
    static func mentions(in text: String) -> [String] {
        var out: [String] = []
        var i = text.startIndex
        while let at = text[i...].firstIndex(of: "@") {
            var j = text.index(after: at)
            while j < text.endIndex, text[j].isLetter || text[j].isNumber { j = text.index(after: j) }
            let tok = normalize(String(text[text.index(after: at)..<j]))
            if !tok.isEmpty, !out.contains(tok) { out.append(tok) }
            i = j
            if i >= text.endIndex { break }
        }
        return out
    }

    /// Dialogue lines written as `@Name: line`.
    static func dialogue(in text: String) -> [(token: String, line: String)] {
        text.split(whereSeparator: \.isNewline).compactMap { raw in
            let l = raw.trimmingCharacters(in: .whitespaces)
            guard l.hasPrefix("@"), let colon = l.firstIndex(of: ":") else { return nil }
            let name = normalize(String(l[l.index(after: l.startIndex)..<colon]))
            var line = l[l.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            line = line.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”'"))
            guard !name.isEmpty, !line.isEmpty else { return nil }
            return (name, line)
        }
    }

    /// The scene description: dialogue lines removed and @names replaced by plain names (or removed for set prompts).
    static func description(of text: String, keepNames: Bool) -> String {
        let lines = text.split(whereSeparator: \.isNewline).filter { l in
            let t = l.trimmingCharacters(in: .whitespaces)
            return !(t.hasPrefix("@") && t.contains(":"))
        }
        var out = lines.joined(separator: " ")
        while let at = out.firstIndex(of: "@") {
            var j = out.index(after: at)
            while j < out.endIndex, out[j].isLetter || out[j].isNumber { j = out.index(after: j) }
            let name = String(out[out.index(after: at)..<j])
            out.replaceSubrange(at..<j, with: keepNames ? name : "")
        }
        return out.replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces)
    }

    /// The partial mention being typed at the end of the text ("Hey @Be" → "be").
    static func partial(in text: String) -> String? {
        guard let at = text.lastIndex(of: "@") else { return nil }
        let rest = text[text.index(after: at)...]
        guard rest.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        return normalize(String(rest))
    }

    static func complete(_ text: String, with c: MentionCandidate) -> String {
        guard let at = text.lastIndex(of: "@") else { return text + "@" + c.token + " " }
        return String(text[..<at]) + "@" + c.token + " "
    }

    static func resolve(_ tokens: [String], candidates: [MentionCandidate]) -> [MentionCandidate] {
        tokens.compactMap { t in
            candidates.first { normalize($0.token) == t }
                ?? candidates.first { normalize($0.display).hasPrefix(t) || normalize($0.token).hasPrefix(t) }
        }
    }
}

// MARK: - Text / image to video

enum FilmMode: String, CaseIterable, Identifiable, Codable {
    case textToVideo = "Text → Video"
    case imageToVideo = "Image → Video"
    case screenplay = "Screenplay → Movie"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .textToVideo: "text.bubble"
        case .imageToVideo: "photo.on.rectangle.angled"
        case .screenplay: "doc.richtext"
        }
    }
}

enum FilmQuality: String, CaseIterable, Identifiable {
    case draft = "Draft 540p", hd = "HD 720p", fullHD = "Full HD 1080p"
    var id: String { rawValue }
    var height: Int { switch self { case .draft: 540; case .hd: 720; case .fullHD: 1080 } }
}



/// Text-to-video and image-to-video on the ZMF virtual stage. A prompt names the scene, @mentions put characters
/// or actors in it, and `@Name: line` gives them dialogue. The result is a labelled 2.5D/CGI render — real video,
/// not photoreal generated footage.
@MainActor
enum FilmStudio {
    typealias Mode = FilmMode
    typealias Quality = FilmQuality

    struct Script {
        var cast: [VPCastMember] = []
        var lines: [VPLine] = []
        var description = ""
        var shotType: ShotType = .medium
        var move: CameraMove?
        var night = false
        var unresolved: [String] = []
        var uncast: [String] = []
    }

    static func shotType(from s: String, castCount: Int) -> ShotType {
        let t = s.lowercased()
        if t.contains("extreme close") { return .extremeCloseUp }
        if t.contains("close-up") || t.contains("close up") || t.contains("closeup") { return .closeUp }
        if t.contains("over the shoulder") || t.contains("over-the-shoulder") { return .overShoulder }
        if t.contains("establishing") || t.contains("aerial") { return .establishing }
        if t.contains("wide") { return .wide }
        if t.contains("tracking") { return .tracking }
        if t.contains("point of view") || t.contains(" pov") { return .pov }
        if t.contains("reaction") { return .reaction }
        switch castCount {
        case 0: return .establishing
        case 1: return .medium
        case 2: return .medium
        default: return .wide
        }
    }

    static func cameraMove(from s: String) -> CameraMove? {
        let t = s.lowercased()
        let map: [(String, CameraMove)] = [("push in", .pushIn), ("dolly in", .pushIn), ("zoom in", .pushIn), ("pull out", .pullOut), ("pull back", .pullOut),
                                           ("zoom out", .pullOut), ("pan left", .panLeft), ("pan right", .panRight), ("orbit", .orbit), ("circle", .orbit),
                                           ("crane", .crane), ("drone", .crane), ("handheld", .handheld), ("shaky", .handheld), ("tracking", .dolly),
                                           ("dolly", .dolly), ("static", .still), ("locked", .still)]
        return map.first { t.contains($0.0) }?.1
    }

    /// Reads the prompt: cast from @mentions, dialogue from `@Name: line`, framing/camera/time of day from the words.
    static func parse(_ prompt: String, production: Production?, actors: [DigitalActor]) -> Script {
        let candidates = MentionParser.candidates(production: production, actors: actors)
        var script = Script()
        let tokens = MentionParser.mentions(in: prompt)
        let resolved = MentionParser.resolve(tokens, candidates: candidates)
        for t in tokens where !resolved.contains(where: { MentionParser.normalize($0.token) == t || MentionParser.normalize($0.display).hasPrefix(t) }) {
            script.unresolved.append("@" + t)
        }
        var indexByToken: [String: Int] = [:]
        for c in resolved {
            guard let id = c.actorID, let actor = actors.first(where: { $0.uid == id }) else { script.uncast.append(c.display); continue }
            if script.cast.contains(where: { $0.name == c.display }) { continue }
            indexByToken[MentionParser.normalize(c.token)] = script.cast.count
            script.cast.append(VPCastMember(name: c.display, actor: actor))
        }
        for (tok, line) in MentionParser.dialogue(in: prompt) {
            let key = indexByToken[tok] ?? indexByToken.first { $0.key.hasPrefix(tok) }?.value
            if let k = key { script.lines.append(VPLine(speaker: k, text: line)) }
        }
        script.description = MentionParser.description(of: prompt, keepNames: true)
        script.shotType = shotType(from: script.description, castCount: script.cast.count)
        script.move = cameraMove(from: script.description)
        let low = script.description.lowercased()
        script.night = low.contains("night") || low.contains("midnight") || low.contains("dusk")
        return script
    }

    static func options(for script: Script, quality: Quality, aspect: AspectRatioOption) -> FilmingOptions {
        var o = FilmingOptions()
        o.effects = VFXEffect.suggested(for: script.description)
        o.sfx = SoundEffects.suggested(for: script.description).enumerated().map { SFXCue(effect: $0.element, at: 0.4 + Double($0.offset) * 1.1) }
        o.cgiSet = CGISet.suggested(for: script.description)
        o.move = script.move
        o.outputHeight = quality.height
        o.aspect = aspect
        let low = script.description.lowercased()
        if low.contains("pool") || low.contains("swim") || low.contains("underwater") { o.grade = ColorGrade.presets[1] }
        else if low.contains("christmas") { o.grade = ColorGrade.presets[3] }
        else if low.contains("sunset") || low.contains("golden") { o.grade = ColorGrade.presets[2] }
        return o
    }

    static func platePrompt(_ description: String, night: Bool) -> String {
        let place = MentionParser.description(of: description, keepNames: false)
        return [place, night ? "night" : "", "empty location, no people", "cinematic live-action film still, photorealistic, anamorphic, colour graded"]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// Text → video.
    static func textToVideo(prompt: String, title: String, production: Production?, actors: [DigitalActor], seconds: Double,
                            quality: Quality, aspect: AspectRatioOption, overrides: ((inout FilmingOptions) -> Void)? = nil,
                            jarvis: JarvisDirector, context: ModelContext, progress: @escaping (Double, String) -> Void) async throws -> FilmClip {
        let script = parse(prompt, production: production, actors: actors)
        var req = VPRequest()
        req.cast = script.cast
        req.lines = script.lines
        req.shotType = script.shotType
        req.minSeconds = seconds
        req.text = script.description
        req.platePrompt = platePrompt(MentionParser.description(of: prompt, keepNames: false), night: script.night)
        req.plateCacheKey = "t2v|" + MentionParser.description(of: prompt, keepNames: false).lowercased() + "|\(script.night)"
        req.seed = Int(VirtualProductionStudio.stableHash(prompt) % 900_000) + 1
        req.night = script.night
        req.options = options(for: script, quality: quality, aspect: aspect)
        overrides?(&req.options)
        let r = try await VirtualProductionStudio.render(req, jarvis: jarvis, context: context, progress: progress)
        return save(r, title: title, mode: .textToVideo, prompt: prompt, cast: script.cast, production: production, extra: script, context: context)
    }

    /// Image → video: the picture becomes the set (people in it are lifted off for parallax), @mentioned characters join it.
    static func imageToVideo(image: UIImage, prompt: String, title: String, production: Production?, actors: [DigitalActor], seconds: Double,
                             animateSubject: Bool, quality: Quality, aspect: AspectRatioOption, overrides: ((inout FilmingOptions) -> Void)? = nil,
                             jarvis: JarvisDirector, context: ModelContext, progress: @escaping (Double, String) -> Void) async throws -> FilmClip {
        guard let cg = upright(image) else { throw FilmingError.render("That image could not be read.") }
        let script = parse(prompt, production: production, actors: actors)
        var req = VPRequest()
        req.cast = script.cast
        req.lines = script.lines
        req.shotType = script.cast.isEmpty ? .wide : script.shotType
        req.minSeconds = seconds
        req.text = script.description
        req.backdropImage = cg
        req.splitBackdropSubject = animateSubject
        req.seed = Int(VirtualProductionStudio.stableHash(prompt + "\(cg.width)x\(cg.height)") % 900_000) + 1
        req.night = script.night
        var o = options(for: script, quality: quality, aspect: aspect)
        o.backdrop = .storyboard
        if o.move == nil { o.move = .pushIn }
        req.options = o
        overrides?(&req.options)
        let r = try await VirtualProductionStudio.render(req, jarvis: jarvis, context: context, progress: progress)
        let clip = save(r, title: title, mode: .imageToVideo, prompt: prompt, cast: script.cast, production: production, extra: script, context: context)
        clip.sourceImageFile = MediaStore.saveJPEG(UIImage(cgImage: cg))
        return clip
    }

    private static func save(_ r: VPRender, title: String, mode: Mode, prompt: String, cast: [VPCastMember], production: Production?,
                             extra: Script, context: ModelContext) -> FilmClip {
        let clip = FilmClip(title: title.isEmpty ? String(MentionParser.description(of: prompt, keepNames: true).prefix(40)) : title,
                            mode: mode, prompt: prompt, fileName: MediaStore.relative(r.url))
        clip.seconds = r.seconds
        clip.castNames = cast.map(\.name)
        clip.productionTitle = production?.title ?? ""
        var notes = r.notes
        if !extra.unresolved.isEmpty { notes.append("Not found: " + extra.unresolved.joined(separator: ", ") + ".") }
        if !extra.uncast.isEmpty { notes.append("Not cast yet (no actor): " + extra.uncast.joined(separator: ", ") + ".") }
        clip.notes = notes.joined(separator: " ")
        context.insert(clip)
        try? context.save()
        return clip
    }

    /// Redraws the photo upright at ≤ 1600 px so orientation and huge camera photos never slow filming down.
    nonisolated static func upright(_ image: UIImage, maxSide: CGFloat = 1600) -> CGImage? {
        let s = min(1, maxSide / max(image.size.width, image.size.height))
        let size = CGSize(width: floor(image.size.width * s), height: floor(image.size.height * s))
        guard size.width > 8, size.height > 8 else { return nil }
        let f = UIGraphicsImageRendererFormat(); f.scale = 1
        return UIGraphicsImageRenderer(size: size, format: f).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }.cgImage
    }
}

// MARK: - Screenplay → movie

/// Turns a written screenplay into a finished, honestly labelled movie: plan shots → film every shot on the virtual
/// stage (live-action takes are kept) → assemble → grade → export the final cut for ZMF+.
@MainActor
enum AutoFilmDirector {
    static let autoFilmKey = "zmf.autoFilmAfterScreenplay"

    static func makeMovie(production p: Production, quality: FilmStudio.Quality = .hd, jarvis: JarvisDirector, context: ModelContext,
                          progress: @escaping (Double, String) -> Void) async throws -> String {
        let scenes = p.sortedEpisodes.flatMap(\.sortedScenes)
        guard !scenes.isEmpty else { throw FilmingError.render("Write the screenplay first — there are no scenes to film.") }
        progress(0.01, "Planning shots from the screenplay")
        let wardrobe = (try? context.fetch(FetchDescriptor<WardrobeItem>())) ?? []
        _ = ShotPlanner.planProduction(p, context: context, wardrobe: wardrobe)
        var base = FilmingOptions()
        base.outputHeight = quality.height
        var filmed = 0
        for (i, scene) in scenes.enumerated() {
            try Task.checkCancellation()
            let r = try await VirtualProductionStudio.filmScene(scene, production: p, base: base, jarvis: jarvis, context: context) { f, s in
                progress(0.02 + 0.83 * (Double(i) + f) / Double(scenes.count), "Scene \(scene.number): \(s)")
            }
            filmed += r.count
        }
        progress(0.86, "Assembling the cut")
        let a = try await CutAssembler.assemble(production: p, episode: nil, includeSlates: true)
        let blockers = ConsentGuard.blockers(for: p, use: .export)
        guard blockers.isEmpty else { return "Filmed \(filmed) shot(s). Export blocked: " + blockers.joined(separator: "; ") }
        var tl = a.timeline
        tl.outputHeight = quality.height
        tl.aspect = p.aspectRatio
        tl.grade = ColorGrade.presets[0]
        let out = MediaStore.newURL(in: MediaStore.exports, ext: "mp4")
        let result = try await VideoComposer.export(tl, to: out) { f in Task { @MainActor in progress(0.86 + 0.13 * f, "Exporting the final cut") } }
        let cut = CutVersion(name: "Virtual Production Cut", kind: "virtual-production", fileName: MediaStore.relative(result.url))
        cut.durationSeconds = result.duration
        cut.liveActionShots = a.liveActionShots
        cut.renderedShots = a.renderedShots
        cut.previewShots = a.previewShots
        cut.missingShots = a.missingShots
        cut.production = p
        context.insert(cut)
        p.finalCutFile = cut.fileName
        p.finalCutIsComplete = a.isComplete
        p.finalCutReport = a.report
        if p.backdropFile == nil { p.backdropFile = p.allShots.compactMap(\.storyboardFile).first }
        p.status = ProductionStatus.postProduction.rawValue
        try? context.save()
        progress(1, "Done")
        return "Filmed \(filmed) new shot(s) and exported \(RuntimeEstimator.format(result.duration)). \(a.report)"
    }
}
