import Foundation
import SwiftData

/// Automatic universe registration (A–E) and future connection planning.
/// Rule-based and on-device; it never changes a production's genre to make a connection fit.
@MainActor
enum UniverseRegistrar {
    static let plannerName = "J.A.R.V.I.S. canon planner (rule-based, on-device)"

    /// Third-party franchises the app recognises so it can lock export / publishing. Not exhaustive.
    static let thirdPartyMarkers: [(keywords: [String], universe: String?)] = [
        (["marvel", "avengers", "spider-man", "spiderman", "iron man", "x-men", "wakanda", "asgard", "thanos"], "U-005"),
        (["once upon a time", "storybrooke", "regina mills", "emma swan", "rumplestiltskin", "rumpelstiltskin"], "U-006"),
        (["star wars", "jedi", "harry potter", "hogwarts", "batman", "superman", "gotham", "pokemon", "pokémon", "middle-earth", "hobbit", "disney"], nil),
    ]

    static let powerGenres: Set<String> = ["Superhero", "Fantasy", "Science Fiction", "Sci-Fi", "Supernatural", "Horror", "Mythology"]

    struct Decision {
        var registration: RegistrationClass
        var universe: OmniUniverse?
        var parent: OmniUniverse?
        var thirdParty: Bool
        var reason: String
    }

    static func text(of p: Production) -> String {
        [p.title, p.logline, p.storyPrompt, p.synopsis, p.universeName, p.customChanges].joined(separator: " ").lowercased()
    }

    static func detectThirdParty(_ t: String) -> (hit: Bool, universe: String?) {
        for m in thirdPartyMarkers where m.keywords.contains(where: { t.contains($0) }) { return (true, m.universe) }
        return (false, nil)
    }

    static func classify(_ p: Production, _ ctx: ModelContext) -> Decision {
        let t = text(of: p)
        let all = Omni.universes(ctx)
        let tp = detectThirdParty(t)
        if let code = tp.universe, let u = all.first(where: { $0.code == code }) {
            return Decision(registration: .existing, universe: u, parent: nil, thirdParty: true, reason: "Third-party franchise detected; tracked in \(u.code) for private development only.")
        }
        if ["earth prime", "united realms", "the convergence"].contains(where: { t.contains($0) }) {
            return Decision(registration: .earthPrime, universe: all.first { $0.code == "U-000" }, parent: nil, thirdParty: tp.hit, reason: "The story is set on Earth Prime — The United Realms.")
        }
        // Existing universe by explicit name / code.
        var matched: OmniUniverse? = all.first { !p.universeCode.isEmpty && $0.code == p.universeCode }
        if matched == nil, !p.universeName.isEmpty {
            let n = p.universeName.lowercased()
            matched = all.first { $0.name.lowercased() == n || $0.name.lowercased().hasPrefix(n) || n.hasPrefix($0.name.lowercased()) }
        }
        // Existing universe by title (sequels / new seasons) or shared characters.
        if matched == nil {
            let title = p.title.lowercased()
            matched = all.first { $0.universeKind == .universe && !$0.name.isEmpty && title.hasPrefix($0.name.lowercased()) }
        }
        if matched == nil {
            let names = Set(p.characters.filter { $0.role != .background }.map { $0.name.uppercased() })
            let chars = Omni.characters(ctx)
            let counts = Dictionary(grouping: chars.filter { names.contains($0.name.uppercased()) }, by: \.universeCode).mapValues(\.count)
            if let best = counts.max(by: { $0.value < $1.value }), best.value >= 2 { matched = all.first { $0.code == best.key } }
        }
        let alternate = ["alternate timeline", "alternate reality", "what if", "another timeline", "parallel world", "parallel universe", "if things had gone"].contains { t.contains($0) }
        let realm = ["hidden realm", "undiscovered realm", "secret realm", "hidden kingdom", "lost world", "beneath the world", "realm beyond"].contains { t.contains($0) }
        if let m = matched {
            if alternate { return Decision(registration: .alternateTimeline, universe: nil, parent: m, thirdParty: tp.hit, reason: "Same characters and world as \(m.name), but a divergent timeline.") }
            if realm { return Decision(registration: .undiscoveredRealm, universe: nil, parent: m, thirdParty: tp.hit, reason: "A realm hidden inside \(m.name).") }
            return Decision(registration: .existing, universe: m, parent: nil, thirdParty: tp.hit, reason: "Continues \(m.name) (\(m.code)).")
        }
        if realm { return Decision(registration: .undiscoveredRealm, universe: nil, parent: all.first { $0.code == "U-001" }, thirdParty: tp.hit, reason: "An undiscovered realm, not yet known to Our World.") }
        return Decision(registration: .newUniverse, universe: nil, parent: nil, thirdParty: tp.hit, reason: "A new story world with its own identity.")
    }

    static func mapPosition(for n: Int) -> (Double, Double) {
        let angle = Double(n) * 2.399963 // golden angle spreads nodes evenly
        let r = 0.18 + 0.28 * (Double(n % 7) / 7)
        return (0.5 + r * cos(angle), 0.5 + r * sin(angle))
    }

    static func makeUniverse(for p: Production, kind: UniverseKind, parent: OmniUniverse?, _ ctx: ModelContext) -> OmniUniverse {
        let code = OmniIDs.universe(ctx)
        let baseName: String
        switch kind {
        case .alternateTimeline: baseName = "\(parent?.name ?? "Unknown") — \(p.title) Timeline"
        case .realm: baseName = p.universeName.isEmpty ? "The Realm of \(p.title)" : p.universeName
        default: baseName = p.universeName.isEmpty ? p.title : p.universeName
        }
        let u = OmniUniverse(code: code, name: baseName, kind: kind)
        u.genreProfile = kind == .alternateTimeline ? (parent?.genreProfile ?? p.genres) : p.genres
        u.allowsPowers = kind == .alternateTimeline ? (parent?.allowsPowers ?? false) : !powerGenres.isDisjoint(with: Set(p.genres))
        u.rules = u.allowsPowers ? ["Powers must have an established source"] : ["Grounded — no supernatural powers"]
        u.parentCode = parent?.code
        u.summary = p.logline
        let phase = Omni.currentPhase(ctx)
        // New realms are discovered later; new universes and timelines are revealed with their first production.
        u.visibility = (kind == .realm ? CanonVisibility.classified : .revealed).rawValue
        u.revealPhase = kind == .realm ? phase + 1 : phase
        u.rights = p.rights
        let n = Int(code.dropFirst(2)) ?? 7
        (u.mapX, u.mapY) = parent.map { ($0.mapX + 0.07 * cos(Double(n)), $0.mapY + 0.07 * sin(Double(n))) } ?? mapPosition(for: n)
        if kind == .alternateTimeline { u.divergenceNote = "Diverges from \(parent?.code ?? "?") in \(p.title)." }
        ctx.insert(u)
        return u
    }

    /// Registers a production immediately: permanent code, universe, characters and a connection plan.
    @discardableResult
    static func register(_ p: Production, _ ctx: ModelContext) -> ConnectionPlan {
        if p.omniCode.isEmpty { p.omniCode = OmniIDs.production(ctx) }
        if let existing = Omni.plan(for: p.omniCode, ctx), !p.universeCode.isEmpty { return existing }
        let record = OmniIDs.record(ctx)
        if p.productionFormat == .trailer && p.canon == .canon { p.canonRole = CanonRole.trailer.rawValue }

        // Trailers / cuts reference their parent and create no canon of their own.
        if !p.canon.createsCanon {
            let parent = p.parentProductionCode.flatMap { Omni.production($0, ctx) }
                ?? Omni.productions(ctx).first { $0.uid != p.uid && $0.canon.createsCanon && !$0.title.isEmpty && p.title.lowercased().hasPrefix($0.title.lowercased()) }
            if let parent {
                p.parentProductionCode = parent.omniCode
                p.universeCode = parent.universeCode
                p.phaseNumber = parent.phaseNumber
                p.registrationClass = RegistrationClass.existing.rawValue
                let plan = ConnectionPlan(productionCode: p.omniCode, registration: .existing)
                plan.universeCode = parent.universeCode
                plan.method = "\(p.canon.rawValue) of \(parent.title) (\(parent.omniCode)). Creates no canonical events."
                plan.justification = "Promotional / alternate material references its parent production."
                plan.revealedToAudience = true
                plan.planner = plannerName
                ctx.insert(plan)
                return plan
            }
        }

        let d = classify(p, ctx)
        if d.thirdParty { p.rights = RightsStatus.thirdPartyRestricted.rawValue }
        var universe: OmniUniverse
        switch d.registration {
        case .existing, .earthPrime:
            universe = d.universe ?? makeUniverse(for: p, kind: .universe, parent: nil, ctx)
        case .newUniverse:
            universe = makeUniverse(for: p, kind: .universe, parent: nil, ctx)
        case .alternateTimeline:
            universe = makeUniverse(for: p, kind: .alternateTimeline, parent: d.parent, ctx)
        case .undiscoveredRealm:
            universe = makeUniverse(for: p, kind: .realm, parent: d.parent, ctx)
        }
        if universe.rightsStatus == .thirdPartyRestricted { p.rights = RightsStatus.thirdPartyRestricted.rawValue }
        p.universeCode = universe.code
        if p.universeName.isEmpty { p.universeName = universe.name }
        p.registrationClass = d.registration.rawValue
        if p.phaseNumber < 0 { p.phaseNumber = record.currentPhase }
        let inUniverse = Omni.productions(ctx).filter { $0.universeCode == universe.code && $0.uid != p.uid && $0.canon.createsCanon }
        if p.releaseOrder == 0 { p.releaseOrder = (Omni.productions(ctx).map(\.releaseOrder).max() ?? 0) + 1 }

        // Characters: permanent codes, separate from actors. Same name in the same universe = same character.
        var codes: [String] = []
        if p.canon.createsCanon {
            let chars = Omni.characters(ctx)
            for sc in p.characters where sc.role != .background {
                if let code = sc.omniCharacterCode { codes.append(code); continue }
                let lookIn = d.registration == .alternateTimeline ? (d.parent?.code ?? universe.code) : universe.code
                if let prime = chars.first(where: { $0.universeCode == lookIn && $0.name.uppercased() == sc.name.uppercased() }) {
                    if d.registration == .alternateTimeline {
                        let v = OmniCharacter(code: OmniIDs.character(ctx), name: sc.name.capitalized, universeCode: universe.code)
                        v.variantOfCode = prime.code
                        v.summary = "Alternate-timeline variant of \(prime.name) (\(prime.code))."
                        v.firstProductionCode = p.omniCode
                        v.appearanceCodes = [p.omniCode]
                        ctx.insert(v)
                        ctx.insert(OmniRelationship(from: v.code, to: prime.code, kind: .counterpart, establishedIn: p.omniCode))
                        sc.omniCharacterCode = v.code
                    } else {
                        if !prime.appearanceCodes.contains(p.omniCode) { prime.appearanceCodes.append(p.omniCode) }
                        sc.omniCharacterCode = prime.code
                    }
                } else {
                    let c = OmniCharacter(code: OmniIDs.character(ctx), name: sc.name.capitalized, universeCode: universe.code)
                    c.summary = sc.summary
                    c.firstProductionCode = p.omniCode
                    c.appearanceCodes = [p.omniCode]
                    c.powers = []
                    ctx.insert(c)
                    sc.omniCharacterCode = c.code
                }
                if let code = sc.omniCharacterCode { codes.append(code) }
            }
        }

        let plan = ConnectionPlan(productionCode: p.omniCode, registration: d.registration)
        plan.universeCode = universe.code
        plan.characterCodes = codes
        plan.planner = plannerName
        let bridge = bridgeUniverse(for: universe, ctx)
        plan.universeCodes = [universe.code] + (bridge.map { [$0.code] } ?? [])
        plan.method = method(for: d.registration, universe: universe, parent: d.parent, bridge: bridge)
        plan.justification = "\(d.reason) \(genreNote(universe))"
        let phase = record.currentPhase
        switch d.registration {
        case .existing, .alternateTimeline: plan.intendedPhase = phase
        case .newUniverse, .undiscoveredRealm: plan.intendedPhase = phase + 1
        case .earthPrime: plan.intendedPhase = -1
        }
        plan.prerequisites = inUniverse.sorted { $0.releaseOrder < $1.releaseOrder }.map(\.omniCode)
        if d.registration == .alternateTimeline, let parentCode = d.parent?.code {
            plan.prerequisites += Omni.productions(ctx).filter { $0.universeCode == parentCode && $0.canon.createsCanon }.map(\.omniCode)
        }
        let genres = Set(p.genres)
        plan.crossoverCandidates = Omni.productions(ctx)
            .filter { $0.uid != p.uid && $0.universeCode != universe.code && $0.canon.createsCanon && !$0.rightsStatus.isRestricted && !Set($0.genres).isDisjoint(with: genres) }
            .prefix(3).map { "\($0.omniCode) \($0.title)" }
        plan.revealedToAudience = d.registration == .existing || d.registration == .alternateTimeline
        plan.audienceReveal = plan.revealedToAudience ? "Audiences know this is part of \(universe.name)." : "Audiences do not yet know how this connects."
        ctx.insert(plan)
        placeOnSlate(p, ctx)
        return plan
    }

    /// Puts the production on its phase slate, replacing the matching planned entry if there is one.
    static func placeOnSlate(_ p: Production, _ ctx: ModelContext) {
        guard p.canon.createsCanon, let phase = Omni.phases(ctx).first(where: { $0.number == p.phaseNumber }) else { return }
        guard !phase.slate.contains(p.omniCode) else { return }
        let title = p.title.lowercased()
        if let i = phase.slate.firstIndex(where: { $0.hasPrefix("PLANNED: ") && $0.dropFirst(9).lowercased().hasPrefix(title) }) {
            phase.slate[i] = p.omniCode
        } else {
            phase.slate.append(p.omniCode)
        }
    }

    /// The universe a production is quietly connected to: same-genre-family first, grounded Our World as fallback.
    static func bridgeUniverse(for u: OmniUniverse, _ ctx: ModelContext) -> OmniUniverse? {
        let candidates = Omni.universes(ctx).filter { $0.code != u.code && $0.code != "U-000" && !$0.rightsStatus.isRestricted && $0.universeKind == .universe }
        if let same = candidates.first(where: { $0.allowsPowers == u.allowsPowers && !Set($0.genreProfile).isDisjoint(with: Set(u.genreProfile)) }) { return same }
        return candidates.first { $0.code == (u.allowsPowers ? "U-003" : "U-001") }
    }

    static func method(for r: RegistrationClass, universe: OmniUniverse, parent: OmniUniverse?, bridge: OmniUniverse?) -> String {
        let b = bridge.map { "\($0.name) (\($0.code))" } ?? "another universe"
        switch r {
        case .existing: return "Shared-world continuity inside \(universe.name): recurring characters, places and consequences."
        case .alternateTimeline: return "Divergence point from \(parent?.name ?? "its parent universe"): the same people, a different choice. Clearly labelled as an alternate timeline."
        case .undiscoveredRealm: return "Discovery: the realm is found from \(parent?.name ?? "Our World") in a later phase; until then it is a classified node."
        case .earthPrime: return "Direct part of Earth Prime — The United Realms; kept classified until the convergence is revealed."
        case .newUniverse:
            if universe.allowsPowers { return "Dimensional echo toward \(b), seeded in a post-credit scene." }
            return "Character bridge: a supporting character, family tie or location later links to \(b). No powers, no genre change."
        }
    }

    static func genreNote(_ u: OmniUniverse) -> String {
        "Genre preserved: \(u.genreProfile.prefix(3).joined(separator: " / ")) stays \(u.genreProfile.first ?? "itself")."
    }
}
