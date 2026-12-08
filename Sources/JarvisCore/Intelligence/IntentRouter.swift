import Foundation

/// A production instruction JARVIS understood, mapped to concrete jobs.
public enum ProductionIntent: Equatable, Sendable {
    case adaptSource(mode: AdaptationMode, sourceHint: String?)
    case importScript
    case breakdownScript
    case generateShotList(scene: Int?)
    case generateSchedule
    case addCoStar(character: String, target: TakeReference)
    case replaceBackground(description: String, target: TakeReference)
    case addEnvironmentEffect(effect: String, region: String?, target: TakeReference)
    case generateEstablishingShot(scene: Int?)
    case recordScene(scene: Int?)
    case assembleCut(name: String, scenes: [Int]?)
    case createTrailer(kind: String)
    case colorGrade(look: String)
    case mixAudio
    case composeMusic(mood: String?)
    case qualityControl
    case export(resolution: String?, codec: String?)
    case beginProduction
    case status
    case createDigitalActor(name: String?)
    case unknown(String)

    public enum TakeReference: Equatable, Sendable { case lastRecorded, scene(Int), selection }

    /// Capabilities (Skill Forge identifiers) this intent requires.
    public var requiredCapabilities: [String] {
        switch self {
        case .adaptSource: return ["script.import", "script.adaptPlan", "canon.check"]
        case .importScript: return ["script.import"]
        case .breakdownScript: return ["script.breakdown"]
        case .generateShotList: return ["plan.shotlist"]
        case .generateSchedule: return ["plan.schedule"]
        case .addCoStar: return ["vision.segmentation", "actor.render", "composite.layer", "composite.matchLighting"]
        case .replaceBackground: return ["vision.segmentation", "set.plate", "composite.layer"]
        case .addEnvironmentEffect(let e, _, _): return ["vision.segmentation", "vfx.\(e)", "composite.layer"]
        case .generateEstablishingShot: return ["image.generate", "video.kenBurns"]
        case .recordScene: return ["camera.record"]
        case .assembleCut: return ["timeline.assemble"]
        case .createTrailer: return ["timeline.trailer", "export.video"]
        case .colorGrade: return ["color.grade"]
        case .mixAudio: return ["audio.mix"]
        case .composeMusic: return ["music.generate"]
        case .qualityControl: return ["qc.continuity", "qc.technical"]
        case .export: return ["export.video"]
        case .beginProduction: return ["pipeline.beginProduction"]
        case .status: return []
        case .createDigitalActor: return ["actor.profile"]
        case .unknown: return []
        }
    }
}

/// Rule-based natural-language router. Deterministic and offline; works with no model installed.
/// When a local LLM is available, `JarvisAssistant` asks it to classify anything this router cannot.
public struct IntentRouter {
    public init() {}

    public func route(_ raw: String) -> ProductionIntent {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.lowercased().hasPrefix("jarvis") {
            t = String(t.dropFirst(6)).trimmingCharacters(in: CharacterSet(charactersIn: " ,:—-–"))
        }
        let s = t.lowercased()
        let target = Self.takeReference(s)

        if s.contains("begin production") || s.contains("start production") { return .beginProduction }
        if s.hasPrefix("status") || s.contains("what's left") || s.contains("production status") || s.contains("progress report") { return .status }

        if s.range(of: #"\b(turn|adapt|convert|make)\b.*\b(book|novel|story|epub|script|series|show)\b.*\binto\b"#, options: .regularExpression) != nil
            || s.hasPrefix("adapt ") {
            return .adaptSource(mode: Self.adaptationMode(s), sourceHint: Self.quoted(t))
        }
        if s.contains("break down") || s.contains("breakdown") { return .breakdownScript }
        if s.contains("shot list") { return .generateShotList(scene: Self.sceneNumber(s)) }
        if s.contains("schedule") { return .generateSchedule }
        if s.contains("import") && (s.contains("script") || s.contains("screenplay") || s.contains("book")) { return .importScript }

        if let m = Self.capture(#"\badd ([a-z][a-z' .-]*?) (?:to|into) (?:the |this |my )?(?:scene|shot|take|footage)"#, in: t) {
            return .addCoStar(character: m.capitalizedName, target: target)
        }
        if let m = Self.capture(#"\breplace (?:my |the )?[a-z ]*?(?:background|room|bedroom|set|location|kitchen|wall|backdrop)? ?with (?:an? |the )?(.+)$"#, in: t) {
            return .replaceBackground(description: m.trimmingCharacters(in: CharacterSet(charactersIn: ". ")), target: target)
        }
        for effect in ["snow", "rain", "fog", "fireworks", "frost", "christmas lights"] where s.contains(effect) && (s.contains("make it") || s.contains("add") || s.contains("let it")) {
            let region = s.contains("window") ? "window" : (s.contains("sky") ? "sky" : nil)
            return .addEnvironmentEffect(effect: effect.replacingOccurrences(of: " ", with: "-"), region: region, target: target)
        }
        if s.contains("establishing shot") { return .generateEstablishingShot(scene: Self.sceneNumber(s)) }
        if s.contains("record") || s.contains("film scene") || s.contains("shoot scene") { return .recordScene(scene: Self.sceneNumber(s)) }
        if s.contains("trailer") || s.contains("teaser") {
            return .createTrailer(kind: s.contains("teaser") ? "teaser" : "official")
        }
        if (s.contains("edit") || s.contains("assemble") || s.contains("cut")) && (s.contains("episode") || s.contains("scenes") || s.contains("first cut") || s.contains("rough cut") || s.contains("film")) {
            let name = Self.capture(#"into (.+)$"#, in: t)?.trimmingCharacters(in: CharacterSet(charactersIn: ". ")) ?? "First Cut"
            return .assembleCut(name: name.prefix(1).uppercased() + name.dropFirst(), scenes: nil)
        }
        if s.contains("color grade") || s.contains("colour grade") || s.contains("grade it") {
            return .colorGrade(look: Self.capture(#"(?:look|style|grade)(?: it)? (?:like |as )?(.+)$"#, in: t) ?? "warm holiday")
        }
        if s.contains("mix") && (s.contains("audio") || s.contains("dialogue") || s.contains("sound")) { return .mixAudio }
        if s.contains("music") || s.contains("score") || s.contains("soundtrack") { return .composeMusic(mood: nil) }
        if s.contains("continuity") || s.contains("quality control") || s.contains(" qc") { return .qualityControl }
        if s.contains("export") || s.contains("render the film") {
            let res = ["4k", "2160p", "1080p", "720p"].first { s.contains($0) }
            let codec = ["hevc", "h.265", "h265", "h.264", "h264", "prores"].first { s.contains($0) }
            return .export(resolution: res, codec: codec)
        }
        if s.contains("digital actor") || s.contains("new actor") || s.contains("cast ") {
            return .createDigitalActor(name: Self.capture(#"(?:named|called) ([A-Za-z' -]+)"#, in: t))
        }
        return .unknown(raw)
    }

    static func takeReference(_ s: String) -> ProductionIntent.TakeReference {
        if let n = sceneNumber(s) { return .scene(n) }
        if s.contains("just filmed") || s.contains("last take") || s.contains("just recorded") || s.contains("this scene") { return .lastRecorded }
        return .lastRecorded
    }

    static func sceneNumber(_ s: String) -> Int? {
        capture(#"scene (\d+)"#, in: s).flatMap { Int($0) }
    }

    static func adaptationMode(_ s: String) -> AdaptationMode {
        if s.contains("christmas") || s.contains("holiday") { return .christmasHoliday }
        if s.contains("sequel") { return .sequel }
        if s.contains("prequel") { return .prequel }
        if s.contains("spin-off") || s.contains("spinoff") { return .spinOff }
        if s.contains("alternate universe") { return .alternateUniverse }
        if s.contains("modern") { return .modernReimagining }
        if s.contains("series") || s.contains("tv") || s.contains("show") || s.contains("episode") { return .television }
        if s.contains("movie") || s.contains("film") { return .featureFilm }
        if s.contains("faithful") { return .faithful }
        return .featureFilm
    }

    static func quoted(_ s: String) -> String? { capture(#"[\"“]([^\"”]+)[\"”]"#, in: s) }

    static func capture(_ pattern: String, in s: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1,
              m.range(at: 1).location != NSNotFound else { return nil }
        return ns.substring(with: m.range(at: 1))
    }
}

extension String {
    var capitalizedName: String {
        split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
}
