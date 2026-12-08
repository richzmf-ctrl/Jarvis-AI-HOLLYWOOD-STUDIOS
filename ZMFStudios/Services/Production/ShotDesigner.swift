import Foundation
import SwiftData

/// J.A.R.V.I.S.'s design for one shot, stored as JSON on `Shot.aiDesign`. Every field is optional: anything missing
/// falls back to the rule-based suggestion, and the director can still change every option before filming.
struct ShotDesign: Codable, Hashable {
    var vfx: [String] = []
    var sfx: [Cue] = []
    var customSFX: [CustomCue] = []
    var customVFX: [CustomVFX] = []
    var set: String?
    var camera: String?
    var ambience: String?
    var grade: String?
    var backdrop: String?          // "storyboard" (image → video) | "generated" (text → video) | "cgi"
    var designer: String = ""

    struct Cue: Codable, Hashable { var name: String; var at: Double? }
    struct CustomCue: Codable, Hashable { var sound: CustomSFX; var at: Double? }

    static func decode(_ s: String) -> ShotDesign? {
        guard !s.isEmpty, let d = s.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(ShotDesign.self, from: d)
    }
    var json: String { (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "" }

    var summary: String {
        var parts: [String] = []
        let v = vfx + customVFX.map { "\($0.name)*" }
        if !v.isEmpty { parts.append("VFX " + v.joined(separator: ", ")) }
        let a = sfx.map(\.name) + customSFX.map { "\($0.sound.name)*" }
        if !a.isEmpty { parts.append("SFX " + a.joined(separator: ", ")) }
        if let set { parts.append("set \(set)") }
        if let camera { parts.append(camera.lowercased()) }
        if let grade { parts.append("grade \(grade)") }
        return parts.joined(separator: " · ")
    }
}

/// Case-insensitive lookup of an enum case from the words a model wrote.
func fuzzyCase<T: RawRepresentable & CaseIterable>(_ text: String?, _ type: T.Type) -> T? where T.RawValue == String {
    guard let t = text?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
    if let exact = T.allCases.first(where: { $0.rawValue.lowercased() == t }) { return exact }
    if let c = T.allCases.first(where: { $0.rawValue.lowercased().contains(t) || t.contains($0.rawValue.lowercased()) }) { return c }
    let words = Set(t.split(whereSeparator: { !$0.isLetter }).map(String.init).filter { $0.count > 3 })
    return T.allCases.first { c in !words.isDisjoint(with: c.rawValue.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)) }
}

extension FilmingOptions {
    /// Image → video is used for storyboard frames without cast (establishing shots, inserts). Shots with characters
    /// are filmed text → video: the cast's approved performers on a clean location plate, so every actor keeps their
    /// face and lip movement instead of the storyboard's drawn stand-ins.
    static func storyboardIsPlate(_ shot: Shot) -> Bool { shot.storyboardFile != nil && shot.actorNames.isEmpty }

    /// The rule-based suggestion, overridden by J.A.R.V.I.S.'s stored design for the shot.
    static func designed(for shot: Shot) -> FilmingOptions {
        var o = suggested(for: shot)
        if storyboardIsPlate(shot) { o.backdrop = .storyboard }
        guard let d = ShotDesign.decode(shot.aiDesign) else { return o }
        apply(d, to: &o, hasStoryboard: storyboardIsPlate(shot))
        return o
    }

    /// Applies a design (from the model or the rules) on top of existing options.
    static func apply(_ d: ShotDesign, to o: inout FilmingOptions, hasStoryboard: Bool) {
        var fx: [VFXEffect] = []
        for name in d.vfx { if let e = fuzzyCase(name, VFXEffect.self), !fx.contains(e) { fx.append(e) } }
        if !fx.isEmpty || !d.customVFX.isEmpty { o.effects = fx }
        o.customVFX = d.customVFX.map { $0.clamped() }
        var cues: [SFXCue] = []
        for (i, c) in d.sfx.enumerated() {
            if let e = fuzzyCase(c.name, SoundEffects.Effect.self) { cues.append(SFXCue(effect: e, at: max(0, c.at ?? 0.4 + Double(i) * 1.1))) }
        }
        for (i, c) in d.customSFX.enumerated() {
            cues.append(SFXCue(effect: .whoosh, at: max(0, c.at ?? 0.8 + Double(i) * 1.3), custom: c.sound.clamped()))
        }
        if !cues.isEmpty { o.sfx = cues }
        if let s = fuzzyCase(d.set, CGISet.self) { o.cgiSet = s }
        if let m = fuzzyCase(d.camera, CameraMove.self) { o.move = m }
        if let a = fuzzyCase(d.ambience, ProceduralAudio.Preset.self) { o.ambience = a }
        if let g = d.grade?.lowercased(), let preset = ColorGrade.presets.first(where: { $0.name.lowercased() == g || g.contains($0.name.lowercased()) }) { o.grade = preset }
        switch d.backdrop?.lowercased() {
        case "cgi": o.backdrop = .cgi
        case "generated": o.backdrop = .generatedPlate
        case "storyboard": if hasStoryboard { o.backdrop = .storyboard }
        default: break
        }
    }
}

/// Designs VFX, SFX (including brand-new synthesised sounds and particle effects), set, camera, ambience and grade for
/// every shot of a scene, with the local language model; falls back to keyword rules — and says which was used.
@MainActor
enum ShotDesigner {
    static let system = "You are the visual-effects supervisor, sound designer and cinematographer of a film studio. You answer with JSON only."

    static func ruleDesign(for shot: Shot) -> ShotDesign {
        let text = VirtualProductionStudio.sceneText(shot)
        let o = FilmingOptions.suggested(for: shot)
        var d = ShotDesign()
        d.vfx = o.effects.map(\.rawValue)
        d.sfx = o.sfx.map { .init(name: $0.effect.rawValue, at: $0.at) }
        d.customSFX = SoundEffects.designCustom(for: text).enumerated().map { .init(sound: $0.element, at: 0.8 + Double($0.offset) * 1.3) }
        d.customVFX = CustomVFX.design(for: text)
        d.set = o.cgiSet?.rawValue
        d.camera = o.move?.rawValue
        d.grade = o.grade.name
        d.backdrop = FilmingOptions.storyboardIsPlate(shot) ? "storyboard" : nil
        d.designer = "Rule-based designer"
        return d
    }

    static func prompt(scene: SceneItem, shots: [Shot], production: Production) -> String {
        let list = shots.map { s in
            "\(s.code) | \(s.type.rawValue) | \(s.intendedSeconds.rounded())s | \(s.actorNames.joined(separator: ", ")) | \(String(s.action.prefix(140)))\(s.dialogue.isEmpty ? "" : " | says: \(s.dialogue.prefix(80))")"
        }.joined(separator: "\n")
        return """
        Production: \(production.title) (\(production.genres.joined(separator: ", "))). Visual style: \(production.visualStyle.isEmpty ? "cinematic live action" : production.visualStyle)
        Scene \(scene.number): \(scene.heading)
        What happens: \(scene.summary)
        Screenplay excerpt:
        \(String(scene.screenplayText.prefix(1600)))

        Shots (code | type | length | characters | action):
        \(list)

        Design every shot. Use these names exactly where possible.
        VFX: \(VFXEffect.allCases.map(\.rawValue).joined(separator: ", "))
        SFX: \(SoundEffects.Effect.allCases.map(\.rawValue).joined(separator: ", "))
        CGI sets: \(CGISet.allCases.map(\.rawValue).joined(separator: ", "))
        Camera: \(CameraMove.allCases.map(\.rawValue).joined(separator: ", "))
        Ambience: \(ProceduralAudio.Preset.allCases.map(\.rawValue).joined(separator: ", "))
        Grade: \(ColorGrade.presets.map(\.name).joined(separator: ", "))
        You may also INVENT new sounds ("customSFX") and new particle effects ("customVFX") when the library lacks what the shot needs.
        customSFX fields: name, source (noise|tone|both|pulse), startHz, endHz, seconds, attack, decay (0-1), tremoloHz, grit (0-1), echo (0-1), at (seconds into the shot).
        customVFX fields: name, shape (dot|streak|ring|spark|glow), count, r, g, b (0-1), size, speed, direction (up|down|left|right|swirl|drift|burst), glow, twinkle, opacity.
        Only add effects the story justifies; quiet dialogue scenes need few or none.
        Answer with one JSON object: {"shots":[{"code":"…","vfx":[],"sfx":[{"name":"…","at":1.0}],"customSFX":[],"customVFX":[],"set":"…","camera":"…","ambience":"…","grade":"…","backdrop":"storyboard|generated|cgi"}]}
        """
    }

    /// Parses the model's JSON leniently (numbers as strings, missing fields, extra prose around the object).
    static func parse(_ text: String) -> [String: ShotDesign] {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let data = String(text[start...end]).data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        let items = (root["shots"] as? [[String: Any]]) ?? (root["code"] != nil ? [root] : [])
        func num(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue ?? (v as? String).flatMap { Double($0.filter { "0123456789.-".contains($0) }) } }
        func str(_ v: Any?) -> String? { (v as? String).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 } }
        var out: [String: ShotDesign] = [:]
        for it in items {
            guard let code = str(it["code"])?.uppercased() else { continue }
            var d = ShotDesign()
            d.vfx = (it["vfx"] as? [Any])?.compactMap { str($0) ?? str(($0 as? [String: Any])?["name"]) } ?? []
            d.sfx = (it["sfx"] as? [Any])?.compactMap { e -> ShotDesign.Cue? in
                if let n = str(e) { return .init(name: n, at: nil) }
                guard let m = e as? [String: Any], let n = str(m["name"]) else { return nil }
                return .init(name: n, at: num(m["at"]))
            } ?? []
            d.customSFX = (it["customSFX"] as? [[String: Any]])?.prefix(3).map { m in
                var c = CustomSFX()
                c.name = str(m["name"]) ?? "Designed sound"
                c.source = str(m["source"]) ?? "noise"
                c.startHz = num(m["startHz"]) ?? 900; c.endHz = num(m["endHz"]) ?? 200
                c.seconds = num(m["seconds"]) ?? 1.2; c.attack = num(m["attack"]) ?? 0.02; c.decay = num(m["decay"]) ?? 0.6
                c.tremoloHz = num(m["tremoloHz"]) ?? 0; c.grit = num(m["grit"]) ?? 0; c.echo = num(m["echo"]) ?? 0
                return ShotDesign.CustomCue(sound: c.clamped(), at: num(m["at"]))
            } ?? []
            d.customVFX = (it["customVFX"] as? [[String: Any]])?.prefix(2).map { m in
                var v = CustomVFX()
                v.name = str(m["name"]) ?? "Designed particles"
                v.shape = str(m["shape"]) ?? "dot"; v.direction = str(m["direction"]) ?? "drift"
                v.count = Int(num(m["count"]) ?? 120)
                v.r = num(m["r"]) ?? 1; v.g = num(m["g"]) ?? 1; v.b = num(m["b"]) ?? 1
                v.size = num(m["size"]) ?? 3; v.speed = num(m["speed"]) ?? 0.15
                v.glow = num(m["glow"]) ?? 0.4; v.twinkle = num(m["twinkle"]) ?? 0.3; v.opacity = num(m["opacity"]) ?? 0.8
                return v.clamped()
            } ?? []
            d.set = str(it["set"]); d.camera = str(it["camera"]); d.ambience = str(it["ambience"])
            d.grade = str(it["grade"]); d.backdrop = str(it["backdrop"])
            out[code] = d
        }
        return out
    }

    /// Designs all shots of the production that have no design yet. Returns (AI-designed, rule-designed).
    static func designAll(_ p: Production, engine: any LanguageEngine, context: ModelContext,
                          progress: (Double, String) -> Void) async throws -> (ai: Int, rules: Int) {
        let scenes = p.sortedEpisodes.flatMap(\.sortedScenes)
        var ai = 0, rules = 0
        for (i, scene) in scenes.enumerated() {
            try Task.checkCancellation()
            let shots = scene.sortedShots.filter { $0.aiDesign.isEmpty }
            guard !shots.isEmpty else { continue }
            progress(Double(i) / Double(max(1, scenes.count)), "Designing VFX & SFX · scene \(scene.number)")
            var designs: [String: ShotDesign] = [:]
            if engine.isGenerative {
                for chunk in stride(from: 0, to: shots.count, by: 8).map({ Array(shots[$0..<min($0 + 8, shots.count)]) }) {
                    if let text = try? await engine.generate(system: system, prompt: prompt(scene: scene, shots: chunk, production: p),
                                                            maxTokens: 1400, temperature: 0.5) {
                        designs.merge(parse(text)) { a, _ in a }
                    }
                }
            }
            for s in shots {
                if var d = designs[s.code.uppercased()] {
                    d.designer = engine.name
                    s.aiDesign = d.json
                    ai += 1
                } else {
                    s.aiDesign = ruleDesign(for: s).json
                    rules += 1
                }
            }
            try? context.save()
        }
        return (ai, rules)
    }
}

// MARK: - Automated Text → Video / Image → Video

extension ShotDesigner {
    struct DirectedClip { var prompt: String; var design: ShotDesign; var wroteDialogue: Bool }

    /// J.A.R.V.I.S. directs a quick clip: keeps the director's @mentions, writes dialogue lines ("@Name: line") when the
    /// prompt has none, and designs VFX/SFX (including new synthesised ones), set, camera, ambience and grade.
    static func directClip(prompt: String, castTokens: [String], production: Production?, imageToVideo: Bool,
                           engine: any LanguageEngine) async -> DirectedClip {
        let hasDialogue = !MentionParser.dialogue(in: prompt).isEmpty
        var fallback = ShotDesign()
        fallback.vfx = VFXEffect.suggested(for: prompt).map(\.rawValue)
        fallback.sfx = SoundEffects.suggested(for: prompt).map { .init(name: $0.rawValue, at: nil) }
        fallback.customSFX = SoundEffects.designCustom(for: prompt).map { .init(sound: $0, at: nil) }
        fallback.customVFX = CustomVFX.design(for: prompt)
        fallback.designer = "Rule-based designer"
        guard engine.isGenerative else { return DirectedClip(prompt: prompt, design: fallback, wroteDialogue: false) }
        let ask = """
        \(production.map { "Production: \($0.title) (\($0.genres.joined(separator: ", "))). \($0.logline)" } ?? "")
        Clip request\(imageToVideo ? " (the director supplied a photo as the set)" : ""): \(prompt)
        Characters in the clip (keep these @tokens exactly): \(castTokens.isEmpty ? "none" : castTokens.map { "@" + $0 }.joined(separator: ", "))

        \(hasDialogue || castTokens.isEmpty ? "Do not write dialogue." : "Write 1 to 3 short spoken lines that fit the request, each as \"@Token: line\".")
        Then design the shot. VFX: \(VFXEffect.allCases.map(\.rawValue).joined(separator: ", ")).
        SFX: \(SoundEffects.Effect.allCases.map(\.rawValue).joined(separator: ", ")).
        CGI sets: \(CGISet.allCases.map(\.rawValue).joined(separator: ", ")). Camera: \(CameraMove.allCases.map(\.rawValue).joined(separator: ", ")).
        Ambience: \(ProceduralAudio.Preset.allCases.map(\.rawValue).joined(separator: ", ")). Grade: \(ColorGrade.presets.map(\.name).joined(separator: ", ")).
        You may invent "customSFX" (name, source noise|tone|both|pulse, startHz, endHz, seconds, attack, decay, tremoloHz, grit, echo, at) and "customVFX" (name, shape dot|streak|ring|spark|glow, count, r, g, b, size, speed, direction up|down|left|right|swirl|drift|burst, glow, twinkle, opacity).
        Reply with ONE JSON object: {"lines":["@Token: …"],"code":"CLIP","vfx":[],"sfx":[{"name":"…","at":1.0}],"customSFX":[],"customVFX":[],"set":"…","camera":"…","ambience":"…","grade":"…"}
        """
        guard let answer = try? await engine.generate(system: system, prompt: ask, maxTokens: 900, temperature: 0.6) else {
            return DirectedClip(prompt: prompt, design: fallback, wroteDialogue: false)
        }
        var design = parse(answer)["CLIP"] ?? fallback
        if design.designer.isEmpty { design.designer = engine.name }
        var out = prompt
        var wrote = false
        if !hasDialogue, !castTokens.isEmpty, let s = answer.firstIndex(of: "{"), let e = answer.lastIndex(of: "}"), s < e,
           let data = String(answer[s...e]).data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let lines = obj["lines"] as? [String] {
            let valid = lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { l in castTokens.contains { l.lowercased().hasPrefix("@" + $0.lowercased() + ":") } }
            if !valid.isEmpty { out += "\n" + valid.prefix(3).joined(separator: "\n"); wrote = true }
        }
        return DirectedClip(prompt: out, design: design, wroteDialogue: wrote)
    }
}
