import Foundation

public enum AdaptationMode: String, Codable, CaseIterable, Sendable {
    case faithful, featureFilm, television, christmasHoliday, modernReimagining, genreTransformation,
         alternateUniverse, sequel, prequel, spinOff
    public var displayName: String {
        switch self {
        case .faithful: return "Faithful adaptation"
        case .featureFilm: return "Feature film adaptation"
        case .television: return "Television adaptation"
        case .christmasHoliday: return "Christmas holiday adaptation"
        case .modernReimagining: return "Modern reimagining"
        case .genreTransformation: return "Genre transformation"
        case .alternateUniverse: return "Alternate universe"
        case .sequel: return "Sequel"
        case .prequel: return "Prequel"
        case .spinOff: return "Spin-off"
        }
    }
    /// Structural template: acts and their share of runtime.
    public var actShares: [(String, Double)] {
        switch self {
        case .television: return [("Teaser", 0.08), ("Act One", 0.23), ("Act Two", 0.23), ("Act Three", 0.23), ("Act Four", 0.23)]
        default: return [("Act One — Setup", 0.25), ("Act Two A — Rising Action", 0.25),
                         ("Act Two B — Complications", 0.25), ("Act Three — Climax & Resolution", 0.25)]
        }
    }
}

/// Result of checking an adaptation text against locked canon.
public struct CanonReport: Equatable, Sendable {
    public struct Violation: Equatable, Sendable {
        public let elementID: String
        public let statement: String
        public let missingTerms: [String]
        public let forbiddenTermsFound: [String]
    }
    public var checked: Int
    public var violations: [Violation]
    public var unverifiedElements: [String]   // locked by owner but not yet verified in an imported source
    public var passed: Bool { violations.isEmpty }

    public func markdown(title: String) -> String {
        var s = "# Canon Preservation Report — \(title)\n\nChecked \(checked) locked canon elements.\n\n"
        s += passed ? "**Result: PASS** — no locked canon was contradicted or dropped.\n\n" : "**Result: FAIL** — \(violations.count) violation(s).\n\n"
        for v in violations {
            s += "- ✗ \(v.statement)\n"
            if !v.missingTerms.isEmpty { s += "  - missing: \(v.missingTerms.joined(separator: ", "))\n" }
            if !v.forbiddenTermsFound.isEmpty { s += "  - contradicted by: \(v.forbiddenTermsFound.joined(separator: ", "))\n" }
        }
        if !unverifiedElements.isEmpty {
            s += "\n## Not yet verified against the original source\n\nThese were provided by the owner and are enforced, but have not been matched to an imported EPUB/screenplay yet:\n\n"
            s += unverifiedElements.map { "- \($0)" }.joined(separator: "\n") + "\n"
        }
        return s
    }
}

/// CANON LOCK: protects essential storylines, identities, relationships and moments.
public struct CanonLock {
    public var elements: [CanonElement]
    public init(elements: [CanonElement]) { self.elements = elements }

    public func check(adaptationText: String) -> CanonReport {
        let lower = adaptationText.lowercased()
        var violations: [CanonReport.Violation] = []
        let locked = elements.filter { $0.locked }
        for e in locked {
            let missing = e.requiredTerms.filter { !lower.contains($0.lowercased()) }
            let forbidden = e.forbiddenTerms.filter { lower.contains($0.lowercased()) }
            if !missing.isEmpty || !forbidden.isEmpty {
                violations.append(.init(elementID: e.id, statement: e.statement, missingTerms: missing, forbiddenTermsFound: forbidden))
            }
        }
        return CanonReport(checked: locked.count, violations: violations,
                           unverifiedElements: locked.filter { !$0.verifiedAgainstSource }.map { $0.statement })
    }

    /// Marks canon elements whose required terms all appear in an imported original source as verified.
    public func verified(against sourceText: String) -> [CanonElement] {
        let lower = sourceText.lowercased()
        return elements.map { e in
            var e = e
            if !e.requiredTerms.isEmpty && e.requiredTerms.allSatisfy({ lower.contains($0.lowercased()) }) { e.verifiedAgainstSource = true }
            return e
        }
    }

    /// Screens a proposed change: rejects it if it would remove or contradict locked canon.
    public func screen(decision: AdaptationDecision) -> AdaptationDecision {
        var d = decision
        let lower = decision.summary.lowercased() + " " + decision.rationale.lowercased()
        let removalVerbs = ["remove", "delete", "cut", "replace", "drop", "rewrite as", "change gender", "make female", "kill off"]
        // A removal verb only conflicts when a locked term follows it within the same clause (≤ 60 chars).
        func targets(_ term: String) -> Bool {
            for verb in removalVerbs {
                var search = lower.startIndex..<lower.endIndex
                while let r = lower.range(of: verb, range: search) {
                    let windowEnd = lower.index(r.upperBound, offsetBy: 60, limitedBy: lower.endIndex) ?? lower.endIndex
                    let clause = lower[r.upperBound..<windowEnd].split(whereSeparator: { ".;".contains($0) }).first.map(String.init) ?? ""
                    if clause.contains(term.lowercased()) { return true }
                    search = r.upperBound..<lower.endIndex
                }
            }
            return false
        }
        for e in elements where e.locked {
            let removes = e.requiredTerms.contains { targets($0) }
            let contradicts = e.forbiddenTerms.contains { lower.contains($0.lowercased()) }
            if removes || contradicts { d.canonConflicts.append(e.statement) }
        }
        if !d.canonConflicts.isEmpty { d.status = .rejected }
        return d
    }
}

/// Builds a structural adaptation plan from source chapters (prose) or an existing screenplay.
public struct AdaptationPlanner {
    public init() {}

    public struct Sequence: Equatable, Sendable {
        public var act: String
        public var title: String
        public var sourceChapters: [String]
        public var targetMinutes: Double
    }

    public func plan(chapters: [ImportedDocument.Chapter], mode: AdaptationMode, runtimeMinutes: Double) -> [Sequence] {
        guard !chapters.isEmpty else { return [] }
        let weights = chapters.map { Double(max(1, $0.text.split { $0.isWhitespace }.count)) }
        let total = weights.reduce(0, +)
        let acts = mode.actShares
        var sequences = acts.map { Sequence(act: $0.0, title: $0.0, sourceChapters: [], targetMinutes: runtimeMinutes * $0.1) }
        var boundaries: [Double] = []
        var acc = 0.0
        for a in acts { acc += a.1; boundaries.append(acc) }
        var cumulative = 0.0
        for (i, ch) in chapters.enumerated() {
            let midpoint = (cumulative + weights[i] / 2) / total
            cumulative += weights[i]
            let actIndex = boundaries.firstIndex { midpoint <= $0 } ?? acts.count - 1
            sequences[actIndex].sourceChapters.append(ch.title)
        }
        return sequences
    }

    /// Simple extractive summary: first sentence of each paragraph, ranked by character-name density.
    public func summarise(_ text: String, characterNames: [String], maxSentences: Int = 8) -> String {
        let sentences = text.replacingOccurrences(of: "\n", with: " ")
            .components(separatedBy: CharacterSet(charactersIn: ".!?")).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.count > 20 }
            .reduce(into: [String]()) { acc, s in if !acc.contains(s) { acc.append(s) } }   // books repeat refrains; summaries shouldn't
        let scored = sentences.enumerated().map { (i, s) -> (Int, String, Int) in
            let score = characterNames.reduce(0) { $0 + (s.range(of: $1, options: .caseInsensitive) != nil ? 2 : 0) } + (i < 3 ? 1 : 0)
            return (i, s, score)
        }
        let top = scored.sorted { $0.2 != $1.2 ? $0.2 > $1.2 : $0.0 < $1.0 }.prefix(maxSentences).sorted { $0.0 < $1.0 }
        return top.map { $0.1 + "." }.joined(separator: " ")
    }
}
