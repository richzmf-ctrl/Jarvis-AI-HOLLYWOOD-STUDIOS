import Foundation

/// Deterministic script breakdown: scenes, characters, locations, props, wardrobe, VFX
/// requirements, emotional beats and live-action vs. digital production requirements.
/// This is rule-based analysis (no generative model), so its output is reproducible and
/// verifiable; JARVIS's local language model can refine it but is not required.
public struct BreakdownResult: Sendable {
    public var scenes: [SceneRecord]
    public var characters: [CharacterProfile]
    public var locations: [LocationRecord]
    public var totalEstimatedSeconds: Int { scenes.reduce(0) { $0 + $1.estimatedSeconds } }
    public var totalPageEighths: Int { scenes.reduce(0) { $0 + $1.pageEighths } }
}

public struct SceneBreakdownEngine {
    /// Characters the owner performs on camera (live action). Everyone else becomes a digital co-star.
    public var ownerCharacters: Set<String>
    public init(ownerCharacters: Set<String> = []) { self.ownerCharacters = Set(ownerCharacters.map { $0.uppercased() }) }

    public static let propLexicon = ["phone", "stopwatch", "whistle", "towel", "goggles", "swim cap", "kickboard", "medal",
        "trophy", "mistletoe", "ornament", "gift", "present", "wreath", "candle", "letter", "photo", "photograph",
        "coffee", "mug", "cocoa", "hot chocolate", "laptop", "backpack", "keys", "car", "bag", "duffel", "book",
        "starting block", "lane rope", "scoreboard", "clipboard", "snow globe", "scarf", "christmas tree", "lights",
        "fairy lights", "card", "ticket", "ring", "guitar", "camera", "bottle", "glass", "champagne", "sled", "skates"]
    static let nonPropWords: Set<String> = ["UNDERWATER", "CONTINUOUS", "LATER", "BEAT", "POV", "ANGLE", "CLOSE", "WIDE", "INSERT",
        "MOMENTS", "SUPER", "TITLE", "SLOW MOTION", "FLASHBACK", "MONTAGE", "BACK TO SCENE", "SERIES OF SHOTS", "END"]
    public static let wardrobeLexicon = ["jacket", "hoodie", "sweater", "jumper", "scarf", "beanie", "coat", "suit", "tux",
        "tuxedo", "tie", "swimsuit", "jammers", "speedo", "trunks", "parka", "robe", "pajamas", "uniform", "dress",
        "boots", "gloves", "mittens", "cap", "team jacket", "letterman", "christmas sweater"]
    public static let vfxLexicon: [(String, String)] = [("snow", "snowfall / snow cover"), ("snowing", "snowfall"),
        ("rain", "rain"), ("underwater", "underwater photography or underwater composite"), ("window", "virtual window plate"),
        ("fireworks", "fireworks"), ("explosion", "explosion"), ("breath", "visible breath (cold)"), ("frost", "frost on glass"),
        ("christmas lights", "practical/virtual Christmas lights"), ("fairy lights", "practical/virtual lights"),
        ("crowd", "crowd extension"), ("stands", "crowd in stands"), ("skyline", "set extension skyline"),
        ("dive", "dive / splash — water simulation or practical"), ("splash", "water splash"), ("fog", "fog/atmosphere"),
        ("flashback", "flashback grade"), ("night sky", "sky replacement"), ("stars", "sky replacement")]
    public static let emotionLexicon: [(String, [String])] = [
        ("romantic tension", ["stare", "lingers", "close", "breath", "lips", "almost", "mistletoe", "touch", "kiss", "heart"]),
        ("rivalry", ["race", "beat", "faster", "compete", "glare", "rival", "win", "lose", "challenge", "smirk"]),
        ("vulnerability", ["afraid", "fear", "tears", "cry", "quiet", "alone", "confess", "truth", "scared", "sorry"]),
        ("joy", ["laugh", "smile", "grin", "celebrate", "cheer", "hug", "dance"]),
        ("conflict", ["shout", "angry", "slam", "storm", "argue", "furious", "push"]),
        ("ambition", ["championship", "future", "scholarship", "record", "olympic", "trials", "prove"])]

    public func breakdown(_ sp: Screenplay, projectID: String, sourceDocumentID: String? = nil) -> BreakdownResult {
        struct Working { var heading: String; var number: String?; var action: [String] = []; var speakers: [String] = []
            var dialogueLines = 0; var lineEstimate = 0 }
        var working: [Working] = []
        var currentSpeaker: String?
        for el in sp.elements {
            switch el {
            case .sceneHeading(let h, let n): working.append(Working(heading: h, number: n, lineEstimate: 2))
            case .action(let a):
                if working.isEmpty { working.append(Working(heading: "UNTITLED OPENING", number: nil)) }
                working[working.count - 1].action.append(a)
                working[working.count - 1].lineEstimate += Self.wrapLines(a, width: 60) + 1
            case .character(let name, _, _):
                if working.isEmpty { working.append(Working(heading: "UNTITLED OPENING", number: nil)) }
                let n = Self.normaliseName(name)
                currentSpeaker = n
                if !working[working.count - 1].speakers.contains(n) { working[working.count - 1].speakers.append(n) }
                working[working.count - 1].lineEstimate += 1
            case .dialogue(let d):
                guard !working.isEmpty, currentSpeaker != nil else { continue }
                working[working.count - 1].dialogueLines += 1
                working[working.count - 1].lineEstimate += Self.wrapLines(d, width: 35) + 1
            case .parenthetical: if !working.isEmpty { working[working.count - 1].lineEstimate += 1 }
            case .transition: if !working.isEmpty { working[working.count - 1].lineEstimate += 2 }
            default: break
            }
        }
        let allSpeakers = Set(working.flatMap { $0.speakers })

        var scenes: [SceneRecord] = []
        var charScenes: [String: [Int]] = [:]
        var charLines: [String: Int] = [:]
        for (idx, w) in working.enumerated() {
            let number = Int(w.number ?? "") ?? (idx + 1)
            let (ie, loc, tod) = Self.parseHeading(w.heading)
            let actionText = w.action.joined(separator: "\n")
            let lower = actionText.lowercased()
            // Characters present = speakers + speaking characters mentioned in action.
            var present = w.speakers
            for name in allSpeakers.sorted() where !present.contains(name) {
                if Self.mentions(actionText, name: name) { present.append(name) }
            }
            for c in present { charScenes[c, default: []].append(number) }
            var props = Self.propLexicon.filter { Self.containsWord(lower, $0) }
            // Fountain convention: CAPITALISED words in action call out props/sounds.
            for caps in Self.capitalisedTokens(actionText) where caps.count > 2 && !Self.nonPropWords.contains(caps)
                && !caps.split(separator: " ").contains(where: { word in allSpeakers.contains { $0.split(separator: " ").contains(word) } }) {
                let p = caps.lowercased(); if !props.contains(p) { props.append(p) }
            }
            let wardrobe = Self.wardrobeLexicon.filter { Self.containsWord(lower, $0) }
            var vfx = Self.vfxLexicon.filter { Self.containsWord(lower + " " + w.heading.lowercased(), $0.0) }.map { $0.1 }
            vfx = Array(NSOrderedSet(array: vfx)) as? [String] ?? vfx
            let beat = Self.emotionalBeat(lower + " " + w.heading.lowercased())
            let eighths = max(1, Int((Double(w.lineEstimate) / 55.0 * 8.0).rounded()))
            let seconds = Int(Double(eighths) / 8.0 * 60.0)
            let ownerIn = present.contains { ownerCharacters.contains($0) }
            let othersIn = present.contains { !ownerCharacters.contains($0) }
            scenes.append(SceneRecord(projectID: projectID, number: number, heading: w.heading, intExt: ie, location: loc,
                                      timeOfDay: tod, characters: present, speakingCharacters: w.speakers,
                                      dialogueLineCount: w.dialogueLines,
                                      actionSummary: String(actionText.replacingOccurrences(of: "\n", with: " ").prefix(280)),
                                      props: props, wardrobeNotes: wardrobe, vfxNotes: vfx, emotionalBeat: beat,
                                      pageEighths: eighths, estimatedSeconds: seconds,
                                      requiresLiveAction: ownerIn, requiresDigitalCoStar: othersIn && !ownerCharacters.isEmpty,
                                      sourceDocumentID: sourceDocumentID))
        }

        // Dialogue line counts per character.
        var currentChar: String?
        for el in sp.elements {
            if case .character(let n, _, _) = el { currentChar = Self.normaliseName(n) }
            if case .dialogue = el, let c = currentChar { charLines[c, default: 0] += 1 }
            if case .sceneHeading = el { currentChar = nil }
        }

        // Relationships by shared scenes.
        var characters: [CharacterProfile] = []
        let names = charScenes.keys.sorted { (charScenes[$0]!.count, $1) > (charScenes[$1]!.count, $0) }
        for name in names {
            let mine = Set(charScenes[name]!)
            var rels: [CharacterProfile.Relationship] = []
            for other in names where other != name {
                let shared = mine.intersection(charScenes[other]!).count
                if shared > 0 { rels.append(.init(otherCharacter: other, kind: "shares scenes", sharedScenes: shared)) }
            }
            rels.sort { $0.sharedScenes > $1.sharedScenes }
            characters.append(CharacterProfile(projectID: projectID, name: name,
                                               relationships: rels,
                                               performer: ownerCharacters.contains(name) ? .liveActionUser : (ownerCharacters.isEmpty ? .unassigned : .digitalActor),
                                               firstAppearanceScene: charScenes[name]!.min(), sceneCount: mine.count,
                                               dialogueLineCount: charLines[name] ?? 0))
        }

        // Locations.
        var locMap: [String: LocationRecord] = [:]
        var order: [String] = []
        for s in scenes {
            let key = s.location
            if locMap[key] == nil { locMap[key] = LocationRecord(projectID: projectID, name: key, intExt: s.intExt); order.append(key) }
            locMap[key]!.sceneNumbers.append(s.number)
            if !s.timeOfDay.isEmpty && !locMap[key]!.timesOfDay.contains(s.timeOfDay) { locMap[key]!.timesOfDay.append(s.timeOfDay) }
            if locMap[key]!.intExt != s.intExt { locMap[key]!.intExt = .both }
        }
        return BreakdownResult(scenes: scenes, characters: characters, locations: order.map { locMap[$0]! })
    }

    // MARK: Helpers

    public static func parseHeading(_ h: String) -> (IntExt, String, String) {
        var s = h.uppercased().trimmingCharacters(in: .whitespaces)
        var ie = IntExt.unknown
        for (prefix, value) in [("INT./EXT.", IntExt.both), ("INT/EXT", .both), ("I/E.", .both), ("I/E", .both),
                                ("INT.", .interior), ("EXT.", .exterior), ("EST.", .exterior), ("INT ", .interior), ("EXT ", .exterior)] {
            if s.hasPrefix(prefix) { ie = value; s = String(s.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces); break }
        }
        var tod = ""
        if let r = s.range(of: " - ", options: .backwards) {
            tod = String(s[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            s = String(s[..<r.lowerBound])
        }
        return (ie, s.trimmingCharacters(in: CharacterSet(charactersIn: " -.")), tod)
    }

    static func normaliseName(_ n: String) -> String {
        n.uppercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .whitespaces)
    }

    static func wrapLines(_ s: String, width: Int) -> Int {
        s.components(separatedBy: "\n").reduce(0) { $0 + max(1, Int((Double($1.count) / Double(width)).rounded(.up))) }
    }

    static func containsWord(_ text: String, _ word: String) -> Bool {
        text.range(of: "\\b" + NSRegularExpression.escapedPattern(for: word) + "s?\\b", options: .regularExpression) != nil
    }

    static func mentions(_ action: String, name: String) -> Bool {
        // Match first name case-insensitively as a whole word ("OLIVER FOWLER" -> "Oliver").
        let first = name.split(separator: " ").first.map(String.init) ?? name
        return action.range(of: "\\b" + NSRegularExpression.escapedPattern(for: first) + "\\b",
                            options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func capitalisedTokens(_ s: String) -> [String] {
        DocumentImporter.matches(#"\b[A-Z][A-Z'\-]{2,}(?: [A-Z][A-Z'\-]{2,})*\b"#, in: s)
            .filter { $0.range(of: "[a-z]", options: .regularExpression) == nil }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !["INT", "EXT", "THE", "AND", "CONT'D", "V.O", "O.S"].contains($0) }
    }

    static func emotionalBeat(_ lower: String) -> String? {
        var best: (String, Int)?
        for (label, words) in emotionLexicon {
            let score = words.filter { containsWord(lower, $0) }.count
            if score > 0 && score > (best?.1 ?? 0) { best = (label, score) }
        }
        return best?.0
    }
}
