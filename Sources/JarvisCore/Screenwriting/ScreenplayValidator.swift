import Foundation

public enum ScreenplayLength: String, Codable, CaseIterable, Sendable {
    case short = "Short", episodeHalfHour = "10–30 min episode", episodeHour = "45–60 min episode", feature = "90–105 min feature",
         extendedFeature = "Extended feature", holidaySpecial = "Holiday special"
    public var minutes: ClosedRange<Int> {
        switch self {
        case .short: return 3...20; case .episodeHalfHour: return 10...30; case .episodeHour: return 45...60
        case .feature: return 90...105; case .extendedFeature: return 110...150; case .holidaySpecial: return 40...60
        }
    }
    public var requiresThreeActs: Bool { [.feature, .extendedFeature, .episodeHour, .holidaySpecial].contains(self) }
}

public struct ScreenplayValidation: Sendable {
    public struct Issue: Equatable, Sendable { public var check: String; public var detail: String }
    public var scenes: Int
    public var pages: Double            // standard-format page estimate (≈ 1 min each)
    public var effectivePages: Double   // excluding repeated/padded text
    public var estimatedMinutes: Double { effectivePages }
    public var actsFound: [String]
    public var dialogueLines: Int
    public var speakingCharacters: Int
    public var duplicateRatio: Double
    public var issues: [Issue]
    public var passed: Bool { issues.isEmpty }
    public var report: String {
        var s = "Screenplay validation: \(passed ? "PASS" : "FAIL")\n"
        s += String(format: "Scenes: %d · Pages: %.1f (effective %.1f) · Estimated runtime: %.0f min · Dialogue lines: %d · Speaking characters: %d · Duplicate text: %.1f%%\n",
                    scenes, pages, effectivePages, estimatedMinutes, dialogueLines, speakingCharacters, duplicateRatio * 100)
        s += "Acts: \(actsFound.isEmpty ? "none marked" : actsFound.joined(separator: ", "))\n"
        for i in issues { s += "✗ \(i.check): \(i.detail)\n" }
        return s
    }
}

/// Checks that a screenplay is complete: acts, real scenes, arcs, runtime, ending, numbering, no placeholders,
/// and no padding. Repeated text is not counted toward runtime.
public enum ScreenplayValidator {
    static let placeholderPatterns = ["TODO", "TBD", "[INSERT", "PLACEHOLDER", "LOREM IPSUM", "XXX", "(MORE TO COME)", "[SCENE", "TO BE WRITTEN", "[DIALOGUE", "[ACTION", "..."]

    /// Standard screenplay page model: 55 lines/page; action wraps at 60 chars, dialogue at 35, cues and headings 1 line + spacing.
    static func lines(_ el: ScriptElement) -> Double {
        func wrap(_ s: String, _ w: Int) -> Double { Double(max(1, s.split(separator: "\n").reduce(0) { $0 + Int((Double($1.count) / Double(w)).rounded(.up)) })) }
        switch el {
        case .sceneHeading: return 3
        case .action(let a): return wrap(a, 60) + 1
        case .character: return 1
        case .parenthetical(let p): return wrap(p, 25)
        case .dialogue(let d): return wrap(d, 35) + 1
        case .transition, .centered: return 2
        case .lyric(let l): return wrap(l, 35) + 1
        default: return 0
        }
    }

    public static func validate(_ text: String, length: ScreenplayLength) -> ScreenplayValidation {
        let sp = FountainParser.parse(text)
        var issues: [ScreenplayValidation.Issue] = []
        // Scenes
        var scenes: [[ScriptElement]] = [], current: [ScriptElement]? = nil
        var acts: [String] = []
        var sceneNumbers: [String] = []
        for el in sp.elements {
            switch el {
            case .sceneHeading(_, let n): if let c = current { scenes.append(c) }; current = [el]; if let n { sceneNumbers.append(n) }
            case .section(let t, _): if t.uppercased().contains("ACT") { acts.append(t.trimmingCharacters(in: .whitespaces)) }
            default: current?.append(el)
            }
            if case .centered(let t) = el, t.uppercased().hasPrefix("ACT ") { acts.append(t) }
            if case .transition(let t) = el, t.uppercased().hasPrefix("END OF ACT") { acts.append(t) }
        }
        if let c = current { scenes.append(c) }
        // Duplicate / padding detection over dialogue and action lines (8-word shingles).
        var shingleCount: [String: Int] = [:], totalShingles = 0
        var lineCount: [String: Int] = [:]
        for el in sp.elements {
            let s: String
            switch el { case .dialogue(let d): s = d; case .action(let a): s = a; default: continue }
            let w = s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            if w.count >= 4 { lineCount[w.joined(separator: " "), default: 0] += 1 }
            if w.count >= 8 { for i in 0...(w.count - 8) { shingleCount[w[i..<(i + 8)].joined(separator: " "), default: 0] += 1; totalShingles += 1 } }
        }
        let dupShingles = shingleCount.values.reduce(0) { $0 + max(0, $1 - 1) }
        let dupRatio = totalShingles == 0 ? 0 : Double(dupShingles) / Double(totalShingles)
        // Pages: count each repeated line/scene only once for the effective runtime.
        var seen = Set<String>(), seenScenes = Set<String>()
        var pages = 0.0, effective = 0.0
        for sc in scenes {
            let key = sc.map { "\($0)" }.joined(separator: "|")
            let duplicateScene = !seenScenes.insert(key).inserted
            for el in sc {
                let l = lines(el)
                pages += l / 55
                if duplicateScene { continue }
                var text = ""
                switch el { case .dialogue(let d): text = d; case .action(let a): text = a; default: break }
                let norm = text.lowercased().split { !$0.isLetter }.joined(separator: " ")
                if norm.split(separator: " ").count >= 4 && !seen.insert(norm).inserted { continue }
                effective += l / 55
            }
        }
        var dialogueLines = 0, speakers: [String: Int] = [:], lastSpeaker = ""
        var sceneIndexOfSpeaker: [String: [Int]] = [:]
        for (i, sc) in scenes.enumerated() {
            var hasAction = false, hasDialogue = false
            for el in sc {
                switch el {
                case .action(let a) where a.trimmingCharacters(in: .whitespaces).count > 3: hasAction = true
                case .character(let n, _, _): lastSpeaker = n.uppercased(); sceneIndexOfSpeaker[lastSpeaker, default: []].append(i)
                case .dialogue: hasDialogue = true; dialogueLines += 1; speakers[lastSpeaker, default: 0] += 1
                default: break
                }
            }
            if !hasAction && !hasDialogue { issues.append(.init(check: "Empty scene", detail: "Scene \(i + 1) has no action or dialogue")) }
        }
        let scenesWithDialogue = scenes.filter { $0.contains { if case .dialogue = $0 { return true }; return false } }.count
        if !scenes.isEmpty && Double(scenesWithDialogue) / Double(scenes.count) < 0.5 {
            issues.append(.init(check: "Dialogue", detail: "Only \(scenesWithDialogue)/\(scenes.count) scenes contain dialogue"))
        }
        // Acts
        if length.requiresThreeActs {
            let joined = acts.joined(separator: " ").uppercased()
            for (name, keys) in [("Act One", ["ACT ONE", "ACT I ", "ACT 1"]), ("Act Two", ["ACT TWO", "ACT II", "ACT 2"]), ("Act Three", ["ACT THREE", "ACT III", "ACT 3"])]
                where !keys.contains(where: { (joined + " ").contains($0) }) {
                issues.append(.init(check: "Acts", detail: "\(name) is missing (mark acts with Fountain sections, e.g. '# ACT ONE')"))
            }
        }
        // Runtime
        let target = length.minutes
        if effective < Double(target.lowerBound) * 0.95 {
            issues.append(.init(check: "Runtime", detail: String(format: "Estimated %.0f min; target is %d–%d min", effective, target.lowerBound, target.upperBound)))
        } else if effective > Double(target.upperBound) * 1.15 {
            issues.append(.init(check: "Runtime", detail: String(format: "Estimated %.0f min exceeds the %d–%d min target", effective, target.lowerBound, target.upperBound)))
        }
        if dupRatio > 0.05 { issues.append(.init(check: "Padding", detail: String(format: "%.1f%% of the text is repeated; repeated material is not counted as runtime", dupRatio * 100))) }
        for (line, n) in lineCount where n > 3 { issues.append(.init(check: "Repetition", detail: "\"\(line.prefix(50))\" appears \(n) times")); break }
        // Ending
        let tail = sp.elements.suffix(6).map { "\($0)".uppercased() }.joined()
        if !(tail.contains("FADE OUT") || tail.contains("THE END") || tail.contains("END CREDITS") || tail.contains("FADE TO BLACK") || tail.contains("CUT TO BLACK")) {
            issues.append(.init(check: "Ending", detail: "The screenplay does not reach an ending (no FADE OUT / THE END)"))
        }
        // Arcs: the two leads must appear in the final 15 % of scenes.
        let leads = speakers.sorted { $0.value > $1.value }.prefix(2).map(\.key)
        let finalStart = Int(Double(scenes.count) * 0.85)
        for lead in leads where !(sceneIndexOfSpeaker[lead] ?? []).contains(where: { $0 >= finalStart }) {
            issues.append(.init(check: "Character arc", detail: "\(lead) (a lead) does not appear in the final act — arc unresolved"))
        }
        // Numbering
        if !sceneNumbers.isEmpty {
            let nums = sceneNumbers.compactMap { Int($0.filter(\.isNumber)) }
            if nums != Array(1...max(1, nums.count)) { issues.append(.init(check: "Scene numbers", detail: "Scene numbers are not complete and sequential")) }
        }
        // Placeholders
        let upper = text.uppercased()
        for p in placeholderPatterns where p != "..." && upper.contains(p) { issues.append(.init(check: "Placeholder", detail: "Contains placeholder text '\(p)'")) }
        if scenes.isEmpty { issues.append(.init(check: "Scenes", detail: "No scenes found")) }
        return ScreenplayValidation(scenes: scenes.count, pages: pages, effectivePages: effective, actsFound: acts, dialogueLines: dialogueLines,
                                    speakingCharacters: speakers.count, duplicateRatio: dupRatio, issues: issues)
    }
}
