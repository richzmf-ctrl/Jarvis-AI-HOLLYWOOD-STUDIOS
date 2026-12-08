import Foundation
import SwiftData

/// Permanent identifier allocation. Codes are never reused, even after deletion.
@MainActor
enum OmniIDs {
    static func record(_ ctx: ModelContext) -> OmniverseRecord {
        if let r = try? ctx.fetch(FetchDescriptor<OmniverseRecord>()).first { return r }
        let r = OmniverseRecord()
        r.canonLaw = OmniverseSeeder.canonLaw
        ctx.insert(r)
        return r
    }
    static func universe(_ ctx: ModelContext) -> String {
        let r = record(ctx); defer { r.nextUniverseNumber += 1 }
        return String(format: "U-%03d", r.nextUniverseNumber)
    }
    static func production(_ ctx: ModelContext) -> String {
        let r = record(ctx); defer { r.nextProductionNumber += 1 }
        return String(format: "P-%04d", r.nextProductionNumber)
    }
    static func character(_ ctx: ModelContext) -> String {
        let r = record(ctx); defer { r.nextCharacterNumber += 1 }
        return String(format: "C-%05d", r.nextCharacterNumber)
    }
    static func event(_ ctx: ModelContext) -> String {
        let r = record(ctx); defer { r.nextEventNumber += 1 }
        return String(format: "E-%05d", r.nextEventNumber)
    }
    /// Lore (L-), crossovers (X-), conflicts (CC-), revisions (R-), sagas (SG-).
    static func misc(_ prefix: String, _ ctx: ModelContext) -> String {
        let r = record(ctx); defer { r.nextMiscNumber += 1 }
        return String(format: "%@-%05d", prefix, r.nextMiscNumber)
    }
}

/// Shared fetch helpers.
@MainActor
enum Omni {
    static func universes(_ ctx: ModelContext) -> [OmniUniverse] { (try? ctx.fetch(FetchDescriptor<OmniUniverse>(sortBy: [SortDescriptor(\.code)]))) ?? [] }
    static func universe(_ code: String, _ ctx: ModelContext) -> OmniUniverse? {
        (try? ctx.fetch(FetchDescriptor<OmniUniverse>(predicate: #Predicate { $0.code == code })))?.first
    }
    static func characters(_ ctx: ModelContext) -> [OmniCharacter] { (try? ctx.fetch(FetchDescriptor<OmniCharacter>(sortBy: [SortDescriptor(\.code)]))) ?? [] }
    static func character(_ code: String, _ ctx: ModelContext) -> OmniCharacter? {
        (try? ctx.fetch(FetchDescriptor<OmniCharacter>(predicate: #Predicate { $0.code == code })))?.first
    }
    static func phases(_ ctx: ModelContext) -> [OmniPhase] { (try? ctx.fetch(FetchDescriptor<OmniPhase>(sortBy: [SortDescriptor(\.number)]))) ?? [] }
    static func productions(_ ctx: ModelContext) -> [Production] { (try? ctx.fetch(FetchDescriptor<Production>())) ?? [] }
    static func production(_ code: String, _ ctx: ModelContext) -> Production? {
        (try? ctx.fetch(FetchDescriptor<Production>(predicate: #Predicate { $0.omniCode == code })))?.first
    }
    static func plan(for code: String, _ ctx: ModelContext) -> ConnectionPlan? {
        (try? ctx.fetch(FetchDescriptor<ConnectionPlan>(predicate: #Predicate { $0.productionCode == code })))?.first
    }
    static func relationships(_ ctx: ModelContext) -> [OmniRelationship] { (try? ctx.fetch(FetchDescriptor<OmniRelationship>())) ?? [] }
    static func lore(_ ctx: ModelContext) -> [OmniLore] { (try? ctx.fetch(FetchDescriptor<OmniLore>(sortBy: [SortDescriptor(\.code)]))) ?? [] }
    static func crossovers(_ ctx: ModelContext) -> [OmniCrossover] { (try? ctx.fetch(FetchDescriptor<OmniCrossover>(sortBy: [SortDescriptor(\.code)]))) ?? [] }
    static func events(_ ctx: ModelContext) -> [CanonicalEvent] { (try? ctx.fetch(FetchDescriptor<CanonicalEvent>(sortBy: [SortDescriptor(\.code)]))) ?? [] }
    static func conflicts(for code: String, _ ctx: ModelContext) -> [CanonConflict] {
        (try? ctx.fetch(FetchDescriptor<CanonConflict>(predicate: #Predicate { $0.productionCode == code }, sortBy: [SortDescriptor(\.createdAt)]))) ?? []
    }
    static func currentPhase(_ ctx: ModelContext) -> Int { OmniIDs.record(ctx).currentPhase }

    /// Documented canon change. The only path by which established canon is altered.
    @discardableResult
    static func revise(_ target: String, field: String, from old: String, to new: String, reason: String, production: String, _ ctx: ModelContext) -> CanonRevision {
        let r = CanonRevision(code: OmniIDs.misc("R", ctx), targetCode: target, field: field, oldValue: old, newValue: new, reason: reason, productionCode: production)
        ctx.insert(r)
        return r
    }
}

// MARK: - Founding

@MainActor
enum OmniverseSeeder {
    static let canonLaw = """
    MASTER CANON LAW — Every narrative production made in ZMF Hollywood Studios belongs to the ZMF Cinematic Universe. \
    No production remains permanently disconnected. Trailers, deleted scenes, alternate cuts and promotional material reference \
    their parent production and create no canon. Established canon changes only through a documented revision or a clearly \
    identified alternate timeline. Completed productions are never silently rewritten. There is no predetermined final phase.
    """

    struct Founding {
        let code: String, name: String, kind: UniverseKind, genres: [String], rules: [String], powers: Bool
        let visibility: CanonVisibility, reveal: Int, rights: RightsStatus, note: String, summary: String, x: Double, y: Double
    }

    static let founding: [Founding] = [
        .init(code: "U-001", name: "Our World", kind: .universe, genres: ["Drama", "Realism", "Romance", "Comedy", "Family"],
              rules: ["No supernatural powers", "Real-world physics, places and history"], powers: false, visibility: .revealed, reveal: 0,
              rights: .original, note: "", summary: "The grounded reality every other universe is measured against.", x: 0.22, y: 0.62),
        .init(code: "U-002", name: "Synchronised Motion", kind: .universe, genres: ["Sports", "Romance", "Drama"],
              rules: ["Grounded realism — no powers", "Competitive college swimming"], powers: false, visibility: .revealed, reveal: 0,
              rights: .original, note: "", summary: "A sports-romance universe of college swimmers. Phase 0 begins here with Season 1.", x: 0.38, y: 0.34),
        .init(code: "U-003", name: "SuperStones Cinematic Universe", kind: .universe, genres: ["Superhero", "Action", "Fantasy"],
              rules: ["Powers exist and must have an established source"], powers: true, visibility: .classified, reveal: 1,
              rights: .original, note: "", summary: "Studio-owned superhero universe. Its specifics are defined by the productions the studio writes.", x: 0.74, y: 0.26),
        .init(code: "U-004", name: "The Life I Never Lived", kind: .universe, genres: ["Drama", "Fantasy", "Romance"],
              rules: ["Alternate-life premise", "No powers unless established on screen"], powers: false, visibility: .classified, reveal: 1,
              rights: .original, note: "", summary: "A universe of roads not taken.", x: 0.70, y: 0.72),
        .init(code: "U-005", name: "Marvel Cinematic Universe — crossover continuity", kind: .universe, genres: ["Superhero", "Action"],
              rules: ["Third-party continuity — tracked for private development only"], powers: true, visibility: .hidden, reveal: 9_999,
              rights: .thirdPartyRestricted,
              note: "Marvel characters and the MCU are third-party IP. Private, non-commercial development only. Export, publishing and autonomous use are locked unless you record a licence.",
              summary: "Crossover continuity notes only.", x: 0.90, y: 0.50),
        .init(code: "U-006", name: "Once Upon a Time — crossover continuity", kind: .universe, genres: ["Fantasy", "Drama"],
              rules: ["Third-party continuity — tracked for private development only"], powers: true, visibility: .hidden, reveal: 9_999,
              rights: .thirdPartyRestricted,
              note: "Once Upon a Time is third-party IP. Private, non-commercial development only. Export, publishing and autonomous use are locked unless you record a licence.",
              summary: "Crossover continuity notes only.", x: 0.10, y: 0.24),
    ]

    /// Idempotent founding of the Omniverse, Phase 0 and the hidden Earth Prime convergence. Registers every existing production.
    static func ensureFounded(_ ctx: ModelContext) {
        let record = OmniIDs.record(ctx)
        let existing = Set(Omni.universes(ctx).map(\.code))
        for f in founding where !existing.contains(f.code) {
            let u = OmniUniverse(code: f.code, name: f.name, kind: f.kind)
            u.genreProfile = f.genres; u.rules = f.rules; u.allowsPowers = f.powers
            u.visibility = f.visibility.rawValue; u.revealPhase = f.reveal; u.rights = f.rights.rawValue
            u.rightsNote = f.note; u.summary = f.summary; u.mapX = f.x; u.mapY = f.y
            ctx.insert(u)
        }
        if !existing.contains("U-000") {
            let ep = OmniUniverse(code: "U-000", name: "Earth Prime — The United Realms", kind: .earthPrime)
            ep.summary = "Where the founding universes ultimately converge."
            ep.genreProfile = ["Epic"]
            ep.allowsPowers = true
            ep.visibility = CanonVisibility.hidden.rawValue
            ep.revealPhase = 9_999
            ep.mapX = 0.52; ep.mapY = 0.52
            ctx.insert(ep)
        }
        record.nextUniverseNumber = max(record.nextUniverseNumber, 7)
        if !Omni.crossovers(ctx).contains(where: { $0.isConvergence && $0.universeCodes.contains("U-000") }) {
            let x = OmniCrossover(code: "X-00000", title: "The Convergence of the United Realms", isConvergence: true)
            x.summary = "The founding six universes converge into Earth Prime. Unscheduled — revealed only when the studio's story reaches it."
            x.universeCodes = ["U-001", "U-002", "U-003", "U-004", "U-005", "U-006", "U-000"]
            x.phaseNumber = -1
            x.visibility = CanonVisibility.hidden.rawValue
            ctx.insert(x)
        }
        if (try? ctx.fetch(FetchDescriptor<OmniSaga>()))?.isEmpty ?? true {
            ctx.insert(OmniSaga(code: "SG-01", title: "The Origins Saga", order: 1))
        }
        if Omni.phases(ctx).isEmpty {
            let p0 = OmniPhase(number: 0, title: "Phase 0 — Origins", sagaCode: "SG-01")
            p0.arc = "Separate lives in separate worlds. No one knows the realms are connected."
            p0.slate = ["PLANNED: Synchronised Motion — Season 1"]
            p0.finale = "Synchronised Motion — Season 1 finale"
            p0.seeds = ["A Westbrook swimmer's family has roots in Our World (U-001) — internal, grounded, no genre change."]
            p0.postCreditScenes = ["None revealed in Phase 0."]
            p0.status = PhaseStatus.active.rawValue
            p0.generatedBy = "Founding charter"
            ctx.insert(p0)
        }
        try? ctx.save()
        for p in Omni.productions(ctx) where !p.isRegistered {
            UniverseRegistrar.register(p, ctx)
        }
        try? ctx.save()
    }
}
