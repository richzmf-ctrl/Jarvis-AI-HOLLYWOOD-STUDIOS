import Foundation
import SwiftData

// MARK: - Studio

@Model
final class Studio {
    @Attribute(.unique) var uid: UUID = UUID()
    var name: String = "ZMF Hollywood Studios"
    var founderName: String = ""
    var logoSymbol: String = "star.circle.fill"
    var logoMotto: String = "Every legend begins with a first scene."
    var preferredGenres: [String] = []
    var xp: Int = 0
    var productionHours: Double = 0
    var createdAt: Date = Date()
    var onboardingComplete: Bool = false
    var performanceProfile: String = PerformanceProfile.balanced.rawValue
    var cloudSyncEnabled: Bool = false

    init(name: String, founderName: String) {
        self.name = name
        self.founderName = founderName
    }

    var level: Int { CareerMath.level(forXP: xp) }
    var rank: StudioRank { StudioRank.rank(forLevel: level) }
}

enum PerformanceProfile: String, CaseIterable, Identifiable, Codable {
    case eco = "Eco", balanced = "Balanced", cinema = "Cinema"
    var id: String { rawValue }
    var summary: String {
        switch self {
        case .eco: return "Small models, 512px stills, 540p previews. Coolest and fastest."
        case .balanced: return "Mid-size settings, 720p previews. Default."
        case .cinema: return "Highest verified quality the installed models support. Hot and slow."
        }
    }
    var diffusionSteps: Int { switch self { case .eco: 10; case .balanced: 15; case .cinema: 25 } } // DPM-Solver++: 15 steps ≈ 25 classic steps
    var previewHeight: Int { switch self { case .eco: 540; case .balanced: 720; case .cinema: 1080 } }
    var maxResponseTokens: Int { switch self { case .eco: 600; case .balanced: 1000; case .cinema: 1500 } }
}

// MARK: - Talent

@Model
final class DigitalActor {
    @Attribute(.unique) var uid: UUID = UUID()
    var actorCode: String = ""
    var fullName: String = ""
    var stageName: String = ""
    var biography: String = ""
    var playingAgeLow: Int = 20
    var playingAgeHigh: Int = 30
    var appearance: String = ""
    var faceShape: String = ""
    var hair: String = ""
    var eyeColor: String = ""
    var skin: String = ""
    var build: String = ""
    var heightCm: Int = 180
    var facialHair: String = ""
    var wardrobeStyle: String = ""
    var personality: String = ""
    var speakingStyle: String = ""
    var actingPreferences: String = ""
    var specialtyGenres: [String] = []
    var creationMode: String = ActorCreationMode.original.rawValue
    var isRealPersonLikeness: Bool = false
    var headshotFile: String?
    var careerXP: Int = 0
    var skillXPData: Data = Data()
    var promptDNA: String = ""
    var pronunciationData: Data = Data()
    var systemVoiceIdentifier: String?
    var speechRate: Double = 0.5
    var speechPitch: Double = 1.0
    var stuntProfileNotes: String = ""
    var available: Bool = true
    var createdAt: Date = Date()
    /// Fixed seed reused for every headshot, still and cloned line so the actor stays consistent across productions.
    var visualSeed: Int = Int.random(in: 1...999_999)
    /// One of the ten built-in fictional demo actors (no real person).
    var isDemoActor: Bool = false
    /// Name of a bundled fictional reference voice (DemoVoices/<name>.wav) for demo actors.
    var demoVoiceResource: String?
    /// How the actor speaks in table reads and temp dialogue.
    var voiceMode: String = VoiceMode.system.rawValue

    @Relationship(deleteRule: .cascade, inverse: \ConsentRecord.actor) var consent: ConsentRecord?
    @Relationship(deleteRule: .cascade, inverse: \ActorReference.actor) var references: [ActorReference] = []
    @Relationship(deleteRule: .cascade, inverse: \VoiceSample.actor) var voiceSamples: [VoiceSample] = []
    @Relationship(deleteRule: .cascade, inverse: \CareerEvent.actor) var careerEvents: [CareerEvent] = []
    @Relationship(deleteRule: .nullify, inverse: \StoryCharacter.actor) var roles: [StoryCharacter] = []

    init(fullName: String, stageName: String = "", mode: ActorCreationMode = .original) {
        self.fullName = fullName
        self.stageName = stageName.isEmpty ? fullName : stageName
        self.creationMode = mode.rawValue
        self.actorCode = "ZMF-A-" + String(UUID().uuidString.prefix(6))
    }

    var skillXP: [String: Int] {
        get { JSONBlob.decode([String: Int].self, from: skillXPData) ?? [:] }
        set { skillXPData = JSONBlob.encode(newValue) }
    }
    var pronunciationDictionary: [String: String] {
        get { JSONBlob.decode([String: String].self, from: pronunciationData) ?? [:] }
        set { pronunciationData = JSONBlob.encode(newValue) }
    }

    var displayName: String { stageName.isEmpty ? fullName : stageName }
    var careerLevel: Int { CareerMath.level(forXP: careerXP) }
    var careerRank: ActorRank { ActorRank.rank(forLevel: careerLevel) }
    var mode: ActorCreationMode { ActorCreationMode(rawValue: creationMode) ?? .original }
    func skillLevel(_ id: String) -> Int { CareerMath.skillLevel(forXP: skillXP[id] ?? 0) }
    var playingAgeText: String { "\(playingAgeLow)–\(playingAgeHigh)" }
    var voice: VoiceMode { VoiceMode(rawValue: voiceMode) ?? .system }
}

enum VoiceMode: String, CaseIterable, Identifiable, Codable {
    case system = "System voice"
    case cloned = "Cloned voice (on-device)"
    case personal = "Apple Personal Voice"
    var id: String { rawValue }
}

enum ActorCreationMode: String, CaseIterable, Identifiable, Codable {
    case original = "Original Actor"
    case photo = "Photo-to-Actor"
    case drawing = "Draw Your Actor"
    var id: String { rawValue }
    var symbol: String {
        switch self { case .original: "sparkles"; case .photo: "person.crop.square.badge.camera"; case .drawing: "pencil.and.scribble" }
    }
}

@Model
final class ConsentRecord {
    var subjectName: String = ""
    var grantedBy: String = ""
    var isFictional: Bool = true
    var likenessAllowed: Bool = true
    var voiceSynthesisAllowed: Bool = true
    var exportAllowed: Bool = true
    var trainingReferenceAllowed: Bool = true
    var grantedAt: Date = Date()
    var revokedAt: Date?
    var notes: String = ""
    var actor: DigitalActor?

    init(subjectName: String, grantedBy: String, isFictional: Bool) {
        self.subjectName = subjectName
        self.grantedBy = grantedBy
        self.isFictional = isFictional
    }
    var isRevoked: Bool { revokedAt != nil }
}

@Model
final class ActorReference {
    var kind: String = ReferenceKind.front.rawValue
    var fileName: String = ""
    var approved: Bool = false
    var note: String = ""
    var measuredSharpness: Double = 0
    var faceDetected: Bool = false
    var createdAt: Date = Date()
    var actor: DigitalActor?

    init(kind: ReferenceKind, fileName: String) {
        self.kind = kind.rawValue
        self.fileName = fileName
    }
    var referenceKind: ReferenceKind { ReferenceKind(rawValue: kind) ?? .front }
}

enum ReferenceKind: String, CaseIterable, Identifiable, Codable {
    case front = "Front", leftProfile = "Left Profile", rightProfile = "Right Profile", threeQuarter = "Three-Quarter"
    case fullBody = "Full Body", expression = "Expression", lighting = "Lighting", video = "Reference Video"
    case drawing = "Drawing", candidate = "Generated Candidate", approvedFrame = "Approved Frame", motion = "Motion Reference"
    var id: String { rawValue }
}

@Model
final class VoiceSample {
    var category: String = VoiceCategory.neutral.rawValue
    var fileName: String = ""
    var duration: Double = 0
    var transcript: String = ""
    var rmsDB: Double = -60
    var peakDB: Double = -60
    var noiseFloorDB: Double = -60
    var clippingRatio: Double = 0
    var qualityScore: Double = 0
    /// Synthetic speech is never stored as if it were a human recording.
    var isSynthetic: Bool = false
    var approved: Bool = true
    var createdAt: Date = Date()
    var actor: DigitalActor?

    init(category: VoiceCategory, fileName: String) {
        self.category = category.rawValue
        self.fileName = fileName
    }
}

enum VoiceCategory: String, CaseIterable, Identifiable, Codable {
    case neutral = "Neutral", happy = "Happy", sad = "Sad", angry = "Angry", whispering = "Whispering"
    case excited = "Excited", emotional = "Emotional", conversational = "Conversational", dramatic = "Dramatic", narration = "Narration"
    var id: String { rawValue }
    var exercise: String {
        switch self {
        case .neutral: "Read: \"The pool opens at six. I'll be there before anyone else.\""
        case .happy: "Read with a smile: \"We actually did it — personal best!\""
        case .sad: "Read softly: \"I kept thinking you'd call. You never did.\""
        case .angry: "Read firmly: \"Don't tell me what I can handle.\""
        case .whispering: "Whisper: \"Not here. Coach is watching.\""
        case .excited: "Read with energy: \"Lane four! He's going to win it!\""
        case .emotional: "Read slowly: \"You were the only one who believed I could.\""
        case .conversational: "Chat naturally for 20 seconds about your day."
        case .dramatic: "Read: \"Everything I've trained for comes down to this one race.\""
        case .narration: "Narrate: \"Some people swim to win. He swam to forget.\""
        }
    }
}

@Model
final class CareerEvent {
    var date: Date = Date()
    var title: String = ""
    var detail: String = ""
    var activity: String = ""
    var xp: Int = 0
    var skillDeltaData: Data = Data()
    var productionTitle: String = ""
    var mediaFile: String?
    /// Measured quality (0–1) of the take behind this event, or -1 if none. Separate from XP.
    var measuredQuality: Double = -1
    var actor: DigitalActor?

    var skillDeltas: [String: Int] {
        get { JSONBlob.decode([String: Int].self, from: skillDeltaData) ?? [:] }
        set { skillDeltaData = JSONBlob.encode(newValue) }
    }

    init(title: String, activity: String, xp: Int, skillDeltas: [String: Int], productionTitle: String, detail: String = "") {
        self.title = title
        self.activity = activity
        self.xp = xp
        self.skillDeltaData = JSONBlob.encode(skillDeltas)
        self.productionTitle = productionTitle
        self.detail = detail
    }
}

@Model
final class Award {
    var title: String = ""
    var festival: String = ""
    var recipient: String = ""
    var productionTitle: String = ""
    var date: Date = Date()
    /// Always true: awards are fictional studio-simulation honours, never real recognition.
    var simulated: Bool = true

    init(title: String, festival: String, recipient: String, productionTitle: String) {
        self.title = title
        self.festival = festival
        self.recipient = recipient
        self.productionTitle = productionTitle
    }
}

enum JSONBlob {
    static func encode<T: Encodable>(_ value: T) -> Data {
        (try? JSONEncoder().encode(value)) ?? Data()
    }
    static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        guard !data.isEmpty else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
