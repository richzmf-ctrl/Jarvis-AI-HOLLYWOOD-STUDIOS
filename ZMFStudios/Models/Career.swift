import Foundation

/// Extensible skill catalogue. New skills can be appended in future versions; existing XP is keyed by stable id and never reset.
struct SkillDefinition: Identifiable, Hashable, Codable {
    let id: String
    let name: String
    let symbol: String
    let summary: String
    let trainingExercises: [String]
    let introducedIn: String

    static let catalogue: [SkillDefinition] = [
        .init(id: "emotional", name: "Emotional Performance", symbol: "theatermasks", summary: "Range and truth of emotion on camera.", trainingExercises: ["Crying performance", "Joy to grief transition"], introducedIn: "0.1.0"),
        .init(id: "dialogue", name: "Dialogue Delivery", symbol: "text.bubble", summary: "Timing, clarity and intention of lines.", trainingExercises: ["Dialogue exchange", "Monologue"], introducedIn: "0.1.0"),
        .init(id: "vocal", name: "Vocal Realism", symbol: "waveform", summary: "Natural-sounding voice performance.", trainingExercises: ["Voice pronunciation", "Whispering"], introducedIn: "0.1.0"),
        .init(id: "lipsync", name: "Lip-Sync Accuracy", symbol: "mouth", summary: "Mouth movement matching dialogue.", trainingExercises: ["Close-up dialogue"], introducedIn: "0.1.0"),
        .init(id: "facial", name: "Facial Expressions", symbol: "face.smiling", summary: "Readable, specific expressions.", trainingExercises: ["Facial expression drill", "Camera audition"], introducedIn: "0.1.0"),
        .init(id: "body", name: "Body Language", symbol: "figure.stand", summary: "Posture and gesture that tell the story.", trainingExercises: ["Natural walking", "Confrontation staging"], introducedIn: "0.1.0"),
        .init(id: "movement", name: "Physical Movement", symbol: "figure.run", summary: "Running, sport and athletic motion.", trainingExercises: ["Running", "Swimming reference"], introducedIn: "0.1.0"),
        .init(id: "consistency", name: "Character Consistency", symbol: "person.crop.rectangle.stack", summary: "Holding identity and choices across shots.", trainingExercises: ["Multi-angle audition"], introducedIn: "0.1.0"),
        .init(id: "chemistry", name: "Scene Chemistry", symbol: "person.2.wave.2", summary: "Connection with scene partners.", trainingExercises: ["Multi-actor rehearsal"], introducedIn: "0.1.0"),
        .init(id: "romantic", name: "Romantic Performance", symbol: "heart", summary: "Intimacy, longing, tenderness.", trainingExercises: ["Romantic dialogue"], introducedIn: "0.1.0"),
        .init(id: "action", name: "Action Performance", symbol: "bolt", summary: "Stunts, sport and safe fight choreography.", trainingExercises: ["Fight choreography (safe reference)", "Sports performance"], introducedIn: "0.1.0"),
        .init(id: "comedy", name: "Comedy Performance", symbol: "face.dashed", summary: "Timing and lightness.", trainingExercises: ["Comedy timing"], introducedIn: "0.1.0"),
        .init(id: "drama", name: "Dramatic Performance", symbol: "cloud.bolt", summary: "Weight, stakes and conflict.", trainingExercises: ["Dramatic monologue", "Anger and confrontation"], introducedIn: "0.1.0"),
        .init(id: "improv", name: "Improvisation", symbol: "wand.and.stars", summary: "Reacting truthfully off-script.", trainingExercises: ["Improvised exchange"], introducedIn: "0.1.0"),
        .init(id: "presence", name: "Camera Presence", symbol: "camera.aperture", summary: "Holding the frame.", trainingExercises: ["Camera audition", "Close-up hold"], introducedIn: "0.1.0"),
    ]

    static func named(_ id: String) -> SkillDefinition? { catalogue.first { $0.id == id } }
}

enum ActorRank: String, CaseIterable {
    case newcomer = "Newcomer", background = "Background Performer", emerging = "Emerging Talent"
    case supporting = "Supporting Actor", leading = "Leading Actor", breakout = "Breakout Star"
    case established = "Established Star", aLister = "Hollywood A-Lister", icon = "Cinema Icon"
    case legend = "Hollywood Legend", hallOfFame = "Hall of Fame"

    static func rank(forLevel level: Int) -> ActorRank {
        switch level {
        case ..<10: return .newcomer
        case 10..<20: return .background
        case 20..<30: return .emerging
        case 30..<40: return .supporting
        case 40..<50: return .leading
        case 50..<60: return .breakout
        case 60..<70: return .established
        case 70..<80: return .aLister
        case 80..<90: return .icon
        case 90..<100: return .legend
        default: return .hallOfFame
        }
    }
}

enum StudioRank: String, CaseIterable {
    case creator = "Independent Creator", indie = "Independent Studio", emerging = "Emerging Production Company"
    case established = "Established Production Company", major = "Major Film Studio"
    case powerhouse = "Hollywood Powerhouse", legendary = "Legendary Cinema Empire"

    static func rank(forLevel level: Int) -> StudioRank {
        switch level {
        case ..<5: return .creator
        case 5..<15: return .indie
        case 15..<30: return .emerging
        case 30..<50: return .established
        case 50..<70: return .major
        case 70..<90: return .powerhouse
        default: return .legendary
        }
    }
}

enum CareerMath {
    /// XP needed to reach `level` (1–100). Gentle quadratic curve.
    static func xpRequired(forLevel level: Int) -> Int {
        let l = max(1, min(100, level)) - 1
        return 50 * l + 6 * l * l
    }
    static func level(forXP xp: Int) -> Int {
        var level = 1
        while level < 100 && xp >= xpRequired(forLevel: level + 1) { level += 1 }
        return level
    }
    static func progressToNext(xp: Int) -> Double {
        let lvl = level(forXP: xp)
        guard lvl < 100 else { return 1 }
        let lo = xpRequired(forLevel: lvl), hi = xpRequired(forLevel: lvl + 1)
        return Double(xp - lo) / Double(max(1, hi - lo))
    }
    static func skillLevel(forXP xp: Int) -> Int {
        var level = 1
        while level < 100 && xp >= 20 * level + level * level { level += 1 }
        return level
    }
}

/// Activities that can earn XP. Casting alone is deliberately absent: an actor must actually perform.
enum CareerActivity: String, CaseIterable, Identifiable, Codable {
    case rehearsal = "Approved Rehearsal"
    case audition = "Audition"
    case sceneCompleted = "Completed Scene"
    case episodeReleased = "Released Episode"
    case productionCompleted = "Completed Production"
    case tableRead = "Table Read"
    var id: String { rawValue }
    var baseXP: Int {
        switch self {
        case .rehearsal: 30
        case .audition: 40
        case .sceneCompleted: 80
        case .episodeReleased: 250
        case .productionCompleted: 600
        case .tableRead: 20
        }
    }
}

enum SceneCategory: String, CaseIterable, Identifiable, Codable {
    case dramaticConfrontation = "Dramatic Confrontation"
    case romanticDialogue = "Romantic Dialogue"
    case sportsCompetition = "Sports / Swimming"
    case comedy = "Comedy"
    case action = "Action"
    case emotionalMoment = "Emotional Moment"
    case conversation = "Conversation"
    case monologue = "Monologue"
    var id: String { rawValue }

    /// Which skills a category trains, with relative weight.
    var skillWeights: [String: Double] {
        switch self {
        case .dramaticConfrontation: ["drama": 1.0, "emotional": 0.8, "dialogue": 0.7, "body": 0.3]
        case .romanticDialogue: ["chemistry": 1.0, "romantic": 1.0, "vocal": 0.6, "dialogue": 0.4]
        case .sportsCompetition: ["movement": 1.0, "action": 0.8, "presence": 0.6, "body": 0.4]
        case .comedy: ["comedy": 1.0, "improv": 0.6, "dialogue": 0.5, "facial": 0.4]
        case .action: ["action": 1.0, "movement": 0.8, "body": 0.5]
        case .emotionalMoment: ["emotional": 1.0, "facial": 0.7, "presence": 0.4]
        case .conversation: ["dialogue": 0.8, "consistency": 0.5, "lipsync": 0.4, "vocal": 0.4]
        case .monologue: ["dialogue": 1.0, "drama": 0.6, "presence": 0.6, "vocal": 0.5]
        }
    }

    /// Lightweight classifier from scene text — runs offline, no model needed.
    static func classify(_ text: String) -> SceneCategory {
        let t = text.lowercased()
        func has(_ words: [String]) -> Bool { words.contains { t.contains($0) } }
        if has(["swim", "pool", "race", "lane", "dive", "starting block", "match", "game", "training"]) { return .sportsCompetition }
        if has(["kiss", "love", "date", "romantic", "hold hands", "confess"]) { return .romanticDialogue }
        if has(["fight", "punch", "chase", "explosion", "run from"]) { return .action }
        if has(["argue", "shout", "confront", "furious", "slams"]) { return .dramaticConfrontation }
        if has(["laugh", "joke", "awkward", "funny"]) { return .comedy }
        if has(["tears", "cries", "crying", "grief", "funeral"]) { return .emotionalMoment }
        return .conversation
    }
}
