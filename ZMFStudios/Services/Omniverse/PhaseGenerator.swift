import Foundation
import SwiftData

/// Infinite phase & saga generator. Appends phases; never edits a previous one.
/// Rule-based on-device planning (clearly labelled). Planned slate entries are plans, not productions:
/// nothing is presented as made until real material exists.
@MainActor
enum PhaseGenerator {
    static let generatorName = "J.A.R.V.I.S. phase generator (rule-based, on-device)"
    static let phaseWords = ["Origins", "Echoes", "Fractures", "Crossings", "Revelations", "Ascension", "Reckoning", "Bloodlines",
                             "Thresholds", "Convergence", "Aftermath", "Rebirth", "Legacies", "Horizons"]
    static let sagaWords = ["Origins", "Echo", "Realms", "United Realms", "Legacy", "Horizon"]

    static func roman(_ n: Int) -> String {
        guard n > 0 else { return "0" }
        let map: [(Int, String)] = [(1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"), (50, "L"), (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")]
        var n = n, s = ""
        for (v, r) in map { while n >= v { s += r; n -= v } }
        return s
    }

    static func sagaCode(forPhase n: Int, _ ctx: ModelContext) -> String {
        let index = n / 4 + 1   // four phases per saga
        let code = String(format: "SG-%02d", index)
        let sagas = (try? ctx.fetch(FetchDescriptor<OmniSaga>())) ?? []
        if !sagas.contains(where: { $0.code == code }) {
            let word = index <= sagaWords.count ? sagaWords[index - 1] : "Saga \(roman(index))"
            ctx.insert(OmniSaga(code: code, title: "The \(word) Saga", order: index))
        }
        return code
    }

    /// The follow-up title in the same genre (seasons for series, sequels for films).
    static func followUp(for p: Production, _ ctx: ModelContext) -> String {
        let siblings = Omni.productions(ctx).filter { $0.universeCode == p.universeCode && $0.canon.createsCanon }
        if p.productionFormat == .series {
            let season = max(p.seasonCount, siblings.filter { $0.productionFormat == .series }.count) + 1
            let base = p.title.components(separatedBy: " — ").first ?? p.title
            return "\(base) — Season \(season)"
        }
        return "\(p.title) \(siblings.count + 1)"
    }

    /// Generates (but does not activate) the next phase.
    @discardableResult
    static func generateNext(_ ctx: ModelContext) -> OmniPhase {
        let phases = Omni.phases(ctx)
        let n = (phases.map(\.number).max() ?? -1) + 1
        let previous = phases.last
        let word = n < phaseWords.count ? phaseWords[n] : "Expansion \(roman(n))"
        let phase = OmniPhase(number: n, title: "Phase \(roman(n)) — \(word)", sagaCode: sagaCode(forPhase: n, ctx))
        phase.generatedBy = generatorName

        let universes = Omni.universes(ctx)
        let productions = Omni.productions(ctx).filter { $0.canon.createsCanon }
        let prevProductions = productions.filter { $0.phaseNumber == previous?.number }

        // Newly discovered universes (never third-party restricted, never Earth Prime ahead of the convergence).
        let reveals = universes.filter { $0.revealPhase == n && !$0.rightsStatus.isRestricted && $0.universeKind != .earthPrime }
        phase.newUniverseCodes = reveals.map(\.code)

        // Slate: follow-ups for the strongest stories of the previous phase, then origin stories for revealed universes.
        var slate: [String] = []
        for p in prevProductions.sorted(by: { $0.releaseOrder < $1.releaseOrder }).prefix(3) where !p.rightsStatus.isRestricted {
            slate.append("PLANNED: " + followUp(for: p, ctx))
        }
        for u in reveals { slate.append("PLANNED: \(u.name) — Origins") }
        if slate.isEmpty { slate.append("PLANNED: An original \(Omni.universes(ctx).first { $0.code == "U-001" }?.genreProfile.first ?? "Drama") story in Our World") }
        phase.slate = slate

        // Characters: returning (alive leads of the previous phase); new ones are created when productions are written.
        let chars = Omni.characters(ctx)
        let prevCodes = Set(prevProductions.flatMap { p in p.characters.filter { $0.role == .lead }.compactMap(\.omniCharacterCode) })
        phase.returningCharacterCodes = chars.filter { prevCodes.contains($0.code) && $0.status != .deceased }.map(\.code)

        // Crossovers every third phase between revealed, unrestricted universes that share a genre (genre preserved).
        if n > 0 && n % 3 == 0 {
            let open = universes.filter { $0.isVisibleToAudience(currentPhase: n) && !$0.rightsStatus.isRestricted && $0.universeKind == .universe }
            outer: for a in open { for b in open where a.code < b.code && !Set(a.genreProfile).isDisjoint(with: Set(b.genreProfile)) {
                let x = OmniCrossover(code: OmniIDs.misc("X", ctx), title: "\(a.name) × \(b.name)", isConvergence: false)
                x.universeCodes = [a.code, b.code]
                x.phaseNumber = n
                x.visibility = CanonVisibility.classified.rawValue
                x.summary = "A crossover in the shared genre (\(Set(a.genreProfile).intersection(Set(b.genreProfile)).sorted().joined(separator: ", "))) — neither story changes genre."
                ctx.insert(x)
                phase.crossoverCodes = [x.code]
                phase.slate.append("PLANNED: \(x.title) (crossover event)")
                break outer
            } }
        }

        // Consequences carried forward from approved canon.
        let prevCodesSet = Set(prevProductions.map(\.omniCode))
        phase.consequences = Omni.events(ctx).filter { prevCodesSet.contains($0.productionCode) }.prefix(5).map { "After \($0.title)" }
        phase.arc = reveals.isEmpty
            ? "The consequences of \(previous?.title ?? "the beginning") ripple through the known universes."
            : "New worlds come to light while the known universes deal with \(previous?.title ?? "what came before")."
        phase.finale = phase.slate.last.map { $0.replacingOccurrences(of: "PLANNED: ", with: "") } ?? "TBD"
        // Post-credit scenes hint at classified nodes without naming them (no premature reveals).
        let classified = universes.filter { !$0.isVisibleToAudience(currentPhase: n) && !$0.rightsStatus.isRestricted }
        phase.postCreditScenes = classified.isEmpty ? ["A quiet coda — no reveal."] : ["A classified node flickers on the Omniverse map."]
        phase.seeds = (previous?.seeds.filter { !(previous?.resolvedSeeds.contains($0) ?? false) } ?? []) + ["Unanswered question from \(phase.title) (to be written)"]
        phase.status = PhaseStatus.planned.rawValue
        ctx.insert(phase)
        try? ctx.save()
        return phase
    }

    /// Activates a planned phase; the previous active phase is marked complete. Revealed universes become visible.
    static func activate(_ phase: OmniPhase, _ ctx: ModelContext) {
        let record = OmniIDs.record(ctx)
        for p in Omni.phases(ctx) where p.phaseStatus == .active && p.number < phase.number { p.status = PhaseStatus.complete.rawValue }
        phase.status = PhaseStatus.active.rawValue
        record.currentPhase = phase.number
        for u in Omni.universes(ctx) where phase.newUniverseCodes.contains(u.code) && u.canonVisibility != .revealed {
            Omni.revise(u.code, field: "visibility", from: u.visibility, to: CanonVisibility.revealed.rawValue, reason: "Revealed in \(phase.title).", production: "", ctx)
            u.visibility = CanonVisibility.revealed.rawValue
        }
        try? ctx.save()
    }

    /// Turns a planned slate entry into a real (empty, in-development) production registered in the right universe.
    @discardableResult
    static func greenlight(_ entry: String, in phase: OmniPhase, _ ctx: ModelContext) -> Production? {
        guard entry.hasPrefix("PLANNED: "), phase.slate.contains(entry) else { return nil }
        let title = String(entry.dropFirst(9)).replacingOccurrences(of: " (crossover event)", with: "")
        let universes = Omni.universes(ctx)
        let home = universes.filter { $0.universeKind != .earthPrime }.sorted { $0.name.count > $1.name.count }.first { title.lowercased().hasPrefix($0.name.lowercased()) }
        let p = Production(title: title, format: title.contains("Season") ? .series : .feature)
        p.genres = home?.genreProfile.prefix(3).map { $0 } ?? ["Drama"]
        p.universeName = home?.name ?? ""
        p.universeCode = ""
        p.phaseNumber = phase.number
        p.status = ProductionStatus.development.rawValue
        p.synopsis = "Greenlit from \(phase.title). Write the screenplay to develop it."
        ctx.insert(p)
        if let x = Omni.crossovers(ctx).first(where: { title == $0.title }) {
            p.genres = Array(Set(x.universeCodes.compactMap { c in universes.first { $0.code == c }?.genreProfile.first })).sorted()
            UniverseRegistrar.register(p, ctx)
            x.productionCode = p.omniCode
        } else {
            UniverseRegistrar.register(p, ctx)
        }
        if let j = phase.slate.firstIndex(of: entry) {
            if phase.slate.contains(p.omniCode) { phase.slate.remove(at: j) } else { phase.slate[j] = p.omniCode }
        }
        try? ctx.save()
        return p
    }
}
