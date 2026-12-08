import Foundation
import SwiftData

// MARK: - ZMF CINEMATIC UNIVERSE — THE INFINITE OMNIVERSE
//
// Canon is append-only: nothing here is overwritten without a CanonRevision record or a new alternate timeline.
// Fictional relationships (WorldTreeDNA) are stored only between fictional characters — never real people.

enum UniverseKind: String, CaseIterable, Identifiable, Codable {
    case universe = "Universe"
    case realm = "Realm"
    case alternateTimeline = "Alternate Timeline"
    case earthPrime = "Earth Prime"
    var id: String { rawValue }
    var symbol: String {
        switch self { case .universe: "circle.hexagongrid"; case .realm: "mountain.2"; case .alternateTimeline: "arrow.triangle.branch"; case .earthPrime: "globe.americas.fill" }
    }
}

enum CanonVisibility: String, CaseIterable, Identifiable, Codable {
    case revealed = "Revealed"
    case classified = "Classified"   // shown on the map as a redacted node
    case hidden = "Hidden"           // not shown to audiences at all
    var id: String { rawValue }
}

enum RightsStatus: String, CaseIterable, Identifiable, Codable {
    case original = "Original (studio-owned)"
    case userSource = "User-supplied source (adaptation rights unverified)"
    case licensed = "Licensed (rights recorded)"
    case thirdPartyRestricted = "Third-party IP — private, non-commercial only"
    var id: String { rawValue }
    /// Exports, publishing and autonomous use are blocked for restricted material.
    var isRestricted: Bool { self == .thirdPartyRestricted || self == .userSource }
}

/// The single root record.
@Model
final class OmniverseRecord {
    var name: String = "ZMF Cinematic Universe — The Infinite Omniverse"
    var canonLaw: String = ""
    var currentPhase: Int = 0
    var nextUniverseNumber: Int = 7
    var nextProductionNumber: Int = 1
    var nextCharacterNumber: Int = 1
    var nextEventNumber: Int = 1
    var nextMiscNumber: Int = 1
    var createdAt: Date = Date()
    init() {}
}

/// Universe, Realm, Timeline and Earth Prime nodes (distinguished by `kind`). Codes are permanent.
@Model
final class OmniUniverse {
    @Attribute(.unique) var code: String = ""
    var name: String = ""
    var summary: String = ""
    var kind: String = UniverseKind.universe.rawValue
    var genreProfile: [String] = []
    var tone: String = ""
    /// Universe-specific rules checked by the continuity AI (e.g. "no supernatural powers").
    var rules: [String] = []
    var allowsPowers: Bool = false
    var visibility: String = CanonVisibility.revealed.rawValue
    /// The phase in which audiences learn this node exists.
    var revealPhase: Int = 0
    var rights: String = RightsStatus.original.rawValue
    var rightsNote: String = ""
    var parentCode: String?
    var divergenceNote: String = ""
    var mapX: Double = 0.5
    var mapY: Double = 0.5
    var createdAt: Date = Date()

    init(code: String, name: String, kind: UniverseKind = .universe) {
        self.code = code
        self.name = name
        self.kind = kind.rawValue
    }
    var universeKind: UniverseKind { UniverseKind(rawValue: kind) ?? .universe }
    var canonVisibility: CanonVisibility { CanonVisibility(rawValue: visibility) ?? .revealed }
    var rightsStatus: RightsStatus { RightsStatus(rawValue: rights) ?? .original }
    func isVisibleToAudience(currentPhase: Int) -> Bool { canonVisibility == .revealed && revealPhase <= currentPhase }
}

@Model
final class OmniSaga {
    @Attribute(.unique) var code: String = ""
    var title: String = ""
    var order: Int = 0
    var summary: String = ""
    init(code: String, title: String, order: Int) { self.code = code; self.title = title; self.order = order }
}

enum PhaseStatus: String, Codable { case active = "Active", planned = "Planned", complete = "Complete" }

@Model
final class OmniPhase {
    @Attribute(.unique) var number: Int = 0
    var title: String = ""
    var sagaCode: String = ""
    var arc: String = ""
    /// Slate in release order (production codes once greenlit, or planned titles prefixed "PLANNED: ").
    var slate: [String] = []
    var returningCharacterCodes: [String] = []
    var newCharacterCodes: [String] = []
    var newUniverseCodes: [String] = []
    var crossoverCodes: [String] = []
    var consequences: [String] = []
    var finale: String = ""
    var postCreditScenes: [String] = []
    var seeds: [String] = []
    var resolvedSeeds: [String] = []
    var status: String = PhaseStatus.planned.rawValue
    var generatedBy: String = ""
    var createdAt: Date = Date()
    init(number: Int, title: String, sagaCode: String) { self.number = number; self.title = title; self.sagaCode = sagaCode }
    var phaseStatus: PhaseStatus { PhaseStatus(rawValue: status) ?? .planned }
}

enum LifeStatus: String, CaseIterable, Identifiable, Codable {
    case alive = "Alive", deceased = "Deceased", unknown = "Unknown"
    var id: String { rawValue }
}

/// A fictional character with a permanent code. Separate from the digital actor who portrays them.
@Model
final class OmniCharacter {
    @Attribute(.unique) var code: String = ""
    var name: String = ""
    var universeCode: String = ""
    var summary: String = ""
    var lifeStatus: String = LifeStatus.alive.rawValue
    var birthYear: Int?
    var deathYear: Int?
    var deathProductionCode: String?
    var species: String = "Human"
    var powers: [String] = []
    /// Fictional genetic / mythic origin (never real genealogy).
    var fictionalOrigin: String = ""
    /// CharacterVariant: the code of the prime character this is a counterpart of.
    var variantOfCode: String?
    var firstProductionCode: String = ""
    var appearanceCodes: [String] = []
    var visibility: String = CanonVisibility.revealed.rawValue
    var createdAt: Date = Date()

    init(code: String, name: String, universeCode: String) {
        self.code = code
        self.name = name
        self.universeCode = universeCode
    }
    var status: LifeStatus { LifeStatus(rawValue: lifeStatus) ?? .alive }
}

enum RelationshipKind: String, CaseIterable, Identifiable, Codable {
    case parent = "Parent of", adoptiveParent = "Adoptive parent of", sibling = "Sibling of", halfSibling = "Half-sibling of"
    case spouse = "Married to", romance = "Romantic partner of", formerRomance = "Former partner of"
    case friend = "Friend of", rival = "Rival of", mentor = "Mentor of", enemy = "Enemy of"
    case ancestor = "Ancestor of", divineAncestor = "Divine ancestor of", geneticOrigin = "Genetic source of"
    case counterpart = "Alternate-reality counterpart of", crossUniverse = "Cross-universe bond with"
    var id: String { rawValue }
    var isFamily: Bool { [.parent, .adoptiveParent, .sibling, .halfSibling, .spouse, .ancestor, .divineAncestor, .geneticOrigin].contains(self) }
    var isSymmetric: Bool { [.sibling, .halfSibling, .spouse, .romance, .formerRomance, .friend, .rival, .enemy, .counterpart, .crossUniverse].contains(self) }
}

/// WorldTreeDNA edge — FamilyRelationship and CharacterRelationship in one table (`kind.isFamily`).
@Model
final class OmniRelationship {
    var fromCode: String = ""
    var toCode: String = ""
    var kind: String = RelationshipKind.friend.rawValue
    var establishedIn: String = ""
    var notes: String = ""
    var revealed: Bool = true
    var createdAt: Date = Date()
    init(from: String, to: String, kind: RelationshipKind, establishedIn: String = "") {
        self.fromCode = from; self.toCode = to; self.kind = kind.rawValue; self.establishedIn = establishedIn
    }
    var relationship: RelationshipKind { RelationshipKind(rawValue: kind) ?? .friend }
}

enum LoreKind: String, CaseIterable, Identifiable, Codable {
    case location = "Location", civilization = "Civilization", artifact = "Artifact", power = "Power"
    var id: String { rawValue }
    var symbol: String { switch self { case .location: "mappin.and.ellipse"; case .civilization: "building.columns"; case .artifact: "diamond"; case .power: "bolt.fill" } }
}

/// Location, Civilization, Artifact and Power entries.
@Model
final class OmniLore {
    @Attribute(.unique) var code: String = ""
    var kind: String = LoreKind.location.rawValue
    var name: String = ""
    var universeCode: String = ""
    var summary: String = ""
    var firstProductionCode: String = ""
    var visibility: String = CanonVisibility.revealed.rawValue
    init(code: String, kind: LoreKind, name: String, universeCode: String) {
        self.code = code; self.kind = kind.rawValue; self.name = name; self.universeCode = universeCode
    }
    var loreKind: LoreKind { LoreKind(rawValue: kind) ?? .location }
}

@Model
final class CanonicalEvent {
    @Attribute(.unique) var code: String = ""
    var title: String = ""
    var summary: String = ""
    var universeCode: String = ""
    var inUniverseYear: Int?
    var productionCode: String = ""
    var characterCodes: [String] = []
    var kind: String = "Event"
    var revealed: Bool = true
    var createdAt: Date = Date()
    init(code: String, title: String, universeCode: String, productionCode: String) {
        self.code = code; self.title = title; self.universeCode = universeCode; self.productionCode = productionCode
    }
}

/// CrossoverEvent and ConvergenceEvent (`isConvergence`).
@Model
final class OmniCrossover {
    @Attribute(.unique) var code: String = ""
    var title: String = ""
    var summary: String = ""
    var isConvergence: Bool = false
    var universeCodes: [String] = []
    var phaseNumber: Int = 0
    var visibility: String = CanonVisibility.hidden.rawValue
    var productionCode: String?
    init(code: String, title: String, isConvergence: Bool) { self.code = code; self.title = title; self.isConvergence = isConvergence }
    var canonVisibility: CanonVisibility { CanonVisibility(rawValue: visibility) ?? .hidden }
}

enum RegistrationClass: String, CaseIterable, Identifiable, Codable {
    case existing = "A · Existing universe"
    case newUniverse = "B · New universe"
    case alternateTimeline = "C · Alternate timeline"
    case undiscoveredRealm = "D · Undiscovered realm"
    case earthPrime = "E · Earth Prime"
    var id: String { rawValue }
    var letter: String { String(rawValue.prefix(1)) }
}

@Model
final class ConnectionPlan {
    var productionCode: String = ""
    var registration: String = RegistrationClass.existing.rawValue
    var universeCode: String = ""
    var method: String = ""
    var characterCodes: [String] = []
    var universeCodes: [String] = []
    var justification: String = ""
    var intendedPhase: Int = 0
    var prerequisites: [String] = []
    var crossoverCandidates: [String] = []
    /// Internal canon connection vs what audiences have been shown.
    var revealedToAudience: Bool = false
    var audienceReveal: String = ""
    var planner: String = ""
    var createdAt: Date = Date()
    init(productionCode: String, registration: RegistrationClass) {
        self.productionCode = productionCode
        self.registration = registration.rawValue
    }
    var registrationClass: RegistrationClass { RegistrationClass(rawValue: registration) ?? .existing }
}

enum ConflictCategory: String, CaseIterable, Codable {
    case history = "Character history", relationship = "Relationships", death = "Character death", age = "Character age"
    case timeline = "Timeline placement", rules = "Universe rules", powers = "Character powers", events = "Prior events"
    case locations = "Locations", crossover = "Crossover", threads = "Unresolved threads", genre = "Genre preservation", rights = "Rights"
}

enum ConflictSeverity: String, Codable { case note = "Note", warning = "Warning", blocker = "Blocker" }
enum ConflictState: String, Codable {
    case open = "Open", revised = "Resolved by canon revision", alternateTimeline = "Moved to alternate timeline"
    case acknowledged = "Acknowledged as intentional", dismissed = "Superseded"
}

@Model
final class CanonConflict {
    var code: String = ""
    var productionCode: String = ""
    var category: String = ConflictCategory.history.rawValue
    var severity: String = ConflictSeverity.warning.rawValue
    var detail: String = ""
    var subjectCode: String = ""
    var state: String = ConflictState.open.rawValue
    var resolutionNote: String = ""
    var createdAt: Date = Date()
    var resolvedAt: Date?
    init(code: String, productionCode: String, category: ConflictCategory, severity: ConflictSeverity, detail: String, subjectCode: String = "") {
        self.code = code; self.productionCode = productionCode; self.category = category.rawValue
        self.severity = severity.rawValue; self.detail = detail; self.subjectCode = subjectCode
    }
    var conflictSeverity: ConflictSeverity { ConflictSeverity(rawValue: severity) ?? .warning }
    var conflictState: ConflictState { ConflictState(rawValue: state) ?? .open }
    var isOpen: Bool { conflictState == .open }
}

/// The only way established canon changes: a documented, permanent revision record.
@Model
final class CanonRevision {
    var code: String = ""
    var targetCode: String = ""
    var field: String = ""
    var oldValue: String = ""
    var newValue: String = ""
    var reason: String = ""
    var productionCode: String = ""
    var createdAt: Date = Date()
    init(code: String, targetCode: String, field: String, oldValue: String, newValue: String, reason: String, productionCode: String) {
        self.code = code; self.targetCode = targetCode; self.field = field
        self.oldValue = oldValue; self.newValue = newValue; self.reason = reason; self.productionCode = productionCode
    }
}

/// How a production relates to canon. Trailers, cuts and deleted scenes reference their parent and create no canon.
enum CanonRole: String, CaseIterable, Identifiable, Codable {
    case canon = "Canon"
    case trailer = "Trailer (references parent)"
    case alternateCut = "Alternate cut (references parent)"
    case deletedScenes = "Deleted scenes (non-canon)"
    case promotional = "Promotional (non-canon)"
    var id: String { rawValue }
    var createsCanon: Bool { self == .canon }
}
