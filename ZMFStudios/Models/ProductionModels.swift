import Foundation
import SwiftData

enum ProductionFormat: String, CaseIterable, Identifiable, Codable {
    case series = "Television Series"
    case feature = "Feature Film"
    case short = "Short Film"
    case trailer = "Trailer"
    var id: String { rawValue }
    var symbol: String {
        switch self { case .series: "tv"; case .feature: "film"; case .short: "film.circle"; case .trailer: "sparkles.tv" }
    }
}

enum AspectRatioOption: String, CaseIterable, Identifiable, Codable {
    case widescreen = "16:9", vertical = "9:16", scope = "2.39:1", square = "1:1"
    var id: String { rawValue }
    /// Render size for a given output height class (720/1080/2160).
    func renderSize(height: Int) -> CGSize {
        switch self {
        case .widescreen: return CGSize(width: Double(height) * 16 / 9, height: Double(height))
        case .vertical: return CGSize(width: Double(height) * 9 / 16, height: Double(height))
        case .scope: return CGSize(width: Double(height) * 16 / 9, height: Double(height)) // letterboxed inside 16:9
        case .square: return CGSize(width: Double(height), height: Double(height))
        }
    }
    var letterboxRatio: Double? { self == .scope ? 2.39 : nil }
}

enum AdaptationMode: String, CaseIterable, Identifiable, Codable {
    case original = "Original Story"
    case faithful = "Faithful Adaptation"
    case cinematic = "Cinematic Adaptation"
    case season = "Season Adaptation"
    case custom = "Custom Adaptation"
    var id: String { rawValue }
    var guidance: String {
        switch self {
        case .original: "Write an original story from the user's prompt."
        case .faithful: "Preserve the source's narrative, characters, relationships and major events. Do not invent major plot points."
        case .cinematic: "Translate prose into visual scenes; preserve the core storyline, compress interior monologue into action and dialogue."
        case .season: "Divide the source into episodes along natural narrative arcs, not equal page counts. Each episode needs its own turn and cliffhanger."
        case .custom: "Apply the user's recorded changes while keeping essential plot and character development."
        }
    }
}

enum ProductionStatus: String, Codable, CaseIterable {
    case development = "In Development"
    case scripting = "Screenplay"
    case preProduction = "Pre-Production"
    case filming = "Filming"
    case postProduction = "Post-Production"
    case released = "Released"
}

@Model
final class Production {
    @Attribute(.unique) var uid: UUID = UUID()
    var title: String = ""
    var logline: String = ""
    var synopsis: String = ""
    var format: String = ProductionFormat.series.rawValue
    var genres: [String] = []
    var aspectRatio: String = AspectRatioOption.widescreen.rawValue
    var targetMinutes: Int = 45
    var trailerSeconds: Int = 60
    var episodeCount: Int = 1
    var seasonCount: Int = 1
    var adaptationMode: String = AdaptationMode.original.rawValue
    var storyPrompt: String = ""
    /// Custom adaptation changes are stored separately from the source material.
    var customChanges: String = ""
    var status: String = ProductionStatus.development.rawValue
    var worldName: String = ""
    var posterFile: String?
    var backdropFile: String?
    var finalCutFile: String?
    var trailerFile: String?
    var finalCutIsComplete: Bool = false
    var finalCutReport: String = ""
    var watchProgress: Double = 0
    var onWatchlist: Bool = false
    var isDemo: Bool = false
    var universeName: String = ""
    var outline: String = ""
    var releaseDate: Date?
    var createdAt: Date = Date()

    // Omniverse registration (permanent codes; see OmniverseModels.swift)
    var omniCode: String = ""
    var universeCode: String = ""
    var phaseNumber: Int = -1
    var releaseOrder: Int = 0
    var inUniverseYear: Int?
    var canonRole: String = CanonRole.canon.rawValue
    var parentProductionCode: String?
    var registrationClass: String = ""
    var rights: String = RightsStatus.original.rawValue
    var isAutonomous: Bool = false

    // V0.2.0 Autopilot: the uploaded production development plan and where the run stands (all additive).
    var developmentPlan: String = ""
    var planFileName: String?
    var visualStyle: String = ""
    var autopilotStage: Int = -1          // -1 = not on autopilot; otherwise AutopilotStage.rawValue
    var autopilotAwaitingApproval: Bool = false
    var autopilotLog: String = ""

    @Relationship(deleteRule: .cascade, inverse: \StoryCharacter.production) var characters: [StoryCharacter] = []
    @Relationship(deleteRule: .cascade, inverse: \Episode.production) var episodes: [Episode] = []
    @Relationship(deleteRule: .cascade, inverse: \ScreenplayRevision.production) var revisions: [ScreenplayRevision] = []
    @Relationship(deleteRule: .cascade, inverse: \CutVersion.production) var cuts: [CutVersion] = []
    @Relationship(deleteRule: .nullify, inverse: \SourceBook.productions) var sourceBook: SourceBook?

    init(title: String, format: ProductionFormat) {
        self.title = title
        self.format = format.rawValue
    }

    var productionFormat: ProductionFormat { ProductionFormat(rawValue: format) ?? .series }
    /// Target runtime of one episode / the film / the trailer, in seconds.
    var unitTargetSeconds: Double { productionFormat == .trailer ? Double(trailerSeconds) : Double(targetMinutes) * 60 }
    var aspect: AspectRatioOption { AspectRatioOption(rawValue: aspectRatio) ?? .widescreen }
    var adaptation: AdaptationMode { AdaptationMode(rawValue: adaptationMode) ?? .original }
    var productionStatus: ProductionStatus { ProductionStatus(rawValue: status) ?? .development }
    var sortedEpisodes: [Episode] { episodes.sorted { ($0.season, $0.number) < ($1.season, $1.number) } }
    var latestScreenplay: ScreenplayRevision? { revisions.max(by: { $0.createdAt < $1.createdAt }) }
    var allShots: [Shot] { sortedEpisodes.flatMap { $0.sortedScenes.flatMap { $0.sortedShots } } }
    var canon: CanonRole { CanonRole(rawValue: canonRole) ?? .canon }
    var rightsStatus: RightsStatus { RightsStatus(rawValue: rights) ?? .original }
    var isRegistered: Bool { !omniCode.isEmpty && !universeCode.isEmpty }
}

@Model
final class StoryCharacter {
    var name: String = ""
    var roleType: String = RoleType.supporting.rawValue
    var summary: String = ""
    var ageRange: String = ""
    var appearanceNeeds: String = ""
    var arc: String = ""
    var requiredSkills: [String] = []
    var auditionNotes: String = ""
    var auditionTakeFile: String?
    var isPlaceholder: Bool = false
    /// Permanent Omniverse character this role portrays (C-xxxx). The actor is separate and never implies kinship.
    var omniCharacterCode: String?
    var production: Production?
    var actor: DigitalActor?

    init(name: String, role: RoleType, summary: String = "") {
        self.name = name
        self.roleType = role.rawValue
        self.summary = summary
    }
    var role: RoleType { RoleType(rawValue: roleType) ?? .supporting }
}

enum RoleType: String, CaseIterable, Identifiable, Codable {
    case lead = "Lead", supporting = "Supporting", recurring = "Recurring", guest = "Guest"
    case background = "Background", antagonist = "Antagonist", romantic = "Romantic Interest"
    case family = "Family", stunt = "Stunt"
    var id: String { rawValue }
}

@Model
final class Episode {
    var season: Int = 1
    var number: Int = 1
    var title: String = ""
    var synopsis: String = ""
    var targetMinutes: Int = 45
    var finalCutFile: String?
    var watchProgress: Double = 0
    @Relationship(deleteRule: .cascade, inverse: \SceneItem.episode) var scenes: [SceneItem] = []
    var production: Production?

    init(season: Int, number: Int, title: String, targetMinutes: Int) {
        self.season = season
        self.number = number
        self.title = title
        self.targetMinutes = targetMinutes
    }
    var sortedScenes: [SceneItem] { scenes.sorted { $0.number < $1.number } }
    var estimatedSeconds: Double { scenes.reduce(0) { $0 + $1.estimatedSeconds } }
    var code: String { String(format: "S%02dE%02d", season, number) }
}

@Model
final class SceneItem {
    var number: Int = 1
    var heading: String = ""
    var location: String = ""
    var timeOfDay: String = "DAY"
    var interior: Bool = true
    var summary: String = ""
    var screenplayText: String = ""
    var estimatedSeconds: Double = 0
    var storyDay: Int = 1
    var characterNames: [String] = []
    var mood: String = ""
    var weather: String = ""
    var sourceReference: String = ""
    @Relationship(deleteRule: .cascade, inverse: \Shot.scene) var shots: [Shot] = []
    var episode: Episode?

    init(number: Int, heading: String, summary: String) {
        self.number = number
        self.heading = heading
        self.summary = summary
    }
    var sortedShots: [Shot] { shots.sorted { $0.order < $1.order } }
}

enum ShotType: String, CaseIterable, Identifiable, Codable {
    case establishing = "Establishing", wide = "Wide", medium = "Medium", closeUp = "Close-Up"
    case extremeCloseUp = "Extreme Close-Up", overShoulder = "Over-the-Shoulder", reaction = "Reaction"
    case tracking = "Tracking", handheld = "Handheld", staticShot = "Static", dolly = "Dolly", pov = "Point-of-View"
    var id: String { rawValue }
    var lens: String {
        switch self {
        case .establishing, .wide: "24mm"
        case .medium, .tracking, .handheld, .dolly, .staticShot: "35mm"
        case .overShoulder: "50mm"
        case .closeUp, .reaction: "85mm"
        case .extremeCloseUp: "100mm macro"
        case .pov: "28mm"
        }
    }
}

enum ShotStatus: String, Codable, CaseIterable {
    case planned = "Planned"
    case storyboarded = "Storyboarded"
    case previewOnly = "Motion Preview Only"
    case rendered = "Virtual Production Render"
    case footageReady = "Live-Action Footage"
    case approved = "Approved"
}

@Model
final class Shot {
    var code: String = ""
    var order: Int = 0
    var shotType: String = ShotType.medium.rawValue
    var cameraDirection: String = ""
    var lens: String = "35mm"
    var lighting: String = ""
    var dialogue: String = ""
    var action: String = ""
    var intendedSeconds: Double = 4
    var actorNames: [String] = []
    var wardrobeNote: String = ""
    var locationName: String = ""
    var seed: Int = 0
    var modelVersion: String = ""
    var status: String = ShotStatus.planned.rawValue
    var storyboardFile: String?
    /// J.A.R.V.I.S.'s shot design (VFX, SFX incl. custom-synthesised ones, set, camera, ambience, grade) as JSON.
    var aiDesign: String = ""
    @Relationship(deleteRule: .cascade, inverse: \Take.shot) var takes: [Take] = []
    var scene: SceneItem?

    init(code: String, order: Int, type: ShotType) {
        self.code = code
        self.order = order
        self.shotType = type.rawValue
        self.lens = type.lens
        self.seed = Int.random(in: 1...999_999)
    }
    var type: ShotType { ShotType(rawValue: shotType) ?? .medium }
    var shotStatus: ShotStatus { ShotStatus(rawValue: status) ?? .planned }
    var approvedTake: Take? { takes.first(where: { $0.approved }) }
}

/// What a take's media actually is. The final-cut status depends on this, so it is never inflated.
enum TakeMediaKind: String, Codable, CaseIterable {
    case filmedFootage = "Filmed Live-Action"
    case importedFootage = "Imported Live-Action"
    case transformedFootage = "Transformed Footage"
    case generatedStill = "Generated Still"
    case motionPreview = "Motion Preview (not filmed)"
    case storyboard = "Storyboard"
    /// Filmed on ZMF's virtual stage: cast performers (2.5D, from approved references) on a generated or CGI set,
    /// with VFX/SFX and dialogue. Real rendered video — but never counted or labelled as live-action footage.
    case virtualProduction = "Virtual Production Render"
    var isLiveAction: Bool { self == .filmedFootage || self == .importedFootage || self == .transformedFootage }
    /// Counts as coverage for a complete cut (live action or a rendered virtual-production take).
    var coversShot: Bool { isLiveAction || self == .virtualProduction }
}

@Model
final class Take {
    var number: Int = 1
    var mediaFile: String = ""
    var mediaKind: String = TakeMediaKind.importedFootage.rawValue
    var approved: Bool = false
    var blooperCandidate: Bool = false
    var inPoint: Double = 0
    var outPoint: Double = 0
    var directorNote: String = ""
    var qualityData: Data = Data()
    var createdAt: Date = Date()
    var shot: Shot?

    init(number: Int, mediaFile: String, kind: TakeMediaKind) {
        self.number = number
        self.mediaFile = mediaFile
        self.mediaKind = kind.rawValue
    }
    var kind: TakeMediaKind { TakeMediaKind(rawValue: mediaKind) ?? .importedFootage }
    var quality: QualityReport? {
        get { JSONBlob.decode(QualityReport.self, from: qualityData) }
        set { qualityData = newValue.map { JSONBlob.encode($0) } ?? Data() }
    }
}

/// Measured output quality. Kept strictly separate from career XP.
struct QualityReport: Codable, Hashable {
    var measuredAt: Date = Date()
    var sharpness: Double = 0          // Laplacian variance, normalised 0–1
    var exposure: Double = 0           // mean luminance 0–1
    var faceDetected: Bool = false
    var faceConfidence: Double = 0
    var identityDistance: Double?      // Vision feature-print distance to approved reference (lower = closer)
    var durationSeconds: Double = 0
    var notes: [String] = []

    var identityConsistency: Double? {
        guard let d = identityDistance else { return nil }
        return max(0, min(1, 1 - d / 1.2))
    }
    var overall: Double {
        var parts = [sharpness, 1 - abs(exposure - 0.5) * 2]
        if faceDetected { parts.append(faceConfidence) }
        if let c = identityConsistency { parts.append(c) }
        return parts.reduce(0, +) / Double(parts.count)
    }
}

@Model
final class ScreenplayRevision {
    var createdAt: Date = Date()
    var stage: String = ""
    var fountainText: String = ""
    var estimatedMinutes: Double = 0
    var engine: String = ""
    var note: String = ""
    var approved: Bool = false
    var production: Production?

    init(stage: String, fountainText: String, estimatedMinutes: Double, engine: String, note: String = "") {
        self.stage = stage
        self.fountainText = fountainText
        self.estimatedMinutes = estimatedMinutes
        self.engine = engine
        self.note = note
    }
}

@Model
final class CutVersion {
    var name: String = "Theatrical Cut"
    var kind: String = "theatrical"
    var fileName: String = ""
    var createdAt: Date = Date()
    var durationSeconds: Double = 0
    var liveActionShots: Int = 0
    var previewShots: Int = 0
    var missingShots: Int = 0
    var renderedShots: Int = 0
    var approved: Bool = false
    var production: Production?

    init(name: String, kind: String, fileName: String) {
        self.name = name
        self.kind = kind
        self.fileName = fileName
    }
    var isCompleteLiveAction: Bool { previewShots == 0 && missingShots == 0 && renderedShots == 0 && liveActionShots > 0 }
    /// Every shot covered by live action or a rendered virtual-production take.
    var isComplete: Bool { previewShots == 0 && missingShots == 0 && liveActionShots + renderedShots > 0 }
    var coverageLabel: String {
        if isCompleteLiveAction { return "Complete live action" }
        if isComplete { return "Complete · \(liveActionShots) live-action, \(renderedShots) virtual-production rendered" }
        return "Incomplete: \(previewShots) previews, \(missingShots) unfilmed"
    }
}

// MARK: - Books

@Model
final class SourceBook {
    @Attribute(.unique) var uid: UUID = UUID()
    var title: String = ""
    var author: String = ""
    var fileName: String = ""
    var format: String = ""
    var pageCount: Int = 0
    var wordCount: Int = 0
    var rightsConfirmed: Bool = false
    var analysisData: Data = Data()
    var analyzedAt: Date?
    var importedAt: Date = Date()
    @Relationship(deleteRule: .cascade, inverse: \Chapter.book) var chapters: [Chapter] = []
    var productions: [Production] = []

    init(title: String, fileName: String, format: String) {
        self.title = title
        self.fileName = fileName
        self.format = format
    }
    var sortedChapters: [Chapter] { chapters.sorted { $0.index < $1.index } }
    var analysis: BookAnalysis? {
        get { JSONBlob.decode(BookAnalysis.self, from: analysisData) }
        set { analysisData = newValue.map { JSONBlob.encode($0) } ?? Data() }
    }
}

@Model
final class Chapter {
    var index: Int = 0
    var title: String = ""
    var text: String = ""
    var wordCount: Int = 0
    var summary: String = ""
    var summaryEngine: String = ""
    var characterMentions: [String] = []
    var locations: [String] = []
    var book: SourceBook?

    init(index: Int, title: String, text: String) {
        self.index = index
        self.title = title
        self.text = text
        self.wordCount = text.split(whereSeparator: { $0.isWhitespace }).count
    }
}

struct BookAnalysis: Codable, Hashable {
    struct CharacterEntry: Codable, Hashable { var name: String; var mentions: Int; var firstChapter: Int; var coOccurs: [String] }
    struct EventEntry: Codable, Hashable { var chapter: Int; var text: String }
    var characters: [CharacterEntry] = []
    var locations: [String] = []
    var themes: [String] = []
    var timeline: [EventEntry] = []
    var dialogueSamples: [EventEntry] = []
    var partSummaries: [String] = []
    var bookSummary: String = ""
    var engine: String = ""
}

// MARK: - Worlds, wardrobe, jobs, audio

@Model
final class World {
    var name: String = ""
    var era: String = "Present day"
    var palette: String = ""
    var geography: String = ""
    var notes: String = ""
    var createdAt: Date = Date()
    @Relationship(deleteRule: .cascade, inverse: \LocationItem.world) var locations: [LocationItem] = []
    init(name: String) { self.name = name }
}

@Model
final class LocationItem {
    var name: String = ""
    var interior: Bool = true
    var details: String = ""
    var lighting: String = ""
    var weather: String = ""
    var layoutNotes: String = ""
    var referenceFiles: [String] = []
    var world: World?
    init(name: String, interior: Bool, details: String) {
        self.name = name
        self.interior = interior
        self.details = details
    }
}

@Model
final class WardrobeItem {
    var name: String = ""
    var preset: String = "Casual"
    var shirt: String = ""
    var pants: String = ""
    var shoes: String = ""
    var jacket: String = ""
    var accessories: String = ""
    var hairstyle: String = ""
    var makeup: String = ""
    var palette: String = ""
    var characterName: String = ""
    var productionTitle: String = ""
    var storyDay: Int = 1
    init(name: String, preset: String) {
        self.name = name
        self.preset = preset
    }
    var summary: String {
        [jacket, shirt, pants, shoes, accessories].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

@Model
final class RenderJob {
    @Attribute(.unique) var uid: UUID = UUID()
    var kind: String = ""
    var title: String = ""
    var productionTitle: String = ""
    var status: String = JobStatus.queued.rawValue
    var progress: Double = 0
    var completedSteps: Int = 0
    var totalSteps: Int = 1
    var checkpointData: Data = Data()
    var log: String = ""
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    init(kind: String, title: String, productionTitle: String, totalSteps: Int) {
        self.kind = kind
        self.title = title
        self.productionTitle = productionTitle
        self.totalSteps = max(1, totalSteps)
    }
    var jobStatus: JobStatus { JobStatus(rawValue: status) ?? .queued }
}

enum JobStatus: String, Codable { case queued = "Queued", running = "Running", paused = "Paused", interrupted = "Interrupted", done = "Done", failed = "Failed", cancelled = "Cancelled" }

@Model
final class AudioAsset {
    var name: String = ""
    var layer: String = AudioLayer.ambience.rawValue
    var fileName: String = ""
    var duration: Double = 0
    var origin: String = "Procedural (generated on device)"
    var createdAt: Date = Date()
    init(name: String, layer: AudioLayer, fileName: String, duration: Double, origin: String) {
        self.name = name
        self.layer = layer.rawValue
        self.fileName = fileName
        self.duration = duration
        self.origin = origin
    }
}

enum AudioLayer: String, CaseIterable, Identifiable, Codable {
    case dialogue = "Dialogue", voiceOver = "Voice-Over", ambience = "Ambience", foley = "Foley"
    case sfx = "Sound Effects", music = "Music", crowd = "Crowd"
    var id: String { rawValue }
}

/// The billing rule: inside a production (scripts, shots, subtitles, table reads, prompts, stream pages) a performer is
/// always called by their CHARACTER's name. The actor's name appears only in casting and in credits.
enum CharacterBilling {
    /// Name used on screen and in every production document.
    static func screenName(_ c: StoryCharacter) -> String { c.name.capitalized }
    /// Credits / casting only.
    static func playedBy(_ c: StoryCharacter) -> String {
        guard let a = c.actor else { return "Uncast" }
        return "played by \(a.displayName)"
    }
    static func creditLine(_ c: StoryCharacter) -> String {
        guard let a = c.actor else { return screenName(c) }
        return "\(screenName(c)) — \(a.displayName)"
    }
}
