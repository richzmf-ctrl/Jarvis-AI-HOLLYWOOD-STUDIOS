import Foundation

/// A persisted, project-scoped entity stored as a JSON document.
public protocol StoredRecord: Codable, Identifiable, Equatable, Sendable where ID == String {
    static var kind: String { get }
    var projectID: String { get }
}

public func newID(_ prefix: String) -> String {
    "\(prefix)_\(UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "").prefix(16))"
}

public enum ProductionFormat: String, Codable, CaseIterable, Sendable {
    case featureFilm, holidayFeature, tvSeries, limitedSeries, shortFilm, episode, trailer
}

public enum ProductionMode: String, Codable, CaseIterable, Sendable {
    case eco = "ECO", studio = "STUDIO", cinematic = "CINEMATIC"
}

public struct Project: StoredRecord {
    public static let kind = "project"
    public var id: String
    public var projectID: String { id }
    public var title: String
    public var subtitle: String?
    public var format: ProductionFormat
    public var genre: String
    public var logline: String
    public var targetRuntimeMinutes: ClosedRange<Int>?
    public var parentProjectID: String?      // e.g. Christmas adaptation derived from the TV adaptation
    public var primaryScriptSourceID: String? // the screenplay the pipeline produces from (other imports never replace it silently)
    public var mode: ProductionMode
    public var ownerName: String
    public var productionCompany: String
    public var createdAt: Date
    public var updatedAt: Date
    // V0.2.0 — optional so V0.1.0 databases decode unchanged.
    public var studioID: String?
    public var ownerInvolvement: OwnerInvolvement?
    public var productionApproach: ProductionApproach?
    public var plannedRelease: String?        // ISO date "2026-12-24"
    public var universeID: String?
    public var slateEntryID: String?

    public init(id: String = newID("prj"), title: String, subtitle: String? = nil, format: ProductionFormat,
                genre: String, logline: String = "", targetRuntimeMinutes: ClosedRange<Int>? = nil,
                parentProjectID: String? = nil, mode: ProductionMode = .studio,
                ownerName: String = "", productionCompany: String = "", now: Date = Date()) {
        self.id = id; self.title = title; self.subtitle = subtitle; self.format = format; self.genre = genre
        self.logline = logline; self.targetRuntimeMinutes = targetRuntimeMinutes; self.parentProjectID = parentProjectID
        self.mode = mode; self.ownerName = ownerName; self.productionCompany = productionCompany
        self.createdAt = now; self.updatedAt = now
    }
}

public enum IntExt: String, Codable, Sendable { case interior = "INT", exterior = "EXT", both = "INT/EXT", unknown = "" }

/// Who performs a role in a scene.
public enum PerformerSource: String, Codable, Sendable {
    case liveActionUser      // the owner films this role themself
    case digitalActor        // a consented digital co-star rendered/composited in
    case practicalStandIn    // a physical stand-in during filming, replaced in post
    case unassigned
}

public struct SceneRecord: StoredRecord {
    public static let kind = "scene"
    public var id: String
    public var projectID: String
    public var number: Int
    public var heading: String
    public var intExt: IntExt
    public var location: String
    public var timeOfDay: String
    public var characters: [String]
    public var speakingCharacters: [String]
    public var dialogueLineCount: Int
    public var actionSummary: String
    public var props: [String]
    public var wardrobeNotes: [String]
    public var vfxNotes: [String]
    public var emotionalBeat: String?
    public var pageEighths: Int
    public var estimatedSeconds: Int
    public var requiresLiveAction: Bool
    public var requiresDigitalCoStar: Bool
    public var status: SceneStatus
    public var sourceDocumentID: String?

    public enum SceneStatus: String, Codable, Sendable { case scripted, scheduled, filmed, inPost, approved }

    public init(id: String = newID("scn"), projectID: String, number: Int, heading: String, intExt: IntExt,
                location: String, timeOfDay: String, characters: [String] = [], speakingCharacters: [String] = [],
                dialogueLineCount: Int = 0, actionSummary: String = "", props: [String] = [], wardrobeNotes: [String] = [],
                vfxNotes: [String] = [], emotionalBeat: String? = nil, pageEighths: Int = 0, estimatedSeconds: Int = 0,
                requiresLiveAction: Bool = false, requiresDigitalCoStar: Bool = false, status: SceneStatus = .scripted,
                sourceDocumentID: String? = nil) {
        self.id = id; self.projectID = projectID; self.number = number; self.heading = heading; self.intExt = intExt
        self.location = location; self.timeOfDay = timeOfDay; self.characters = characters
        self.speakingCharacters = speakingCharacters; self.dialogueLineCount = dialogueLineCount
        self.actionSummary = actionSummary; self.props = props; self.wardrobeNotes = wardrobeNotes; self.vfxNotes = vfxNotes
        self.emotionalBeat = emotionalBeat; self.pageEighths = pageEighths; self.estimatedSeconds = estimatedSeconds
        self.requiresLiveAction = requiresLiveAction; self.requiresDigitalCoStar = requiresDigitalCoStar
        self.status = status; self.sourceDocumentID = sourceDocumentID
    }
}

public struct CharacterProfile: StoredRecord {
    public static let kind = "character"
    public var id: String
    public var projectID: String
    public var name: String
    public var biography: String
    public var age: Int?
    public var personality: [String]
    public var speakingStyle: String
    public var relationships: [Relationship]
    public var performer: PerformerSource
    public var digitalActorID: String?
    public var canonLocked: Bool
    public var firstAppearanceScene: Int?
    public var sceneCount: Int
    public var dialogueLineCount: Int

    public struct Relationship: Codable, Equatable, Sendable {
        public var otherCharacter: String
        public var kind: String
        public var sharedScenes: Int
        public init(otherCharacter: String, kind: String, sharedScenes: Int = 0) {
            self.otherCharacter = otherCharacter; self.kind = kind; self.sharedScenes = sharedScenes
        }
    }

    public init(id: String = newID("chr"), projectID: String, name: String, biography: String = "", age: Int? = nil,
                personality: [String] = [], speakingStyle: String = "", relationships: [Relationship] = [],
                performer: PerformerSource = .unassigned, digitalActorID: String? = nil, canonLocked: Bool = false,
                firstAppearanceScene: Int? = nil, sceneCount: Int = 0, dialogueLineCount: Int = 0) {
        self.id = id; self.projectID = projectID; self.name = name; self.biography = biography; self.age = age
        self.personality = personality; self.speakingStyle = speakingStyle; self.relationships = relationships
        self.performer = performer; self.digitalActorID = digitalActorID; self.canonLocked = canonLocked
        self.firstAppearanceScene = firstAppearanceScene; self.sceneCount = sceneCount; self.dialogueLineCount = dialogueLineCount
    }
}

/// Consent / licensing record. Required before any real-person likeness or voice is used.
public struct ConsentRecord: Codable, Equatable, Sendable {
    public enum Subject: String, Codable, Sendable { case fictional, owner, consentingPerson }
    public var subject: Subject
    public var personName: String?
    public var coversLikeness: Bool
    public var coversVoice: Bool
    public var permittedProjects: [String]   // empty = all projects of the owner
    public var grantedOn: Date?
    public var expiresOn: Date?
    public var evidenceAssetID: String?      // signed release, recorded statement, etc.
    public var notes: String

    public init(subject: Subject, personName: String? = nil, coversLikeness: Bool = false, coversVoice: Bool = false,
                permittedProjects: [String] = [], grantedOn: Date? = nil, expiresOn: Date? = nil,
                evidenceAssetID: String? = nil, notes: String = "") {
        self.subject = subject; self.personName = personName; self.coversLikeness = coversLikeness
        self.coversVoice = coversVoice; self.permittedProjects = permittedProjects; self.grantedOn = grantedOn
        self.expiresOn = expiresOn; self.evidenceAssetID = evidenceAssetID; self.notes = notes
    }

    /// Whether the consent permits the requested use for a project at a moment in time.
    public func permits(likeness: Bool, voice: Bool, projectID: String, at date: Date = Date()) -> Bool {
        if subject == .fictional { return true }
        if subject == .consentingPerson && (evidenceAssetID == nil || grantedOn == nil) { return false }
        if let exp = expiresOn, date > exp { return false }
        if likeness && !coversLikeness { return false }
        if voice && !coversVoice { return false }
        if !permittedProjects.isEmpty && !permittedProjects.contains(projectID) { return false }
        return true
    }
}

public struct DigitalActor: StoredRecord {
    public static let kind = "digitalActor"
    public var id: String
    public var projectID: String        // home project; actors can be reused across projects
    public var actorName: String
    public var characterName: String?
    public var age: Int?
    public var heightCm: Int?
    public var appearance: String
    public var facialCharacteristics: String
    public var bodyProportions: String
    public var hair: String
    public var eyeColor: String
    public var personality: String
    public var speakingStyle: String
    public var actingCharacteristics: String
    public var wardrobe: [String]
    public var referenceImageAssetIDs: [String]   // 1–5 authorised references
    public var fullBodyAssetIDs: [String]
    public var referenceVideoAssetIDs: [String]
    public var voiceSampleAssetIDs: [String]
    public var consent: ConsentRecord
    public var identitySignature: [Float]?        // appearance embedding used for consistency checks
    public var createdAt: Date

    public init(id: String = newID("act"), projectID: String, actorName: String, characterName: String? = nil,
                age: Int? = nil, heightCm: Int? = nil, appearance: String = "", facialCharacteristics: String = "",
                bodyProportions: String = "", hair: String = "", eyeColor: String = "", personality: String = "",
                speakingStyle: String = "", actingCharacteristics: String = "", wardrobe: [String] = [],
                referenceImageAssetIDs: [String] = [], fullBodyAssetIDs: [String] = [], referenceVideoAssetIDs: [String] = [],
                voiceSampleAssetIDs: [String] = [], consent: ConsentRecord, identitySignature: [Float]? = nil,
                createdAt: Date = Date()) {
        self.id = id; self.projectID = projectID; self.actorName = actorName; self.characterName = characterName
        self.age = age; self.heightCm = heightCm; self.appearance = appearance; self.facialCharacteristics = facialCharacteristics
        self.bodyProportions = bodyProportions; self.hair = hair; self.eyeColor = eyeColor; self.personality = personality
        self.speakingStyle = speakingStyle; self.actingCharacteristics = actingCharacteristics; self.wardrobe = wardrobe
        self.referenceImageAssetIDs = referenceImageAssetIDs; self.fullBodyAssetIDs = fullBodyAssetIDs
        self.referenceVideoAssetIDs = referenceVideoAssetIDs; self.voiceSampleAssetIDs = voiceSampleAssetIDs
        self.consent = consent; self.identitySignature = identitySignature; self.createdAt = createdAt
    }

    public enum ValidationIssue: String, Equatable, Sendable {
        case tooManyReferenceImages, missingConsentEvidence, voiceNotConsented, likenessNotConsented
    }

    public func validate() -> [ValidationIssue] {
        var issues: [ValidationIssue] = []
        if referenceImageAssetIDs.count > 5 { issues.append(.tooManyReferenceImages) }
        if consent.subject == .consentingPerson {
            if consent.evidenceAssetID == nil || consent.grantedOn == nil { issues.append(.missingConsentEvidence) }
            if !referenceImageAssetIDs.isEmpty && !consent.coversLikeness { issues.append(.likenessNotConsented) }
            if !voiceSampleAssetIDs.isEmpty && !consent.coversVoice { issues.append(.voiceNotConsented) }
        }
        return issues
    }
}

public struct LocationRecord: StoredRecord {
    public static let kind = "location"
    public var id: String
    public var projectID: String
    public var name: String
    public var intExt: IntExt
    public var description: String
    public var sceneNumbers: [Int]
    public var timesOfDay: [String]
    public var virtualSetID: String?
    public var seasonalVariant: String?   // e.g. "christmas"
    public init(id: String = newID("loc"), projectID: String, name: String, intExt: IntExt, description: String = "",
                sceneNumbers: [Int] = [], timesOfDay: [String] = [], virtualSetID: String? = nil, seasonalVariant: String? = nil) {
        self.id = id; self.projectID = projectID; self.name = name; self.intExt = intExt; self.description = description
        self.sceneNumbers = sceneNumbers; self.timesOfDay = timesOfDay; self.virtualSetID = virtualSetID
        self.seasonalVariant = seasonalVariant
    }
}

public enum AssetKind: String, Codable, Sendable {
    case sourceDocument, video, audio, image, matte, model3D, environment, render, export, voiceSample, consentEvidence, other
}

/// Media asset reference. Files live inside the project's sandbox folder; edits are non-destructive.
public struct MediaAsset: StoredRecord {
    public static let kind = "asset"
    public var id: String
    public var projectID: String
    public var kind: AssetKind
    public var relativePath: String
    public var originalFilename: String
    public var sha256: String
    public var byteSize: Int64
    public var durationSeconds: Double?
    public var width: Int?
    public var height: Int?
    public var frameRate: Double?
    public var derivedFrom: String?      // parent asset id (proxy, matte, render)
    public var tags: [String]
    public var createdAt: Date
    public init(id: String = newID("ast"), projectID: String, kind: AssetKind, relativePath: String,
                originalFilename: String, sha256: String, byteSize: Int64, durationSeconds: Double? = nil,
                width: Int? = nil, height: Int? = nil, frameRate: Double? = nil, derivedFrom: String? = nil,
                tags: [String] = [], createdAt: Date = Date()) {
        self.id = id; self.projectID = projectID; self.kind = kind; self.relativePath = relativePath
        self.originalFilename = originalFilename; self.sha256 = sha256; self.byteSize = byteSize
        self.durationSeconds = durationSeconds; self.width = width; self.height = height; self.frameRate = frameRate
        self.derivedFrom = derivedFrom; self.tags = tags; self.createdAt = createdAt
    }
}

public struct Take: StoredRecord {
    public static let kind = "take"
    public var id: String
    public var projectID: String
    public var sceneNumber: Int
    public var shot: String          // e.g. "A", "B"
    public var takeNumber: Int
    public var assetID: String
    public var rating: Int           // 0–5, user-assigned
    public var isCircled: Bool       // director's preferred take
    public var notes: String
    public var recordedAt: Date
    public init(id: String = newID("tak"), projectID: String, sceneNumber: Int, shot: String = "A", takeNumber: Int,
                assetID: String, rating: Int = 0, isCircled: Bool = false, notes: String = "", recordedAt: Date = Date()) {
        self.id = id; self.projectID = projectID; self.sceneNumber = sceneNumber; self.shot = shot; self.takeNumber = takeNumber
        self.assetID = assetID; self.rating = rating; self.isCircled = isCircled; self.notes = notes; self.recordedAt = recordedAt
    }
    public var slate: String { "\(sceneNumber)\(shot)-T\(takeNumber)" }
}

public struct ShotPlan: StoredRecord {
    public static let kind = "shot"
    public var id: String
    public var projectID: String
    public var sceneNumber: Int
    public var shot: String
    public var framing: String        // WS, MS, MCU, CU, OTS, INSERT, ESTABLISHING
    public var cameraMovement: String // static, pan, dolly-in, handheld...
    public var lens: String
    public var description: String
    public var liveActionPerformers: [String]
    public var digitalPerformers: [String]
    public var coStarMarkers: [CoStarMarker]
    public var eyelineNote: String
    public var lightingNote: String
    public var needsVFX: [String]
    public init(id: String = newID("sht"), projectID: String, sceneNumber: Int, shot: String, framing: String,
                cameraMovement: String = "static", lens: String = "24mm-equiv (main)", description: String = "",
                liveActionPerformers: [String] = [], digitalPerformers: [String] = [], coStarMarkers: [CoStarMarker] = [],
                eyelineNote: String = "", lightingNote: String = "", needsVFX: [String] = []) {
        self.id = id; self.projectID = projectID; self.sceneNumber = sceneNumber; self.shot = shot; self.framing = framing
        self.cameraMovement = cameraMovement; self.lens = lens; self.description = description
        self.liveActionPerformers = liveActionPerformers; self.digitalPerformers = digitalPerformers
        self.coStarMarkers = coStarMarkers; self.eyelineNote = eyelineNote; self.lightingNote = lightingNote; self.needsVFX = needsVFX
    }
}

/// Where a digital co-star will stand in frame, in normalised frame coordinates (0…1, origin top-left).
public struct CoStarMarker: Codable, Equatable, Sendable {
    public var character: String
    public var x: Double
    public var y: Double
    public var heightFraction: Double   // how tall the co-star should appear relative to frame height
    public var eyelineX: Double
    public var eyelineY: Double
    public init(character: String, x: Double, y: Double, heightFraction: Double, eyelineX: Double, eyelineY: Double) {
        self.character = character; self.x = x; self.y = y; self.heightFraction = heightFraction
        self.eyelineX = eyelineX; self.eyelineY = eyelineY
    }
}

public struct CanonElement: StoredRecord {
    public static let kind = "canon"
    public var id: String
    public var projectID: String
    public var category: Category
    public var statement: String
    public var requiredTerms: [String]     // all must remain present in the adaptation text
    public var forbiddenTerms: [String]    // none may appear (e.g. contradictions)
    public var locked: Bool
    public var verifiedAgainstSource: Bool // false = asserted by owner, not yet checked in imported source
    public enum Category: String, Codable, Sendable { case character, relationship, storyline, theme, emotionalMoment, world }
    public init(id: String = newID("cnn"), projectID: String, category: Category, statement: String,
                requiredTerms: [String] = [], forbiddenTerms: [String] = [], locked: Bool = true, verifiedAgainstSource: Bool = false) {
        self.id = id; self.projectID = projectID; self.category = category; self.statement = statement
        self.requiredTerms = requiredTerms; self.forbiddenTerms = forbiddenTerms; self.locked = locked
        self.verifiedAgainstSource = verifiedAgainstSource
    }
}

/// A creative change proposed during adaptation. Stays "proposed" until verified/approved.
public struct AdaptationDecision: StoredRecord {
    public static let kind = "adaptationDecision"
    public var id: String
    public var projectID: String
    public var summary: String
    public var rationale: String
    public var isCreativeAddition: Bool
    public var status: Status
    public var canonConflicts: [String]
    public enum Status: String, Codable, Sendable { case proposed, approved, rejected, verifiedAgainstSource }
    public init(id: String = newID("adc"), projectID: String, summary: String, rationale: String = "",
                isCreativeAddition: Bool = true, status: Status = .proposed, canonConflicts: [String] = []) {
        self.id = id; self.projectID = projectID; self.summary = summary; self.rationale = rationale
        self.isCreativeAddition = isCreativeAddition; self.status = status; self.canonConflicts = canonConflicts
    }
}

public struct VirtualSet: StoredRecord {
    public static let kind = "virtualSet"
    public var id: String
    public var projectID: String
    public var name: String
    public var category: String
    public var description: String
    public var backgroundAssetIDs: [String]   // plates by time of day / season
    public var variants: [String: String]     // variant name -> asset id (e.g. "night-christmas")
    public var geographyNotes: String         // continuity: what is where
    public var lightingKey: LightingKey
    public struct LightingKey: Codable, Equatable, Sendable {
        public var directionDegrees: Double   // 0 = from frame right, 90 = from top
        public var colorTemperatureK: Double
        public var intensity: Double
        public init(directionDegrees: Double = 45, colorTemperatureK: Double = 5600, intensity: Double = 1) {
            self.directionDegrees = directionDegrees; self.colorTemperatureK = colorTemperatureK; self.intensity = intensity
        }
    }
    public init(id: String = newID("set"), projectID: String, name: String, category: String, description: String = "",
                backgroundAssetIDs: [String] = [], variants: [String: String] = [:], geographyNotes: String = "",
                lightingKey: LightingKey = LightingKey()) {
        self.id = id; self.projectID = projectID; self.name = name; self.category = category; self.description = description
        self.backgroundAssetIDs = backgroundAssetIDs; self.variants = variants; self.geographyNotes = geographyNotes
        self.lightingKey = lightingKey
    }
}

/// Free-form production document (treatment, soundtrack plan, trailer plan, report...).
public struct ProductionDocument: StoredRecord {
    public static let kind = "document"
    public var id: String
    public var projectID: String
    public var docType: String
    public var title: String
    public var body: String
    public var generatedBy: String     // "owner", "jarvis-rules", "jarvis-llm:<model>"
    public var version: Int
    public var updatedAt: Date
    public init(id: String = newID("doc"), projectID: String, docType: String, title: String, body: String,
                generatedBy: String, version: Int = 1, updatedAt: Date = Date()) {
        self.id = id; self.projectID = projectID; self.docType = docType; self.title = title; self.body = body
        self.generatedBy = generatedBy; self.version = version; self.updatedAt = updatedAt
    }
}
