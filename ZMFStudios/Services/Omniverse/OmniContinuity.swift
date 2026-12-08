import Foundation
import SwiftData

struct OmniContinuityIssue: Identifiable, Hashable {
    let id = UUID()
    let category: ConflictCategory
    let severity: ConflictSeverity
    let detail: String
    let subjectCode: String
}

struct OmniContinuityReport: Identifiable {
    let id = UUID()
    let productionCode: String
    let universeCode: String
    var issues: [OmniContinuityIssue]
    var blockers: [OmniContinuityIssue] { issues.filter { $0.severity == .blocker } }
    var checkedAt = Date()
    let engine = "Omniverse Continuity AI (rule-based canon checks, on-device)"
}

/// Runs before any screenplay is approved. Checks the script against established canon and records conflicts.
/// It never edits canon or the screenplay itself: contradictions become conflict reports, documented revisions
/// or a clearly identified alternate timeline — always by explicit action.
@MainActor
enum OmniContinuity {
    static let powerWords = ["superpower", "super power", "telekinesis", "telepathy", "teleport", "magic", "spell", "sorcery", "portal",
                             "levitat", "invisible", "shape-shift", "shapeshift", "immortal", "flies into the sky", "laser eyes",
                             "super strength", "superhuman", "curse", "resurrect", "time travel", "superhero", "mutant", "glowing hands"]
    static let flashbackWords = ["flashback", "memory", "years earlier", "years ago", "dream", "photograph of", "video of", "in memoriam", "funeral"]

    static func check(_ p: Production, _ ctx: ModelContext) -> OmniContinuityReport {
        if !p.isRegistered { UniverseRegistrar.register(p, ctx) }
        var issues: [OmniContinuityIssue] = []
        func add(_ c: ConflictCategory, _ s: ConflictSeverity, _ d: String, _ subject: String = "") {
            issues.append(.init(category: c, severity: s, detail: d, subjectCode: subject))
        }
        let script = ScreenplayAssembler.fountain(for: p)
        let lower = script.lowercased()
        let universe = Omni.universe(p.universeCode, ctx)
        let isAlternate = universe?.universeKind == .alternateTimeline
        let chars = Omni.characters(ctx)
        let rels = Omni.relationships(ctx)
        let year = p.inUniverseYear

        // Non-canon material never creates conflicts; it is checked only for rights.
        if !p.canon.createsCanon {
            add(.history, .note, "\(p.canon.rawValue): references its parent and creates no canon.")
        }

        // Rights
        if p.rightsStatus.isRestricted || universe?.rightsStatus.isRestricted == true {
            add(.rights, .warning, "Third-party or unverified-rights material: private development only. Export, publishing and autonomous use stay locked until rights are recorded.", p.universeCode)
        }

        guard p.canon.createsCanon else { return OmniContinuityReport(productionCode: p.omniCode, universeCode: p.universeCode, issues: issues) }

        let sentences = TextUtils.sentences(script)
        for sc in p.characters {
            guard let code = sc.omniCharacterCode, let c = chars.first(where: { $0.code == code }) else { continue }
            let name = sc.name.lowercased()
            let lines = sentences.filter { $0.lowercased().contains(name) }

            // Deaths
            if c.status == .deceased && !isAlternate && c.deathProductionCode != p.omniCode {
                let inFlashback = flashbackWords.contains { lower.contains($0) }
                let before = (year != nil && c.deathYear != nil && year! < c.deathYear!)
                if before {
                    add(.death, .note, "\(c.name) appears before their established death (\(c.deathYear!)). Consistent with canon.", c.code)
                } else if inFlashback {
                    add(.death, .warning, "\(c.name) died in \(c.deathProductionCode ?? "an earlier production"). The script contains flashback/memory language — confirm every appearance is a flashback.", c.code)
                } else {
                    add(.death, .blocker, "\(c.name) (\(c.code)) is deceased in established canon (\(c.deathProductionCode ?? "earlier production")\(c.deathYear.map { ", year \($0)" } ?? "")). Returning them contradicts canon.", c.code)
                }
            }
            // Ages
            if let y = year, let b = c.birthYear, let range = CastingDirector.parseAge(sc.ageRange) {
                let age = y - b
                if age < range.lowerBound - 2 || age > range.upperBound + 2 {
                    add(.age, .warning, "\(c.name) would be \(age) in year \(y) (born \(b)) but the role is written as \(sc.ageRange).", c.code)
                }
            }
            // Powers
            if universe?.allowsPowers == true {
                for w in powerWords where lines.contains(where: { $0.lowercased().contains(w) }) && !c.powers.contains(where: { $0.lowercased().contains(w) }) {
                    add(.powers, .warning, "\(c.name) is associated with “\(w)”, which is not among their established powers \(c.powers.isEmpty ? "(none)" : c.powers.joined(separator: ", ")). Approve to record it as a new power via a documented revision.", c.code)
                }
            }
            // Crossovers: a character from another universe needs a planned crossover.
            if c.universeCode != p.universeCode, c.universeCode != universe?.parentCode {
                let planned = Omni.crossovers(ctx).contains { Set($0.universeCodes).isSuperset(of: [c.universeCode, p.universeCode]) }
                if !planned {
                    add(.crossover, .blocker, "\(c.name) belongs to \(c.universeCode) but appears in \(p.universeCode) with no planned crossover event.", c.code)
                }
            }
        }

        // Universe rules + genre preservation
        if let u = universe {
            let found = powerWords.filter { lower.contains($0) }
            if !u.allowsPowers && !found.isEmpty {
                add(.rules, .blocker, "\(u.name) (\(u.code)) is grounded — \(u.rules.first ?? "no powers"). Detected: \(found.prefix(5).joined(separator: ", ")). Keep the genre, or move the story to an alternate timeline / another universe.", u.code)
            }
            let genres = Set(p.genres)
            if !genres.isEmpty && !u.genreProfile.isEmpty && genres.isDisjoint(with: Set(u.genreProfile)) {
                add(.genre, .warning, "Genre drift: \(p.genres.joined(separator: "/")) inside a \(u.genreProfile.joined(separator: "/")) universe. Connections should strengthen the story, not change what it is.", u.code)
            }
            if !genres.contains("Superhero") && ["superhero", "costumed hero", "secret identity", "supervillain"].contains(where: { lower.contains($0) }) {
                add(.genre, .warning, "Superhero elements in a \(p.genres.joined(separator: "/")) production. Romance remains romance; sports drama remains sports drama.", p.omniCode)
            }
        }

        // Relationships: family claims not in WorldTreeDNA (pairs of cast characters named in one sentence with a family word).
        let familyWords = ["brother", "sister", "father", "mother", "son", "daughter", "husband", "wife", "cousin"]
        let cast = p.characters.compactMap { sc in sc.omniCharacterCode.map { (sc.name.lowercased(), $0) } }
        for s in sentences {
            let l = s.lowercased()
            guard familyWords.contains(where: { l.contains(" \($0)") }) else { continue }
            let present = cast.filter { l.contains($0.0) }
            if present.count >= 2 {
                let a = present[0].1, b = present[1].1
                let known = rels.contains { ($0.fromCode == a && $0.toCode == b) || ($0.fromCode == b && $0.toCode == a) }
                if !known {
                    add(.relationship, .note, "Possible family tie between \(present[0].0.capitalized) and \(present[1].0.capitalized) is not in WorldTreeDNA. Record it if it is canon.", a)
                }
                let contradicts = rels.contains { (($0.fromCode == a && $0.toCode == b) || ($0.fromCode == b && $0.toCode == a)) && $0.relationship == .enemy }
                if contradicts { add(.relationship, .warning, "Established canon records these characters as enemies; the script implies family.", a) }
            }
        }

        // Prior events: events in this universe with later years than the production year involving its characters.
        if let y = year {
            for e in Omni.events(ctx) where e.universeCode == p.universeCode && e.productionCode != p.omniCode {
                if let ey = e.inUniverseYear, ey > y, !Set(e.characterCodes).isDisjoint(with: Set(cast.map(\.1))) {
                    add(.events, .note, "Set before “\(e.title)” (\(ey)). Avoid references to its outcome.", e.code)
                }
            }
        }

        // Timeline placement: prerequisites released later than this production.
        if let plan = Omni.plan(for: p.omniCode, ctx) {
            for code in plan.prerequisites {
                if let pre = Omni.production(code, ctx), pre.releaseOrder > p.releaseOrder {
                    add(.timeline, .warning, "Prerequisite \(pre.title) (\(code)) is scheduled to release after this production.", code)
                }
            }
        }

        // Locations
        let known = Set(Omni.lore(ctx).filter { $0.universeCode == p.universeCode && $0.loreKind == .location }.map { $0.name.uppercased() })
        let headings = Set(p.sortedEpisodes.flatMap { $0.sortedScenes.map { locationName($0.heading) } }.filter { !$0.isEmpty })
        let fresh = headings.filter { !known.contains($0) }
        if !fresh.isEmpty {
            add(.locations, .note, "\(fresh.count) new location(s) will be registered in \(p.universeCode) on approval: \(fresh.sorted().prefix(4).joined(separator: ", "))\(fresh.count > 4 ? "…" : "").")
        }

        // Unresolved threads
        if let phase = Omni.phases(ctx).first(where: { $0.number == p.phaseNumber }) {
            let open = phase.seeds.filter { !phase.resolvedSeeds.contains($0) }
            if !open.isEmpty { add(.threads, .note, "Unresolved story seeds this phase: \(open.prefix(3).joined(separator: " · "))") }
        }
        return OmniContinuityReport(productionCode: p.omniCode, universeCode: p.universeCode, issues: issues)
    }

    static func locationName(_ heading: String) -> String {
        var h = heading.uppercased()
        for prefix in ["INT./EXT. ", "EXT./INT. ", "INT. ", "EXT. ", "I/E. "] where h.hasPrefix(prefix) { h = String(h.dropFirst(prefix.count)) }
        return h.components(separatedBy: " - ").first?.trimmingCharacters(in: .whitespaces) ?? h
    }

    /// Persists the report as conflict records. Earlier open conflicts for this production are kept and marked superseded.
    @discardableResult
    static func record(_ report: OmniContinuityReport, _ ctx: ModelContext) -> [CanonConflict] {
        for old in Omni.conflicts(for: report.productionCode, ctx) where old.isOpen {
            old.state = ConflictState.dismissed.rawValue
            old.resolvedAt = Date()
            old.resolutionNote = "Superseded by a newer continuity check."
        }
        var out: [CanonConflict] = []
        for i in report.issues where i.severity != .note {
            let c = CanonConflict(code: OmniIDs.misc("CC", ctx), productionCode: report.productionCode, category: i.category, severity: i.severity, detail: i.detail, subjectCode: i.subjectCode)
            ctx.insert(c)
            out.append(c)
        }
        try? ctx.save()
        return out
    }

    static func openBlockers(_ p: Production, _ ctx: ModelContext) -> [CanonConflict] {
        Omni.conflicts(for: p.omniCode, ctx).filter { $0.isOpen && $0.conflictSeverity == .blocker }
    }

    // MARK: Explicit resolutions (each leaves a permanent record)

    static func acknowledge(_ c: CanonConflict, note: String, _ ctx: ModelContext) {
        c.state = ConflictState.acknowledged.rawValue
        c.resolvedAt = Date()
        c.resolutionNote = note
        try? ctx.save()
    }

    /// Resolves a death conflict by documented revision (e.g. the death is revealed to be faked).
    static func reviseDeath(_ c: CanonConflict, explanation: String, _ ctx: ModelContext) {
        guard let ch = Omni.character(c.subjectCode, ctx) else { return }
        Omni.revise(ch.code, field: "lifeStatus", from: ch.lifeStatus, to: LifeStatus.alive.rawValue, reason: explanation, production: c.productionCode, ctx)
        ch.lifeStatus = LifeStatus.alive.rawValue
        c.state = ConflictState.revised.rawValue
        c.resolvedAt = Date()
        c.resolutionNote = explanation
        try? ctx.save()
    }

    /// Plans the missing crossover event so the appearance becomes canon.
    static func planCrossover(_ c: CanonConflict, production p: Production, _ ctx: ModelContext) {
        guard let ch = Omni.character(c.subjectCode, ctx) else { return }
        let x = OmniCrossover(code: OmniIDs.misc("X", ctx), title: "\(ch.name) crosses into \(p.title)", isConvergence: false)
        x.universeCodes = [ch.universeCode, p.universeCode]
        x.phaseNumber = p.phaseNumber
        x.productionCode = p.omniCode
        x.visibility = CanonVisibility.classified.rawValue
        x.summary = "Planned by the director to resolve \(c.code)."
        ctx.insert(x)
        c.state = ConflictState.revised.rawValue
        c.resolvedAt = Date()
        c.resolutionNote = "Crossover \(x.code) planned."
        try? ctx.save()
    }

    /// Moves the production into a clearly identified alternate timeline instead of changing established canon.
    @discardableResult
    static func branchAlternateTimeline(_ p: Production, reason: String, _ ctx: ModelContext) -> OmniUniverse {
        let parent = Omni.universe(p.universeCode, ctx)
        let alt = UniverseRegistrar.makeUniverse(for: p, kind: .alternateTimeline, parent: parent, ctx)
        alt.divergenceNote = reason
        Omni.revise(p.omniCode, field: "universeCode", from: p.universeCode, to: alt.code, reason: "Alternate timeline: \(reason)", production: p.omniCode, ctx)
        // Characters become variants in the new timeline; the prime versions stay untouched.
        for sc in p.characters {
            guard let code = sc.omniCharacterCode, let prime = Omni.character(code, ctx), prime.universeCode == p.universeCode else { continue }
            let v = OmniCharacter(code: OmniIDs.character(ctx), name: prime.name, universeCode: alt.code)
            v.variantOfCode = prime.code
            v.powers = prime.powers
            v.birthYear = prime.birthYear
            v.summary = "Variant of \(prime.name) in \(alt.name)."
            v.firstProductionCode = p.omniCode
            v.appearanceCodes = [p.omniCode]
            ctx.insert(v)
            ctx.insert(OmniRelationship(from: v.code, to: prime.code, kind: .counterpart, establishedIn: p.omniCode))
            prime.appearanceCodes.removeAll { $0 == p.omniCode }
            sc.omniCharacterCode = v.code
        }
        p.universeCode = alt.code
        p.registrationClass = RegistrationClass.alternateTimeline.rawValue
        if let plan = Omni.plan(for: p.omniCode, ctx) {
            plan.registration = RegistrationClass.alternateTimeline.rawValue
            plan.universeCode = alt.code
            plan.method = UniverseRegistrar.method(for: .alternateTimeline, universe: alt, parent: parent, bridge: nil)
            plan.revealedToAudience = true
        }
        for c in Omni.conflicts(for: p.omniCode, ctx) where c.isOpen {
            c.state = ConflictState.alternateTimeline.rawValue
            c.resolvedAt = Date()
            c.resolutionNote = "Production moved to \(alt.code) \(alt.name)."
        }
        try? ctx.save()
        return alt
    }

    /// Called when the director approves the screenplay: writes the production's facts into canon (append-only).
    static func commitCanon(_ p: Production, _ ctx: ModelContext) {
        guard p.canon.createsCanon, p.isRegistered else { return }
        let known = Set(Omni.lore(ctx).filter { $0.universeCode == p.universeCode && $0.loreKind == .location }.map { $0.name.uppercased() })
        let headings = Set(p.sortedEpisodes.flatMap { $0.sortedScenes.map { locationName($0.heading) } }.filter { !$0.isEmpty })
        for h in headings.subtracting(known).sorted() {
            let l = OmniLore(code: OmniIDs.misc("L", ctx), kind: .location, name: h.capitalized, universeCode: p.universeCode)
            l.firstProductionCode = p.omniCode
            ctx.insert(l)
        }
        let codes = p.characters.compactMap(\.omniCharacterCode)
        if !Omni.events(ctx).contains(where: { $0.productionCode == p.omniCode && $0.kind == "Production" }) {
            let e = CanonicalEvent(code: OmniIDs.event(ctx), title: "The events of \(p.title)", universeCode: p.universeCode, productionCode: p.omniCode)
            e.summary = p.logline
            e.inUniverseYear = p.inUniverseYear
            e.characterCodes = codes
            e.kind = "Production"
            ctx.insert(e)
        }
        // Newly used powers are recorded as documented revisions, never silently.
        let script = ScreenplayAssembler.fountain(for: p).lowercased()
        let sentences = TextUtils.sentences(script)
        if Omni.universe(p.universeCode, ctx)?.allowsPowers == true {
            for sc in p.characters {
                guard let code = sc.omniCharacterCode, let c = Omni.character(code, ctx) else { continue }
                let lines = sentences.filter { $0.contains(sc.name.lowercased()) }
                for w in powerWords where lines.contains(where: { $0.contains(w) }) && !c.powers.contains(w) {
                    Omni.revise(c.code, field: "powers", from: c.powers.joined(separator: ", "), to: (c.powers + [w]).joined(separator: ", "),
                                reason: "Established on screen in \(p.title).", production: p.omniCode, ctx)
                    c.powers.append(w)
                }
            }
        }
        try? ctx.save()
    }
}

/// WorldTreeDNA: traversal over fictional relationships only.
@MainActor
enum WorldTree {
    struct Edge: Identifiable, Hashable { let id = UUID(); let kind: RelationshipKind; let other: String; let outgoing: Bool }

    static func edges(of code: String, _ ctx: ModelContext) -> [Edge] {
        Omni.relationships(ctx).compactMap { r in
            if r.fromCode == code { return Edge(kind: r.relationship, other: r.toCode, outgoing: true) }
            if r.toCode == code { return Edge(kind: r.relationship, other: r.fromCode, outgoing: false) }
            return nil
        }
    }

    /// Ancestors (parents, adoptive parents, ancestors, divine ancestors, genetic sources) up to `depth` generations.
    static func ancestors(of code: String, depth: Int = 6, _ ctx: ModelContext) -> [(generation: Int, code: String, kind: RelationshipKind)] {
        let rels = Omni.relationships(ctx)
        let up: Set<RelationshipKind> = [.parent, .adoptiveParent, .ancestor, .divineAncestor, .geneticOrigin]
        var out: [(generation: Int, code: String, kind: RelationshipKind)] = []
        var frontier = [code], seen: Set<String> = [code]
        for g in 1...max(1, depth) {
            var next: [String] = []
            for c in frontier {
                for r in rels where r.toCode == c && up.contains(r.relationship) && !seen.contains(r.fromCode) {
                    out.append((generation: g, code: r.fromCode, kind: r.relationship)); seen.insert(r.fromCode); next.append(r.fromCode)
                }
            }
            frontier = next
            if frontier.isEmpty { break }
        }
        return out
    }

    static func descendants(of code: String, depth: Int = 6, _ ctx: ModelContext) -> [(generation: Int, code: String, kind: RelationshipKind)] {
        let rels = Omni.relationships(ctx)
        let down: Set<RelationshipKind> = [.parent, .adoptiveParent, .ancestor, .divineAncestor, .geneticOrigin]
        var out: [(generation: Int, code: String, kind: RelationshipKind)] = []
        var frontier = [code], seen: Set<String> = [code]
        for g in 1...max(1, depth) {
            var next: [String] = []
            for c in frontier {
                for r in rels where r.fromCode == c && down.contains(r.relationship) && !seen.contains(r.toCode) {
                    out.append((generation: g, code: r.toCode, kind: r.relationship)); seen.insert(r.toCode); next.append(r.toCode)
                }
            }
            frontier = next
            if frontier.isEmpty { break }
        }
        return out
    }

    /// Adds a fictional relationship. Refuses self-links and duplicates. Actors are never consulted:
    /// sharing a performer never makes two characters related.
    @discardableResult
    static func relate(_ a: String, _ b: String, _ kind: RelationshipKind, in production: String, _ ctx: ModelContext) -> OmniRelationship? {
        guard a != b else { return nil }
        let exists = Omni.relationships(ctx).contains { ($0.fromCode == a && $0.toCode == b && $0.kind == kind.rawValue) || (kind.isSymmetric && $0.fromCode == b && $0.toCode == a && $0.kind == kind.rawValue) }
        guard !exists else { return nil }
        let r = OmniRelationship(from: a, to: b, kind: kind, establishedIn: production)
        ctx.insert(r)
        try? ctx.save()
        return r
    }
}
