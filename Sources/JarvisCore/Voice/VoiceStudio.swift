import Foundation

/// Voice Studio. Labels are exact: a system voice is text-to-speech; only Apple Personal Voice (created by the owner on
/// device in Settings) or a locally installed cloning model given the owner's consented recordings is a "voice clone".
public enum VoiceEngineKind: String, Codable, Sendable {
    case systemTTS = "System text-to-speech (not a clone)"
    case personalVoice = "Apple Personal Voice (owner's own voice, made on device)"
    case companionClone = "Local cloning model on the Windows companion (consented recordings)"
    case recorded = "Recorded performance"
}

public struct VoiceProfile: StoredRecord {
    public static let kind = "voice"
    public var id: String
    public var projectID: String
    public var characterName: String
    public var engine: VoiceEngineKind
    public var systemVoiceIdentifier: String?
    public var pitch: Double          // 0.5…2.0
    public var rate: Double           // 0.5…2.0 relative
    public var pronunciations: [String: String]   // word → phonetic respelling
    public var consentRecordID: String?
    public var createdAt: Date
    public init(projectID: String, characterName: String, engine: VoiceEngineKind, systemVoiceIdentifier: String? = nil, pitch: Double = 1, rate: Double = 1,
                pronunciations: [String: String] = [:], consentRecordID: String? = nil) {
        id = newID("voi"); self.projectID = projectID; self.characterName = characterName; self.engine = engine; self.systemVoiceIdentifier = systemVoiceIdentifier
        self.pitch = pitch; self.rate = rate; self.pronunciations = pronunciations; self.consentRecordID = consentRecordID; createdAt = Date()
    }
    /// Honest label shown wherever the voice is used.
    public var label: String {
        switch engine {
        case .systemTTS: return "\(characterName): synthetic TTS voice — not a clone of any person"
        case .personalVoice: return "\(characterName): owner's Personal Voice"
        case .companionClone: return consentRecordID == nil ? "\(characterName): BLOCKED — clone requires recorded consent" : "\(characterName): cloned voice (consented)"
        case .recorded: return "\(characterName): recorded performance"
        }
    }
    public var usable: Bool { engine != .companionClone || consentRecordID != nil }
}

public enum VoiceDelivery: String, Codable, CaseIterable, Sendable { case normal, whisper, shout, sing, cry, laugh }

public enum VoiceDirection {
    /// Prosody parameters for AVSpeechSynthesizer / SSML from emotion + delivery.
    public static func prosody(emotion: Emotion, delivery: VoiceDelivery) -> (rate: Double, pitch: Double, volume: Double) {
        var r = 1.0, p = 1.0, v = 1.0
        switch emotion {
        case .happy: p = 1.12; r = 1.06
        case .sad: p = 0.9; r = 0.86; v = 0.8
        case .angry: p = 1.05; r = 1.1; v = 1.0
        case .surprised: p = 1.2; r = 1.08
        case .tender: p = 0.96; r = 0.88; v = 0.75
        case .nervous: p = 1.08; r = 1.15; v = 0.85
        case .determined: p = 0.97; r = 0.96
        case .neutral: break
        }
        switch delivery {
        case .whisper: v *= 0.35; r *= 0.9; p *= 0.95
        case .shout: v = 1; p *= 1.12; r *= 1.05
        case .cry: p *= 0.95; r *= 0.8; v *= 0.75
        case .laugh: p *= 1.1
        case .sing: r *= 0.8; p *= 1.05
        case .normal: break
        }
        return (min(2, max(0.5, r)), min(2, max(0.5, p)), min(1, max(0.1, v)))
    }

    /// Applies the profile's pronunciation dictionary (whole words, case-insensitive).
    public static func applyPronunciations(_ text: String, _ dict: [String: String]) -> String {
        var out = text
        for (w, sayAs) in dict {
            out = out.replacingOccurrences(of: "\\b\(NSRegularExpression.escapedPattern(for: w))\\b", with: sayAs, options: [.regularExpression, .caseInsensitive])
        }
        return out
    }

    public static func ssml(_ text: String, profile: VoiceProfile, emotion: Emotion, delivery: VoiceDelivery) -> String {
        let pr = prosody(emotion: emotion, delivery: delivery)
        let body = applyPronunciations(text, profile.pronunciations).replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        let rate = Int((pr.rate * profile.rate * 100).rounded()), pitch = Int(((pr.pitch * profile.pitch) - 1) * 100)
        let vol = delivery == .whisper ? "x-soft" : (delivery == .shout ? "x-loud" : "medium")
        return "<speak><prosody rate=\"\(rate)%\" pitch=\"\(pitch >= 0 ? "+" : "")\(pitch)%\" volume=\"\(vol)\">\(body)</prosody></speak>"
    }
}
