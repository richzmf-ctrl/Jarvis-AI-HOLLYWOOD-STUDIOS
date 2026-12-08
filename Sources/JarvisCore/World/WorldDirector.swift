import Foundation

/// J.A.R.V.I.S. world planning. With a local language model it asks for a JSON recipe and validates it; without one
/// (or when the model's JSON is unusable) it uses a deterministic keyword planner. Both paths are labelled.
public enum WorldDirector {
    static func has(_ t: String, _ words: [String]) -> Bool { words.contains { t.contains($0) } }

    public static func plan(prompt: String, cast: [WorldRecipe.Character] = []) -> WorldRecipe {
        let t = prompt.lowercased()
        var r = WorldRecipe(title: String(prompt.prefix(60)), seed: UInt64(abs(prompt.hashValue % 1_000_000)) + 1)
        r.seed = prompt.utf8.reduce(1469598103934665603 as UInt64) { ($0 ^ UInt64($1)) &* 1099511628211 } % 1_000_000 + 1
        let terrains: [(WorldRecipe.Terrain, [String])] = [(.alien, ["alien", "another planet", "extraterrestrial", "mars"]), (.mountains, ["mountain", "cliff", "peak", "canyon"]),
            (.desert, ["desert", "dune", "sahara", "wasteland"]), (.snowfield, ["snow", "arctic", "tundra", "north pole", "ice"]), (.beach, ["beach", "coast", "shore", "ocean", "sea"]),
            (.city, ["city", "street", "downtown", "town", "alley", "rooftop"]), (.forest, ["forest", "woods", "jungle", "grove"]),
            (.interior, ["room", "inside", "hall", "kitchen", "office", "bedroom", "castle interior"]), (.flat, ["field", "plain", "meadow", "arena", "stadium"])]
        r.terrain = terrains.first { has(t, $0.1) }?.0 ?? .hills
        r.time = has(t, ["night", "midnight", "moon", "dark"]) ? .night : has(t, ["sunset", "dusk", "golden hour", "evening"]) ? .sunset : has(t, ["dawn", "sunrise", "morning"]) ? .dawn : .day
        r.weather = has(t, ["storm", "thunder", "lightning"]) ? .storm : has(t, ["rain", "drizzle", "downpour"]) ? .rain : has(t, ["snow", "blizzard"]) ? .snow : has(t, ["fog", "mist", "haze"]) ? .fog : .clear
        r.water = has(t, ["lake", "river", "ocean", "sea", "beach", "pond", "water"])
        // Props
        switch r.terrain {
        case .forest: r.props += [.init(kind: .tree, count: 140, radius: 70), .init(kind: .pine, count: 60, radius: 80), .init(kind: .rock, count: 25)]
        case .city: r.props += [.init(kind: .building, count: 46, radius: 70), .init(kind: .lamp, count: 14, radius: 22), .init(kind: .car, count: 8, radius: 20)]
        case .mountains: r.props += [.init(kind: .pine, count: 70, radius: 90), .init(kind: .rock, count: 50, radius: 60)]
        case .desert: r.props += [.init(kind: .rock, count: 30, radius: 70), .init(kind: .ruin, count: 5, radius: 35)]
        case .snowfield: r.props += [.init(kind: .pine, count: 50, radius: 70), .init(kind: .house, count: 3, radius: 30)]
        case .beach: r.props += [.init(kind: .rock, count: 18, radius: 40)]
        case .alien: r.props += [.init(kind: .crystal, count: 60, radius: 60), .init(kind: .rock, count: 30, radius: 70)]
        case .interior: r.props += [.init(kind: .wall, count: 4, radius: 9), .init(kind: .table, count: 2, radius: 4), .init(kind: .lamp, count: 3, radius: 6)]
        case .hills, .flat: r.props += [.init(kind: .tree, count: 40, radius: 70), .init(kind: .rock, count: 15)]
        }
        let extraProps: [(WorldRecipe.PropKind, [String])] = [(.castle(), ["castle", "fortress"]), (.ruin, ["ruin", "temple"]), (.ship, ["spaceship", "starship", "ship"]),
                                                                 (.campfire, ["campfire", "bonfire"]), (.house, ["house", "cabin", "cottage"]), (.tower, ["tower", "lighthouse"]), (.bench, ["bench", "park"])]
        for (k, w) in extraProps where has(t, w) { r.props.append(.init(kind: k, count: k == .house ? 4 : 1, radius: k == .campfire ? 0.1 : 18, center: k == .campfire ? .init(0, 2) : .init(0, -14))) }
        // VFX
        let fx: [(WorldRecipe.VFXKind, [String])] = [(.fire, ["fire", "burning", "flames", "campfire", "bonfire"]), (.smoke, ["smoke", "burning", "aftermath"]),
            (.explosion, ["explosion", "explodes", "blast", "bomb"]), (.magic, ["magic", "spell", "wizard", "enchanted", "sorcer"]), (.sparks, ["sparks", "welding", "sword fight", "robot"]),
            (.fireflies, ["fireflies", "enchanted forest"]), (.dust, ["dust", "sandstorm"]), (.portal, ["portal", "wormhole", "rift", "multiverse", "convergence"]),
            (.lightning, ["lightning", "thunder"]), (.energyBeam, ["laser", "energy beam", "blaster", "power"])]
        for (k, w) in fx where has(t, w) {
            let at: WorldRecipe.Vec = k == .portal ? .init(0, -8) : (k == .fire && has(t, ["campfire", "bonfire"]) ? .init(0, 2) : .init(0, -4))
            r.effects.append(.init(kind: k, at: at, intensity: 1, start: k == .explosion ? 3 : 0))
        }
        if r.weather == .rain || r.weather == .storm { r.effects.append(.init(kind: .rain, intensity: r.weather == .storm ? 1.6 : 1)) }
        if r.weather == .snow { r.effects.append(.init(kind: .snow)) }
        if r.weather == .storm && !r.effects.contains(where: { $0.kind == .lightning }) { r.effects.append(.init(kind: .lightning)) }
        // Characters
        var chars = cast
        let counted: Int? = [("two ", 2), ("three ", 3), ("four ", 4), ("five ", 5), ("six ", 6), ("couple", 2), ("pair of", 2)].first { t.contains($0.0) }?.1
        let n = chars.isEmpty ? counted ?? (has(t, ["alone", "a man", "a woman", "one person", "a hero", "lone"]) ? 1 : (has(t, ["crowd", "army", "group", "friends"]) ? 4 : (has(t, ["two", "couple", "duel", "fight", "together"]) ? 2 : 1))) : chars.count
        if chars.isEmpty {
            let looks: [(String, String, String)] = [("Nova", "olive", "dark long"), ("Kai", "brown", "black short"), ("Ari", "fair", "red curly"), ("Jules", "dark brown", "black buzz")]
            for i in 0..<n { let l = looks[i % looks.count]; chars.append(.init(name: l.0, appearance: .from(name: l.0, appearance: l.1, hair: l.2, wardrobe: [["red jacket", "navy coat", "green hoodie", "white shirt"][i % 4]]), start: .init(0, 0))) }
        }
        for i in chars.indices { chars[i].start = .init(Double(i) * 2.2 - Double(chars.count - 1) * 1.1, 6) }
        r.characters = chars
        // Actions (whole duration ~12 s)
        r.duration = has(t, ["long", "epic"]) ? 18 : 12
        let verbs: [(WorldRecipe.Verb, [String])] = [(.run, ["run", "chase", "flee", "sprint", "escape"]), (.fight, ["fight", "duel", "battle", "punch", "sword"]),
            (.dance, ["dance", "party", "celebrat"]), (.jump, ["jump", "leap"]), (.wave, ["wave", "greet", "hello", "goodbye"]), (.sit, ["sit", "rest", "campfire"]),
            (.cheer, ["cheer", "victory", "win"]), (.kneel, ["kneel", "propose", "pray"]), (.point, ["point", "look at", "discover"]), (.walk, ["walk", "stroll", "explore", "approach", "arrive"])]
        let main = verbs.first { has(t, $0.1) }?.0 ?? .walk
        for i in r.characters.indices {
            let s = r.characters[i].start
            switch main {
            case .walk, .run:
                let speed = main == .run ? 4.2 : 1.35, dur = r.duration * 0.7
                r.actions.append(.init(character: i, verb: main, to: .init(s.x, s.z - speed * dur), start: 0.6 + Double(i) * 0.3, duration: dur))
                r.actions.append(.init(character: i, verb: .idle, start: 0.6 + Double(i) * 0.3 + dur, duration: r.duration))
            case .fight:
                r.actions.append(.init(character: i, verb: .walk, to: .init(i % 2 == 0 ? -0.9 : 0.9, 2), start: 0, duration: 2.4))
                r.actions.append(.init(character: i, verb: .fight, start: 2.4, duration: r.duration - 2.4))
            default:
                r.actions.append(.init(character: i, verb: .walk, to: .init(s.x, s.z - 3), start: 0, duration: 2.2))
                r.actions.append(.init(character: i, verb: main, start: 2.2, duration: r.duration - 2.2))
            }
        }
        // Coverage: establishing → follow/tracking → orbit/close-up
        let d = r.duration
        r.camera = [.init(shot: .establishing, start: 0, duration: d * 0.28), .init(shot: main == .run || main == .walk ? .tracking : .orbit, target: 0, start: d * 0.28, duration: d * 0.42),
                    .init(shot: r.characters.count > 1 ? .overShoulder : .closeUp, target: 0, start: d * 0.7, duration: d * 0.3)]
        r.notes.append("Planned by the J.A.R.V.I.S. rule planner (keyword-based).")
        r.sanitise()
        return r
    }

    /// Builds a world from a screenplay scene: heading → place/time, cues → cast, action lines → movement and effects.
    public static func plan(scene: String, cast: [WorldRecipe.Character] = []) -> WorldRecipe {
        let sp = FountainParser.parse(scene)
        var heading = "", action = "", names: [String] = []
        for el in sp.elements {
            switch el {
            case .sceneHeading(let h, _): if heading.isEmpty { heading = h }
            case .action(let a): action += " " + a
            case .character(let n, _, _): if !names.contains(n) { names.append(n) }
            default: break
            }
        }
        var castList = cast
        if castList.isEmpty { castList = names.prefix(6).map { .init(name: $0.capitalized, appearance: .from(name: $0.capitalized), start: .init(0, 0)) } }
        var r = plan(prompt: heading + " " + action + (heading.uppercased().hasPrefix("INT") ? " inside room" : ""), cast: castList)
        r.title = heading.isEmpty ? r.title : heading
        r.notes = ["Planned from screenplay scene by the J.A.R.V.I.S. rule planner."]
        return r
    }

    public static let jsonSchemaHint = """
    Respond with ONLY JSON: {"title":str,"terrain":one of [flat,hills,mountains,desert,snowfield,beach,city,forest,interior,alien],"time":[dawn,day,sunset,night],\
    "weather":[clear,rain,snow,fog,storm],"water":bool,"props":[{"kind":[tree,pine,rock,building,tower,house,lamp,car,crystal,campfire,bench,table,wall,ruin,ship],"count":int,"radius":m}],\
    "effects":[{"kind":[fire,smoke,rain,snow,sparks,magic,explosion,fireflies,dust,portal,lightning,energyBeam],"at":{"x":m,"z":m},"start":s}],\
    "actions":[{"character":index,"verb":[idle,walk,run,wave,sit,jump,dance,fight,point,turn,kneel,cheer],"to":{"x":m,"z":m},"start":s,"duration":s}],\
    "camera":[{"shot":[establishing,wide,follow,orbit,dolly,crane,closeUp,tracking,overShoulder],"target":index,"start":s,"duration":s}],"duration":s}
    """

    /// Model-planned world. Characters come from the cast; the model directs everything else. Falls back to rules.
    public static func plan(prompt: String, cast: [WorldRecipe.Character], model: LocalLanguageModel?) async -> WorldRecipe {
        var fallback = plan(prompt: prompt, cast: cast)
        guard let model else { return fallback }
        struct Partial: Decodable {
            var title: String?; var terrain: WorldRecipe.Terrain?; var time: WorldRecipe.TimeOfDay?; var weather: WorldRecipe.Weather?; var water: Bool?
            var props: [WorldRecipe.Prop]?; var effects: [WorldRecipe.Effect]?; var actions: [WorldRecipe.Action]?; var camera: [WorldRecipe.CameraMove]?; var duration: Double?
        }
        let castText = fallback.characters.enumerated().map { "\($0.offset): \($0.element.name) starts at x=\($0.element.start.x) z=\($0.element.start.z)" }.joined(separator: "\n")
        do {
            let raw = try await model.complete(system: "You are a film director planning a 3D scene. Negative z is away from camera. " + jsonSchemaHint,
                                               prompt: "Scene: \(prompt)\nCast:\n\(castText)", maxTokens: 1400)
            guard let a = raw.firstIndex(of: "{"), let b = raw.lastIndex(of: "}") else { return fallback }
            let p = try JSONDecoder().decode(Partial.self, from: Data(raw[a...b].utf8))
            var r = fallback
            r.title = p.title ?? r.title; r.terrain = p.terrain ?? r.terrain; r.time = p.time ?? r.time; r.weather = p.weather ?? r.weather; r.water = p.water ?? r.water
            if let v = p.props, !v.isEmpty { r.props = v }; if let v = p.effects { r.effects = v }; if let v = p.actions, !v.isEmpty { r.actions = v }
            if let v = p.camera, !v.isEmpty { r.camera = v }; r.duration = p.duration ?? r.duration
            r.notes = ["Planned by local model \(model.identifier); validated and clamped by J.A.R.V.I.S."]
            r.sanitise()
            return r
        } catch {
            fallback.notes.append("Model plan unusable (\(error)); rule planner used.")
            return fallback
        }
    }
}

extension WorldRecipe.PropKind { static func castle() -> WorldRecipe.PropKind { .tower } }
