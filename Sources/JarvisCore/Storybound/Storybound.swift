import Foundation

/// STORYBOUND CINEMATIC UNIVERSE — persistent continuity records. All records live under the "sbcu" scope.
public enum SBCU { public static let scope = "sbcu"; public static let name = "STORYBOUND CINEMATIC UNIVERSE" }

public enum RightsStatus: String, Codable, Sendable {
    case original            // owned by ZMF
    case licensed            // owner holds adaptation rights
    case unlicensedReference // no rights: original reimaginings and new stories only, never reproduce protected scripts
}

public struct Universe: StoredRecord {
    public static let kind = "universe"
    public var id: String
    public var projectID: String { SBCU.scope }
    public var name: String
    public var tagline: String
    public var rights: RightsStatus
    public var developmentWindow: ClosedRange<Int>?        // calendar years
    public var essentialArcs: [String]                     // arcs that must complete before convergence
    public var completedArcs: [String]
    public var convergenceConditions: [String]
    public var convergedWithEarthPrime: Date?
    public var isEarthPrime: Bool
    public init(id: String, name: String, tagline: String = "", rights: RightsStatus, developmentWindow: ClosedRange<Int>? = nil,
                essentialArcs: [String] = [], convergenceConditions: [String] = [], isEarthPrime: Bool = false) {
        self.id = id; self.name = name; self.tagline = tagline; self.rights = rights; self.developmentWindow = developmentWindow
        self.essentialArcs = essentialArcs; self.completedArcs = []; self.convergenceConditions = convergenceConditions
        self.isEarthPrime = isEarthPrime
    }
    public var completion: Double { essentialArcs.isEmpty ? 0 : Double(Set(completedArcs).intersection(essentialArcs).count) / Double(essentialArcs.count) }
    /// A season ending never completes a universe by itself: every essential arc must be complete.
    public var eligibleForConvergence: Bool { !isEarthPrime && !essentialArcs.isEmpty && Set(essentialArcs).isSubset(of: Set(completedArcs)) }
}

public enum LifeStatus: String, Codable, Sendable { case alive, deceased, unknown, resurrected }

public struct Relationship: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case family, parent, child, sibling, romantic, friend, rival, enemy, mentor, ally }
    public var otherCharacterID: String; public var kind: Kind; public var since: String?; public var note: String
    public init(_ other: String, _ kind: Kind, since: String? = nil, note: String = "") { otherCharacterID = other; self.kind = kind; self.since = since; self.note = note }
}

public struct UniverseCharacter: StoredRecord {
    public static let kind = "sbcu-character"
    public var id: String
    public var projectID: String { SBCU.scope }
    public var name: String
    public var universeID: String
    public var birthYear: Int?
    public var birthday: String?             // "MM-dd"
    public var powers: [String]
    public var status: LifeStatus
    public var diedInProductionID: String?
    public var alternateOfCharacterID: String?
    public var relationships: [Relationship]
    public var costumeNotes: [String: String]   // production id -> costume
    public var actorAssignments: [String: String] // production id -> digital actor id or "OWNER"
    public var isOriginal: Bool
    public var isOwnerAvatar: Bool              // the fictionalised Zachary
    public init(id: String = newID("chr"), name: String, universeID: String, birthYear: Int? = nil, birthday: String? = nil,
                powers: [String] = [], status: LifeStatus = .alive, isOriginal: Bool = true, isOwnerAvatar: Bool = false) {
        self.id = id; self.name = name; self.universeID = universeID; self.birthYear = birthYear; self.birthday = birthday
        self.powers = powers; self.status = status; self.relationships = []; self.costumeNotes = [:]; self.actorAssignments = [:]
        self.isOriginal = isOriginal; self.isOwnerAvatar = isOwnerAvatar
    }
    public func age(inYear y: Int) -> Int? { birthYear.map { y - $0 } }
}

public enum SBCUCategory: String, Codable, CaseIterable, Sendable {
    case mainline = "Mainline adventure", adaptation = "Adaptation", sideStory = "Side story", origin = "Origin",
         original = "Original production", holidaySpecial = "Holiday special", crossover = "Temporary crossover",
         spinoff = "Character-focused spinoff", afterstory = "Afterstory", convergence = "Convergence event"
}

/// A production's place in the universe timeline.
public struct UniverseEntry: StoredRecord {
    public static let kind = "sbcu-entry"
    public var id: String
    public var projectID: String { SBCU.scope }
    public var title: String
    public var universeID: String
    public var category: SBCUCategory
    public var releaseDate: String          // ISO date
    public var storyYear: Double            // in-universe chronology (fractional allowed)
    public var characterIDs: [String]
    public var slateEntryID: String?
    public var linkedProjectID: String?
    public var released: Bool
    public init(id: String = newID("sbe"), title: String, universeID: String, category: SBCUCategory, releaseDate: String,
                storyYear: Double, characterIDs: [String] = [], slateEntryID: String? = nil) {
        self.id = id; self.title = title; self.universeID = universeID; self.category = category; self.releaseDate = releaseDate
        self.storyYear = storyYear; self.characterIDs = characterIDs; self.slateEntryID = slateEntryID; self.released = false
    }
}

public struct ContinuityEvent: StoredRecord {
    public static let kind = "sbcu-event"
    public var id: String
    public var projectID: String { SBCU.scope }
    public var universeID: String
    public var storyYear: Double
    public var summary: String
    public var characterIDs: [String]
    public var kind: Kind
    public var sourceEntryID: String?
    public enum Kind: String, Codable, Sendable { case majorEvent, death, birth, relationshipChange, powerGained, locationChange, convergence, timelineChange }
    public init(id: String = newID("evt"), universeID: String, storyYear: Double, summary: String, characterIDs: [String], kind: Kind, sourceEntryID: String? = nil) {
        self.id = id; self.universeID = universeID; self.storyYear = storyYear; self.summary = summary; self.characterIDs = characterIDs
        self.kind = kind; self.sourceEntryID = sourceEntryID
    }
}

public enum ViewingOrder: String, CaseIterable, Sendable { case release, chronological, universe, character, mainlineOnly, complete }

public struct ContinuityIssue: Equatable, Sendable { public var severity: String; public var message: String }

public final class Storybound {
    public let store: ProjectStore
    public init(store: ProjectStore) { self.store = store }

    public func universes() throws -> [Universe] { try store.all(Universe.self, projectID: SBCU.scope) }
    public func characters() throws -> [UniverseCharacter] { try store.all(UniverseCharacter.self, projectID: SBCU.scope) }
    public func entries() throws -> [UniverseEntry] { try store.all(UniverseEntry.self, projectID: SBCU.scope) }
    public func events() throws -> [ContinuityEvent] { try store.all(ContinuityEvent.self, projectID: SBCU.scope) }

    /// Seeds Earth Prime, the planned universes, the fictionalised founder and the Storybound slate placements. Idempotent.
    public func installFoundation(ownerName: String = "Zachary Froelicher") throws {
        let u: [Universe] = [
            Universe(id: "earth-prime", name: "Earth Prime — The Land Without Magic", tagline: "Where every story begins", rights: .original, isEarthPrime: true),
            Universe(id: "mystreet", name: "Aphmau MyStreet", rights: .unlicensedReference, developmentWindow: 2026...2032,
                     essentialArcs: ["Arrival on MyStreet", "Season 1", "Season 2", "Season 3", "Season 4", "Season 5", "Finale"],
                     convergenceConditions: ["All essential arcs complete", "Owner approves convergence"]),
            Universe(id: "percy-jackson", name: "Percy Jackson and the Olympians", rights: .unlicensedReference, developmentWindow: 2027...2033,
                     essentialArcs: ["Book 1", "Book 2", "Book 3", "Book 4", "Book 5"], convergenceConditions: ["All essential arcs complete", "Owner approves convergence"]),
            Universe(id: "marvel-licensed", name: "Marvel-inspired licensed adaptation projects", rights: .unlicensedReference, developmentWindow: 2027...2037,
                     essentialArcs: ["Origins", "Assembly", "Infinity saga"], convergenceConditions: ["Licence obtained or original reimagining", "Owner approves convergence"]),
            Universe(id: "summer-i-turned-pretty", name: "The Summer I Turned Pretty (proposed)", rights: .unlicensedReference, developmentWindow: 2027...2030,
                     essentialArcs: ["Summer 1", "Summer 2", "Summer 3"]),
            Universe(id: "once-upon-a-time", name: "Once Upon a Time (proposed)", rights: .unlicensedReference, developmentWindow: 2028...2035, essentialArcs: ["Curse", "Breaking the curse"]),
            Universe(id: "narnia", name: "Narnia (proposed)", rights: .unlicensedReference, developmentWindow: 2029...2033, essentialArcs: ["Wardrobe", "Return"]),
            Universe(id: "hunger-games", name: "The Hunger Games (proposed)", rights: .unlicensedReference, developmentWindow: 2029...2035, essentialArcs: ["Games", "Quell", "Rebellion"]),
            Universe(id: "camp-allstaria", name: "Camp Allstaria: Reborn", rights: .original, essentialArcs: ["Pilot", "Season 1"]),
            Universe(id: "synchronised-motion", name: "Synchronised Motion", rights: .original, essentialArcs: ["Season 1"]),
            Universe(id: "superstones", name: "SuperStones", rights: .original, essentialArcs: ["The Young SuperStones"]),
        ]
        for x in u where try store.fetch(Universe.self, id: x.id) == nil { try store.save(x) }
        if try store.fetch(UniverseCharacter.self, id: "chr_zachary") == nil {
            try store.save(UniverseCharacter(id: "chr_zachary", name: "Zachary Froelicher (fictionalised)", universeID: "earth-prime",
                                             powers: ["Can enter stories as separate realities"], isOriginal: true, isOwnerAvatar: true))
        }
        if try store.fetch(UniverseCharacter.self, id: "chr_storykeeper") == nil {
            try store.save(UniverseCharacter(id: "chr_storykeeper", name: "The Storykeeper", universeID: "earth-prime", powers: ["Guards the boundaries between stories"]))
        }
        var year = 2026.0
        for s in ProductionSlate.official() where s.isStorybound {
            let id = "sbe_" + s.id.dropFirst(4)
            if try store.fetch(UniverseEntry.self, id: id) != nil { continue }
            let cat: SBCUCategory = s.title.contains("Christmas") || s.title.contains("Halloween") || s.title.contains("North Pole") ? .holidaySpecial
                : (s.format == .prequelShort ? .origin : (s.universeID == "earth-prime" ? .mainline : .adaptation))
            var e = UniverseEntry(id: id, title: s.title, universeID: s.universeID ?? "earth-prime", category: cat, releaseDate: s.targetDate,
                                  storyYear: year, characterIDs: s.involvement.ownerOnScreen ? ["chr_zachary"] : [], slateEntryID: s.id)
            if s.format == .prequelShort { e.storyYear = 2025.5 }   // prequel happens before the Beginning
            try store.save(e); year += 0.25
        }
    }

    public func viewingOrder(_ order: ViewingOrder, universeID: String? = nil, characterID: String? = nil) throws -> [UniverseEntry] {
        let all = try entries()
        switch order {
        case .release, .complete: return all.sorted { ($0.releaseDate, $0.title) < ($1.releaseDate, $1.title) }
        case .chronological: return all.sorted { ($0.storyYear, $0.releaseDate) < ($1.storyYear, $1.releaseDate) }
        case .universe: return all.filter { universeID == nil || $0.universeID == universeID }.sorted { $0.storyYear < $1.storyYear }
        case .character: return all.filter { characterID != nil && $0.characterIDs.contains(characterID!) }.sorted { $0.storyYear < $1.storyYear }
        case .mainlineOnly: return all.filter { [.mainline, .convergence].contains($0.category) }.sorted { $0.storyYear < $1.storyYear }
        }
    }

    /// Productions per calendar year (goal: at least five Storybound productions per year).
    public func productionsPerYear() throws -> [Int: Int] {
        Dictionary(grouping: try entries(), by: { Int($0.releaseDate.prefix(4)) ?? 0 }).mapValues { $0.count }
    }

    public func completeArc(universeID: String, arc: String) throws -> Universe {
        guard var u = try store.fetch(Universe.self, id: universeID) else { throw JobError.notFound(universeID) }
        if !u.completedArcs.contains(arc) { u.completedArcs.append(arc) }
        try store.save(u); return u
    }

    /// Converges a completed universe with Earth Prime — only when eligible and explicitly approved.
    public func converge(universeID: String, approvedByOwner: Bool, at: Date = Date()) throws -> Universe {
        guard var u = try store.fetch(Universe.self, id: universeID) else { throw JobError.notFound(universeID) }
        guard approvedByOwner, u.eligibleForConvergence else {
            throw ContinuityError.notEligible(u.name, missing: Array(Set(u.essentialArcs).subtracting(u.completedArcs)).sorted())
        }
        u.convergedWithEarthPrime = at; try store.save(u)
        try store.save(ContinuityEvent(universeID: universeID, storyYear: Double(Calendar(identifier: .gregorian).component(.year, from: at)),
                                       summary: "\(u.name) converged with Earth Prime", characterIDs: [], kind: .convergence))
        return u
    }

    /// Checks a screenplay against established continuity before major changes are accepted.
    public func check(screenplay text: String, universeID: String, storyYear: Double) throws -> [ContinuityIssue] {
        var issues: [ContinuityIssue] = []
        let sp = FountainParser.parse(text)
        var speakers = Set<String>()
        for el in sp.elements { if case .character(let n, _, _) = el { speakers.insert(n.uppercased()) } }
        let upper = text.uppercased()
        let chars = try characters()
        let deaths = try events().filter { $0.kind == .death }
        for c in chars {
            let key = c.name.uppercased().components(separatedBy: " (").first!
            let first = key.components(separatedBy: " ").first!
            let appears = speakers.contains(key) || speakers.contains(first)
            if appears, c.status == .deceased, let d = deaths.first(where: { $0.characterIDs.contains(c.id) }), d.storyYear <= storyYear,
               c.alternateOfCharacterID == nil, !upper.contains("FLASHBACK") {
                issues.append(.init(severity: "major", message: "\(c.name) died (\(d.summary)) but speaks in a scene set after their death, with no flashback or alternate version."))
            }
            if appears, c.universeID != universeID, c.universeID != "earth-prime",
               let u = try store.fetch(Universe.self, id: c.universeID), u.convergedWithEarthPrime == nil, !upper.contains("CROSSOVER") {
                issues.append(.init(severity: "minor", message: "\(c.name) belongs to \(u.name); mark the production as a crossover or explain the travel."))
            }
            if appears, let by = c.birthYear {
                let age = Int(storyYear) - by
                if let m = upper.range(of: "\(first), \\d{1,3}", options: .regularExpression) ?? upper.range(of: "\(first) \\(\\d{1,3}\\)", options: .regularExpression) {
                    let stated = Int(upper[m].filter(\.isNumber)) ?? age
                    if abs(stated - age) > 1 { issues.append(.init(severity: "major", message: "\(c.name) is introduced as \(stated) but continuity says \(age) in \(Int(storyYear)).")) }
                }
            }
        }
        return issues
    }
}

public enum ContinuityError: Error, CustomStringConvertible, Equatable {
    case notEligible(String, missing: [String])
    public var description: String {
        switch self { case .notEligible(let n, let m): return "\(n) is not eligible for convergence; unfinished essential arcs: \(m.joined(separator: ", ")). Owner approval is also required." }
    }
}
