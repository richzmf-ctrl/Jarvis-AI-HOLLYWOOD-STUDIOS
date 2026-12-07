import Foundation

/// Clone Cinema: photoreal scenes performed by consented digital clones from their own photos — no recording.
/// The planner turns a screenplay scene into drama coverage (establishing → two-shot → singles with reactions),
/// timed to the dialogue audio, with J-cuts and consistent screen direction. Rendering happens in JarvisApple.
public struct SceneLine: Codable, Equatable, Sendable {
    public var speaker: String
    public var text: String
    public var emotion: Emotion
    public init(speaker: String, text: String, emotion: Emotion = .neutral) { self.speaker = speaker; self.text = text; self.emotion = emotion }
}

public struct CloneScene: Codable, Equatable, Sendable {
    public var heading: String
    public var action: [String]
    public var lines: [SceneLine]
    public var characters: [String] { var seen: [String] = []; for l in lines where !seen.contains(l.speaker) { seen.append(l.speaker) }; return seen }
}

public struct CloneShot: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case establishing, twoShot, single, reaction }
    public var kind: Kind
    /// Characters in frame, left to right.
    public var subjects: [String]
    /// The speaking character whose mouth moves in this shot (nil for silent shots).
    public var speaker: String?
    public var lineIndex: Int?
    public var start: Double
    public var duration: Double
    /// Horizontal placement (0…1) of each subject's centre.
    public var positions: [Double]
    /// Subject height as a fraction of frame height (full body ≈ 0.75, medium ≈ 1.4, close-up ≈ 2.4 of the head-to-waist crop).
    public var framing: Double
    /// Camera push: scale at the start and end of the shot (1 = framed as planned).
    public var pushFrom: Double, pushTo: Double
    public var end: Double { start + duration }
}

public struct DialogueCue: Codable, Equatable, Sendable {
    public var lineIndex: Int, speaker: String, text: String, emotion: Emotion
    public var start: Double, duration: Double
}

public struct ClonePlan: Codable, Equatable, Sendable {
    public var shots: [CloneShot]
    public var dialogue: [DialogueCue]
    public var duration: Double
}

public enum CloneCinema {
    /// Scenes from a Fountain screenplay, with emotions guessed from parentheticals.
    public static func scenes(fountain: String) -> [CloneScene] {
        var out: [CloneScene] = [], cur: CloneScene? = nil, speaker = "", paren = ""
        for el in FountainParser.parse(fountain).elements {
            switch el {
            case .sceneHeading(let h, _):
                if let c = cur { out.append(c) }
                cur = CloneScene(heading: h, action: [], lines: [])
            case .action(let a): cur?.action.append(a)
            case .character(let n, _, _): speaker = n; paren = ""
            case .parenthetical(let p): paren = p.lowercased()
            case .dialogue(let d):
                if cur == nil { cur = CloneScene(heading: "", action: [], lines: []) }
                cur?.lines.append(SceneLine(speaker: speaker, text: d, emotion: emotion(paren + " " + d)))
            default: break
            }
        }
        if let c = cur { out.append(c) }
        return out
    }

    static func emotion(_ s: String) -> Emotion {
        let t = s.lowercased()
        if t.contains("angr") || t.contains("furious") || t.contains("shout") { return .angry }
        if t.contains("tear") || t.contains("sad") || t.contains("cry") || t.contains("sorry") { return .sad }
        if t.contains("smil") || t.contains("laugh") || t.contains("happy") { return .happy }
        if t.contains("whisper") || t.contains("soft") || t.contains("love") { return .tender }
        if t.contains("nervous") || t.contains("hesitat") { return .nervous }
        if t.contains("?") && t.contains("what") { return .surprised }
        return .neutral
    }

    /// Plans coverage. `speech` gives each line's audio duration in seconds (from the synthesised voice).
    public static func plan(_ scene: CloneScene, speech: [Double], establishing: Double = 3.0, pause: Double = 0.35,
                            jCut: Double = 0.25, tail: Double = 1.0) -> ClonePlan {
        let cast = scene.characters
        let side: [String: Double] = Dictionary(uniqueKeysWithValues: cast.enumerated().map { ($1, cast.count == 1 ? 0.5 : ($0 % 2 == 0 ? 0.36 : 0.64)) })
        var cues: [DialogueCue] = [], t = cast.isEmpty ? 0 : establishing
        for (i, l) in scene.lines.enumerated() {
            let d = i < speech.count ? max(0.4, speech[i]) : Double(l.text.split(separator: " ").count) / 2.6 + 0.3
            cues.append(DialogueCue(lineIndex: i, speaker: l.speaker, text: l.text, emotion: l.emotion, start: t, duration: d))
            t += d + pause
        }
        let total = (cues.last.map { $0.start + $0.duration } ?? t) + tail
        var shots: [CloneShot] = []
        func add(_ s: CloneShot) { if s.duration > 0.05 { shots.append(s) } }
        // Establishing: everyone full body in the location, slow push.
        let firstCut = cues.first.map { $0.start + jCut } ?? total
        add(CloneShot(kind: .establishing, subjects: cast, speaker: nil, lineIndex: nil, start: 0, duration: firstCut,
                      positions: cast.map { side[$0]! }, framing: 0.62, pushFrom: 1.0, pushTo: 1.06))
        for (k, c) in cues.enumerated() {
            let shotStart = c.start + jCut
            let shotEnd = k + 1 < cues.count ? cues[k + 1].start + jCut : total
            let listeners = cast.filter { $0 != c.speaker }
            if k == 0 && cast.count >= 2 {
                // Two-shot establishes geography on the first line.
                add(CloneShot(kind: .twoShot, subjects: cast.sorted { side[$0]! < side[$1]! }, speaker: c.speaker, lineIndex: c.lineIndex,
                              start: shotStart, duration: shotEnd - shotStart, positions: cast.sorted { side[$0]! < side[$1]! }.map { side[$0]! },
                              framing: 1.15, pushFrom: 1.0, pushTo: 1.03))
                continue
            }
            // Speaker single on the opposite third, looking across frame (screen direction kept).
            let x = side[c.speaker].map { $0 == 0.5 ? 0.5 : ($0 < 0.5 ? 0.4 : 0.6) } ?? 0.5
            let single = CloneShot(kind: .single, subjects: [c.speaker], speaker: c.speaker, lineIndex: c.lineIndex, start: shotStart,
                                   duration: shotEnd - shotStart, positions: [x], framing: 1.9, pushFrom: 1.0, pushTo: 1.04)
            // Long lines get a reaction cut-away of the listener (L-cut: we keep hearing the speaker).
            if let listener = listeners.first, c.duration > 4.5 {
                let r0 = c.start + c.duration * 0.55, r1 = c.start + c.duration * 0.85
                var a = single; a.duration = r0 - shotStart
                let lx = side[listener].map { $0 < 0.5 ? 0.4 : 0.6 } ?? 0.5
                let react = CloneShot(kind: .reaction, subjects: [listener], speaker: nil, lineIndex: c.lineIndex, start: r0, duration: r1 - r0,
                                      positions: [lx], framing: 1.9, pushFrom: 1.02, pushTo: 1.04)
                var b = single; b.start = r1; b.duration = shotEnd - r1; b.pushFrom = 1.03; b.pushTo = 1.05
                add(a); add(react); add(b)
            } else { add(single) }
        }
        return ClonePlan(shots: shots, dialogue: cues, duration: total)
    }

    /// Performer state for a character at time t of the plan: speaking (lip-sync from its cue) or listening.
    public static func cue(for character: String, at t: Double, in plan: ClonePlan) -> DialogueCue? {
        plan.dialogue.first { $0.speaker == character && t >= $0.start && t < $0.start + $0.duration }
    }

    /// Smooth handheld-style drift (normalised units) — a few pixels of organic camera life.
    public static func drift(_ t: Double, seed: Double) -> (Double, Double) {
        (0.0025 * sin(t * 0.7 + seed) + 0.0012 * sin(t * 1.9 + seed * 2.1), 0.0018 * sin(t * 0.9 + seed * 1.3) + 0.0008 * sin(t * 2.3 + seed))
    }
}
