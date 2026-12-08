import Foundation
import SwiftData

/// Breaks scenes into shots sized for the available engines (2–8 s each). Never assumes one long generation.
enum ShotPlanner {
    static func isSwimming(_ scene: SceneItem) -> Bool {
        let t = (scene.heading + " " + scene.summary + " " + scene.screenplayText).lowercased()
        return ["pool", "swim", "aquatic", "lane", "starting block", "underwater", "dive"].contains { t.contains($0) }
    }

    static func lighting(for scene: SceneItem) -> String {
        let tod = scene.timeOfDay.uppercased()
        var base: String
        switch true {
        case tod.contains("NIGHT"): base = "low-key night lighting, practical sources, cool moonlight fill"
        case tod.contains("MORNING"): base = "soft early-morning light, low warm sun, gentle haze"
        case tod.contains("EVENING") || tod.contains("DUSK"): base = "golden-hour warm key, long shadows"
        default: base = scene.interior ? "motivated daylight through windows, soft bounce" : "natural daylight, overcast diffusion"
        }
        if isSwimming(scene) { base += ", caustic reflections from pool water, high-key aquatic centre skylights" }
        return base
    }

    /// Builds a shot list from the scene's screenplay. Returns shots (not inserted).
    static func plan(scene: SceneItem, wardrobeFor: (String, Int) -> String) -> [Shot] {
        let doc = FountainParser.parse(scene.screenplayText.isEmpty ? scene.heading + "\n\n" + scene.summary : scene.screenplayText)
        let elements = doc.scenes.flatMap(\.elements)
        var shots: [Shot] = []
        var order = 0
        let prefix = "\(scene.episode?.code ?? "F")-SC\(String(format: "%03d", scene.number))"
        let light = lighting(for: scene)
        func add(_ type: ShotType, action: String = "", dialogue: String = "", actors: [String], seconds: Double, camera: String) {
            order += 1
            let s = Shot(code: "\(prefix)-\(String(format: "%02d", order))", order: order, type: type)
            s.action = action
            s.dialogue = dialogue
            s.actorNames = actors
            s.intendedSeconds = max(1.5, min(8, seconds))
            s.cameraDirection = camera
            s.lighting = light
            s.locationName = scene.location
            s.wardrobeNote = actors.map { "\($0): \(wardrobeFor($0, scene.storyDay))" }.joined(separator: "; ")
            shots.append(s)
        }

        let cast = scene.characterNames
        if isSwimming(scene) {
            add(.establishing, action: "Aquatic centre, lanes and lane ropes, skylights", actors: [], seconds: 4, camera: "Slow push-in from the stands")
            add(.wide, action: "Swimmers on the pool deck / starting blocks", actors: cast, seconds: 4, camera: "Locked-off wide, deck level")
        } else {
            add(.establishing, action: scene.heading, actors: [], seconds: 3, camera: "Static establishing")
        }

        var lastSpeaker: String? = nil
        var speakerIndex = 0
        var i = 0
        while i < elements.count {
            switch elements[i] {
            case .action(let a):
                let swim = isSwimming(scene) && ["dive", "swim", "stroke", "race", "underwater", "turn"].contains { a.lowercased().contains($0) }
                if swim {
                    add(.tracking, action: a, actors: cast, seconds: 5, camera: "Underwater tracking alongside the swimmer — DEMANDING: water + motion, review closely")
                    add(.pov, action: "Lane-line POV, bubbles and black line", actors: [], seconds: 2.5, camera: "Submerged POV")
                } else {
                    add(.medium, action: a, actors: cast, seconds: Double(TextUtils.wordCount(a)) / RuntimeEstimator.actionWordsPerSecond, camera: "Dolly-style lateral move")
                }
            case .character(let name):
                var lines: [String] = []
                var j = i + 1
                while j < elements.count {
                    if case .dialogue(let d) = elements[j] { lines.append(d) } else if case .parenthetical = elements[j] {} else { break }
                    j += 1
                }
                let text = lines.joined(separator: " ")
                let secs = Double(TextUtils.wordCount(text)) / RuntimeEstimator.dialogueWordsPerSecond
                let partner = cast.first(where: { $0 != name })
                let type: ShotType = speakerIndex % 3 == 2 ? .closeUp : (partner != nil ? .overShoulder : .closeUp)
                add(type, dialogue: text, actors: partner.map { [name, $0] } ?? [name], seconds: secs, camera: type == .overShoulder ? "Over \(partner ?? "")'s shoulder onto \(name)" : "Slow push on \(name)")
                if let partner, lastSpeaker != nil, speakerIndex % 2 == 1 {
                    add(.reaction, action: "\(partner) reacts", actors: [partner], seconds: 1.8, camera: "Reaction close-up")
                }
                lastSpeaker = name
                speakerIndex += 1
                i = j
                continue
            default: break
            }
            i += 1
        }
        if shots.count < 3 && !cast.isEmpty {
            add(.closeUp, action: "Emotional beat", actors: [cast[0]], seconds: 3, camera: "Handheld close-up")
        }
        return shots
    }

    @MainActor
    static func planProduction(_ production: Production, context: ModelContext, wardrobe: [WardrobeItem]) -> Int {
        var count = 0
        for ep in production.sortedEpisodes {
            for scene in ep.sortedScenes where scene.shots.isEmpty {
                let shots = plan(scene: scene) { name, day in
                    wardrobe.first(where: { $0.characterName.uppercased() == name.uppercased() && $0.storyDay == day && $0.productionTitle == production.title })?.summary
                        ?? wardrobe.first(where: { $0.characterName.uppercased() == name.uppercased() })?.summary
                        ?? "Day \(day) costume"
                }
                for s in shots {
                    s.scene = scene
                    context.insert(s)
                }
                count += shots.count
            }
        }
        return count
    }
}

/// Recommends actors for roles from their profiles, skills, permissions and history.
enum CastingDirector {
    struct Recommendation: Identifiable {
        let actor: DigitalActor
        let score: Double
        let reasons: [String]
        var id: UUID { actor.uid }
    }

    static func requiredSkills(for role: StoryCharacter, genres: [String]) -> [String] {
        var skills = ["presence", "dialogue", "consistency"]
        let g = genres.joined(separator: " ").lowercased() + " " + role.summary.lowercased()
        if g.contains("romance") || role.role == .romantic { skills += ["romantic", "chemistry"] }
        if g.contains("sport") || g.contains("swim") || role.role == .stunt { skills += ["movement", "action"] }
        if g.contains("drama") { skills += ["drama", "emotional"] }
        if g.contains("comedy") { skills += ["comedy", "improv"] }
        return skills
    }

    static func parseAge(_ s: String) -> ClosedRange<Int>? {
        let nums = TextUtils.matches("(\\d{1,2})", in: s).compactMap { Int($0[1]) }
        guard let lo = nums.first else { return nil }
        return lo...(nums.count > 1 ? max(lo, nums[1]) : lo + 5)
    }

    static func recommend(for role: StoryCharacter, actors: [DigitalActor], genres: [String]) -> [Recommendation] {
        let skills = role.requiredSkills.isEmpty ? requiredSkills(for: role, genres: genres) : role.requiredSkills
        return actors.compactMap { actor -> Recommendation? in
            guard ConsentGuard.check(actor, for: .likeness).allowed, actor.available else { return nil }
            var score = 0.0
            var reasons: [String] = []
            let skillAvg = skills.reduce(0.0) { $0 + Double(actor.skillLevel($1)) } / Double(max(1, skills.count))
            score += skillAvg / 100 * 40
            reasons.append("Relevant skills avg Lv \(Int(skillAvg))")
            if let range = parseAge(role.ageRange) {
                let overlap = max(0, min(range.upperBound, actor.playingAgeHigh) - max(range.lowerBound, actor.playingAgeLow))
                if overlap > 0 { score += 20; reasons.append("Playing age fits") } else { score -= 10; reasons.append("Playing age outside \(role.ageRange)") }
            } else { score += 10 }
            let genreHit = actor.specialtyGenres.filter { g in genres.contains(where: { $0.localizedCaseInsensitiveContains(g) }) }
            if !genreHit.isEmpty { score += 15; reasons.append("Genre: \(genreHit.joined(separator: ", "))") }
            let human = actor.voiceSamples.filter { !$0.isSynthetic }
            if !human.isEmpty { score += min(10, Double(human.count) * 2); reasons.append("\(human.count) voice sample(s)") }
            if actor.roles.contains(where: { $0.name.caseInsensitiveCompare(role.name) == .orderedSame }) { score += 15; reasons.append("Role continuity") }
            if !role.appearanceNeeds.isEmpty {
                let words = role.appearanceNeeds.lowercased().split(separator: " ").map(String.init).filter { $0.count > 3 }
                let desc = (actor.appearance + " " + actor.hair + " " + actor.build).lowercased()
                let hits = words.filter { desc.contains($0) }.count
                if hits > 0 { score += Double(min(10, hits * 3)); reasons.append("Matches appearance notes") }
            }
            return Recommendation(actor: actor, score: score, reasons: reasons)
        }.sorted { $0.score > $1.score }
    }
}
