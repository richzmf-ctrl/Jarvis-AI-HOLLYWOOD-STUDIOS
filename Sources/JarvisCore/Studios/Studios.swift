import Foundation

/// How the owner takes part in a production. Acting is never mandatory.
public enum OwnerInvolvement: String, Codable, CaseIterable, Sendable {
    case leadActor = "Lead actor", mainCast = "Main cast", supporting = "Supporting", recurring = "Recurring",
         guestStar = "Guest star", cameo = "Cameo", optionalAppearance = "Optional appearance", optionalCameo = "Optional cameo",
         optionalLead = "Optional lead", directorOnly = "Director only", producerOnly = "Producer only", notInCast = "Not in cast"
    /// True when the owner must film or supply a performance for the production to complete.
    public var requiresOwnerPerformance: Bool { [.leadActor, .mainCast, .supporting, .recurring, .guestStar, .cameo].contains(self) }
    public var ownerOnScreen: Bool { requiresOwnerPerformance || [.optionalAppearance, .optionalCameo, .optionalLead].contains(self) }
}

/// The four production modes.
public enum ProductionApproach: String, Codable, CaseIterable, Sendable {
    case liveActionHybrid = "A — Live-action hybrid"     // owner films, JARVIS adds co-stars, sets, effects
    case autonomousDigitalCast = "B — Autonomous digital cast" // owner not in cast
    case digitalDouble = "C — Digital double"            // authorised digital version of the owner
    case audience = "D — Audience mode"                  // JARVIS completes all supported tasks; owner watches on ZMF+
    public static func `default`(for involvement: OwnerInvolvement) -> ProductionApproach {
        involvement.requiresOwnerPerformance ? .liveActionHybrid : (involvement.ownerOnScreen ? .liveActionHybrid : .autonomousDigitalCast)
    }
}

public struct StudioTheme: Codable, Equatable, Sendable {
    public var primaryHex: String, accentHex: String, backgroundHex: String
    public var motif: Motif
    public enum Motif: String, Codable, Sendable { case hearts, portal, lightning, magic, columns, fog, spotlight, snow, stars, sunrise, ocean }
}

public struct Studio: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var number: Int
    public var name: String
    public var tagline: String
    public var specializations: [String]
    public var flagshipFranchise: String?
    public var theme: StudioTheme
}

public enum StudioCatalog {
    public static let studios: [Studio] = [
        Studio(id: "everheart", number: 1, name: "EVERHEART STUDIOS", tagline: "Love stories with heart",
               specializations: ["Romance", "LGBTQ+ romance", "Sports dramas", "College dramas", "Coming-of-age", "Christmas romance"],
               flagshipFranchise: "Synchronised Motion", theme: .init(primaryHex: "#FF5A8A", accentHex: "#FFC2D4", backgroundHex: "#2A0814", motif: .hearts)),
        Studio(id: "eternity", number: 2, name: "ETERNITY STUDIOS", tagline: "Every story is a world",
               specializations: ["Storybound Cinematic Universe", "Multiverse adventures", "Adaptations", "Crossovers", "Character-origin stories", "Original interconnected productions"],
               flagshipFranchise: "Storybound", theme: .init(primaryHex: "#8A6CFF", accentHex: "#D9CCFF", backgroundHex: "#0E0827", motif: .portal)),
        Studio(id: "infinity", number: 3, name: "INFINITY STUDIOS", tagline: "Powers beyond limits",
               specializations: ["Original superheroes", "Superhero teams", "Supernatural powers", "Superhero academies", "Original villains"],
               flagshipFranchise: "SuperStones", theme: .init(primaryHex: "#FFB300", accentHex: "#FFE38A", backgroundHex: "#1A1000", motif: .lightning)),
        Studio(id: "enchanted", number: 4, name: "ENCHANTED REALMS STUDIOS", tagline: "Where magic lives",
               specializations: ["Witchcraft", "Magical academies", "Werewolves", "Fairy tales", "Supernatural fantasy"],
               flagshipFranchise: "Camp Allstaria: Reborn", theme: .init(primaryHex: "#3DDC97", accentHex: "#B8FFE0", backgroundHex: "#04180F", motif: .magic)),
        Studio(id: "olympus", number: 5, name: "OLYMPUS STUDIOS", tagline: "Legends never die",
               specializations: ["Greek mythology", "Demigods", "Gods and Titans", "Mythological adventures"],
               flagshipFranchise: nil, theme: .init(primaryHex: "#E8C25A", accentHex: "#FFF1C2", backgroundHex: "#161208", motif: .columns)),
        Studio(id: "nightmare", number: 6, name: "NIGHTMARE STUDIOS", tagline: "Fear has a home",
               specializations: ["Horror", "Slashers", "Psychological thrillers", "Supernatural mysteries"],
               flagshipFranchise: nil, theme: .init(primaryHex: "#C8102E", accentHex: "#FF8A8A", backgroundHex: "#0A0002", motif: .fog)),
        Studio(id: "realityverse", number: 7, name: "REALITYVERSE STUDIOS", tagline: "Real people. Real drama.",
               specializations: ["Reality competitions", "Dating shows", "Survival competitions", "Original reality entertainment"],
               flagshipFranchise: nil, theme: .init(primaryHex: "#FF3DCB", accentHex: "#FFC2F1", backgroundHex: "#1A0014", motif: .spotlight)),
        Studio(id: "northstar", number: 8, name: "NORTH STAR STUDIOS", tagline: "Home for the holidays",
               specializations: ["Christmas movies", "Holiday specials", "North Pole adventures", "Family entertainment"],
               flagshipFranchise: nil, theme: .init(primaryHex: "#E23C3C", accentHex: "#F5F5F5", backgroundHex: "#06180E", motif: .snow)),
        Studio(id: "genesis", number: 9, name: "GENESIS STUDIOS", tagline: "Tomorrow starts here",
               specializations: ["Science fiction", "Artificial intelligence", "Time travel", "Futuristic worlds", "Space exploration"],
               flagshipFranchise: nil, theme: .init(primaryHex: "#00D1FF", accentHex: "#B5F3FF", backgroundHex: "#020B18", motif: .stars)),
        Studio(id: "horizon", number: 10, name: "HORIZON STUDIOS", tagline: "Stories of now",
               specializations: ["Teen dramas", "Summer romance", "Contemporary stories", "Coming-of-age", "Standalone movies"],
               flagshipFranchise: nil, theme: .init(primaryHex: "#FF8A3D", accentHex: "#FFD9B8", backgroundHex: "#1A0B02", motif: .sunrise)),
    ]
    public static func studio(_ id: String) -> Studio? { studios.first { $0.id == id } }
    public static func studio(named name: String) -> Studio? {
        let n = name.uppercased()
        return studios.first { $0.name == n || $0.name.hasPrefix(n) || n.hasPrefix($0.name.replacingOccurrences(of: " STUDIOS", with: "")) }
    }
}

public enum SlateFormat: String, Codable, CaseIterable, Sendable {
    case prologueShort = "Prologue short", prequelShort = "Original prequel short", adaptationPilot = "Adaptation pilot",
         fantasyPilot = "Fantasy pilot", holidayShort = "Holiday short", feature = "Feature film", originalShort = "Original short",
         mysteryShort = "Original mystery short", season = "Season", seasonPart = "Season part", special = "Special", episode = "Episode"
    public var defaultRuntime: ClosedRange<Int> {
        switch self {
        case .prologueShort, .prequelShort, .holidayShort, .originalShort, .mysteryShort: return 8...20
        case .adaptationPilot, .fantasyPilot: return 40...60
        case .feature: return 90...105
        case .season, .seasonPart: return 240...480
        case .special: return 30...60
        case .episode: return 20...45
        }
    }
    public var projectFormat: ProductionFormat {
        switch self {
        case .feature: return .featureFilm
        case .season, .seasonPart: return .tvSeries
        case .adaptationPilot, .fantasyPilot, .episode: return .episode
        case .special: return .holidayFeature
        default: return .shortFilm
        }
    }
}

public enum SlateStatus: String, Codable, Sendable { case planned, inDevelopment, inProduction, postProduction, released, cancelled }

/// One planned production on the slate. Dates are editable internal targets, not releases.
public struct SlateEntry: StoredRecord {
    public static let kind = "slate"
    public static let scope = "slate"
    public var id: String
    public var projectID: String { Self.scope }
    public var title: String
    public var studioID: String
    public var format: SlateFormat
    public var genre: String
    public var targetDate: String           // ISO yyyy-MM-dd
    public var involvement: OwnerInvolvement
    public var isStorybound: Bool
    public var universeID: String?
    public var notes: String
    public var status: SlateStatus
    public var linkedProjectID: String?     // set only when the owner starts the production
    public var targetRuntime: ClosedRange<Int>?
    public init(id: String = newID("slt"), title: String, studioID: String, format: SlateFormat, genre: String = "", targetDate: String,
                involvement: OwnerInvolvement, isStorybound: Bool, universeID: String? = nil, notes: String = "",
                status: SlateStatus = .planned, targetRuntime: ClosedRange<Int>? = nil) {
        self.id = id; self.title = title; self.studioID = studioID; self.format = format; self.genre = genre; self.targetDate = targetDate
        self.involvement = involvement; self.isStorybound = isStorybound; self.universeID = universeID; self.notes = notes
        self.status = status; self.targetRuntime = targetRuntime ?? format.defaultRuntime
    }
    public var year: Int { Int(targetDate.prefix(4)) ?? 0 }
}

public enum ProductionSlate {
    /// The official 2026–2027 slate (32 productions, 14 Storybound). Only metadata is installed; nothing is generated.
    public static func official() -> [SlateEntry] {
        func e(_ d: String, _ t: String, _ s: String, _ f: SlateFormat, _ r: OwnerInvolvement, _ g: String, sb: Bool, u: String? = nil, notes: String = "", rt: ClosedRange<Int>? = nil) -> SlateEntry {
            SlateEntry(id: "slt_" + t.lowercased().filter { $0.isLetter || $0.isNumber }.prefix(40), title: t, studioID: s, format: f, genre: g,
                       targetDate: d, involvement: r, isStorybound: sb, universeID: u, notes: notes, targetRuntime: rt)
        }
        return [
            // 2026 — 8 productions, 5 Storybound
            e("2026-12-12", "Storybound: The Beginning", "eternity", .prologueShort, .leadActor, "Fantasy adventure", sb: true, u: "earth-prime"),
            e("2026-12-15", "MyStreet: Before the Beginning", "eternity", .prequelShort, .producerOnly, "Drama", sb: true, u: "mystreet",
              notes: "Original prequel story; source-faithful adaptation requires authorisation from the rights holder."),
            e("2026-12-18", "Storybound: Welcome to MyStreet", "eternity", .adaptationPilot, .leadActor, "Fantasy drama", sb: true, u: "mystreet",
              notes: "Adaptation pilot; without adaptation rights JARVIS plans an original reimagining."),
            e("2026-12-20", "Camp Allstaria: Reborn", "enchanted", .fantasyPilot, .leadActor, "Fantasy", sb: false, u: "camp-allstaria"),
            e("2026-12-22", "MyStreet: A Christmas Story", "eternity", .holidayShort, .optionalAppearance, "Holiday", sb: true, u: "mystreet"),
            e("2026-12-24", "Synchronised Motion: Under the Mistletoe", "everheart", .feature, .leadActor, "Christmas sports romance", sb: false,
              u: "synchronised-motion", rt: 90...105),
            e("2026-12-25", "The Christmas Wish", "northstar", .originalShort, .notInCast, "Holiday family", sb: false),
            e("2026-12-31", "Storybound: The Storykeeper", "eternity", .mysteryShort, .notInCast, "Mystery", sb: true, u: "earth-prime"),
            // 2027 Q1
            e("2027-01-15", "The Trail", "horizon", .feature, .leadActor, "Coming-of-age", sb: false),
            e("2027-01-29", "MyStreet: Season 1, Part One", "eternity", .seasonPart, .mainCast, "Fantasy drama", sb: true, u: "mystreet"),
            e("2027-02-14", "Synchronised Motion: Season 1", "everheart", .season, .leadActor, "Sports romance", sb: false, u: "synchronised-motion",
              notes: "Proposed filming start: 2027-01-20."),
            e("2027-02-26", "The Olympian Chronicles: Origins", "olympus", .feature, .notInCast, "Mythology", sb: false),
            e("2027-03-12", "Storybound: The Lightning Thief", "eternity", .feature, .mainCast, "Mythological adventure", sb: true, u: "percy-jackson",
              notes: "Requires adaptation rights; otherwise original story set in an inspired world."),
            e("2027-03-26", "Twister-Man", "infinity", .feature, .notInCast, "Superhero", sb: false),
            // Q2
            e("2027-04-09", "MyStreet: Neighborhood Diaries", "eternity", .special, .notInCast, "Slice of life", sb: true, u: "mystreet"),
            e("2027-04-23", "The Boy Next Door", "everheart", .feature, .notInCast, "Romance", sb: false),
            e("2027-05-07", "Camp Allstaria: Reborn Season 1", "enchanted", .season, .leadActor, "Fantasy", sb: false, u: "camp-allstaria"),
            e("2027-05-28", "Storybound: The Bloodline of the Ocean", "eternity", .feature, .supporting, "Mythological adventure", sb: true, u: "percy-jackson"),
            e("2027-06-18", "Synchronised Motion: The Summer of 2027", "everheart", .feature, .leadActor, "Summer sports romance", sb: false, u: "synchronised-motion"),
            e("2027-06-25", "Summer Between Us", "horizon", .feature, .notInCast, "Summer romance", sb: false),
            // Q3
            e("2027-07-09", "MyStreet: Season 1, Part Two", "eternity", .seasonPart, .mainCast, "Fantasy drama", sb: true, u: "mystreet"),
            e("2027-07-23", "The Reality House", "realityverse", .season, .producerOnly, "Reality competition", sb: false),
            e("2027-08-06", "Storybound: A Summer in Cousins Beach", "eternity", .feature, .optionalCameo, "Summer romance", sb: true, u: "summer-i-turned-pretty"),
            e("2027-08-20", "Genesis: Project Tomorrow", "genesis", .feature, .notInCast, "Science fiction", sb: false),
            e("2027-09-10", "The Young SuperStones", "infinity", .season, .producerOnly, "Superhero", sb: false, u: "superstones"),
            e("2027-09-24", "Storybound: The First Avenger — Origins", "eternity", .feature, .notInCast, "Superhero origin", sb: true, u: "marvel-licensed",
              notes: "Licensed-adaptation project: requires a licence; otherwise an original superhero origin."),
            // Q4
            e("2027-10-01", "Blackwood", "nightmare", .feature, .notInCast, "Horror", sb: false),
            e("2027-10-29", "Storybound: The Halloween Curse", "eternity", .special, .leadActor, "Halloween fantasy", sb: true, u: "earth-prime"),
            e("2027-11-12", "The Everwoods", "enchanted", .feature, .notInCast, "Supernatural fantasy", sb: false),
            e("2027-11-26", "Christmas in Evermore", "northstar", .feature, .notInCast, "Christmas", sb: false),
            e("2027-12-10", "Storybound: The North Pole Chronicles", "eternity", .special, .supporting, "Christmas fantasy", sb: true, u: "earth-prime"),
            e("2027-12-24", "December in Your Eyes", "everheart", .feature, .optionalLead, "Christmas romance", sb: false),
        ]
    }

    /// Installs slate metadata only (idempotent; never overwrites owner edits).
    @discardableResult
    public static func install(into store: ProjectStore) throws -> Int {
        var added = 0
        for entry in official() where try store.fetch(SlateEntry.self, id: entry.id) == nil { try store.save(entry); added += 1 }
        return added
    }

    /// Creates the production workspace for a slate entry when the owner chooses to start it.
    public static func startProduction(_ entryID: String, store: ProjectStore, ownerName: String) throws -> Project {
        guard var entry = try store.fetch(SlateEntry.self, id: entryID) else { throw JobError.notFound(entryID) }
        if let pid = entry.linkedProjectID, let p = try store.fetch(Project.self, id: pid) { return p }
        let studio = StudioCatalog.studio(entry.studioID)
        var p = Project(title: entry.title, format: entry.format.projectFormat, genre: entry.genre,
                        targetRuntimeMinutes: entry.targetRuntime, ownerName: ownerName, productionCompany: studio?.name ?? "ZMF Hollywood Studios")
        p.studioID = entry.studioID; p.ownerInvolvement = entry.involvement; p.productionApproach = .default(for: entry.involvement)
        p.plannedRelease = entry.targetDate; p.universeID = entry.universeID; p.slateEntryID = entry.id
        try store.save(p)
        entry.linkedProjectID = p.id; entry.status = .inDevelopment; try store.save(entry)
        return p
    }
}
