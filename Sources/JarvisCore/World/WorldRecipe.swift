import Foundation

/// A complete, renderer-independent description of a 3D scene that J.A.R.V.I.S. builds from a prompt or a screenplay
/// scene: terrain, sky, weather, props, VFX, characters, their actions, camera coverage and sound.
public struct WorldRecipe: Codable, Equatable, Sendable {
    public enum Terrain: String, Codable, CaseIterable, Sendable { case flat, hills, mountains, desert, snowfield, beach, city, forest, interior, alien }
    public enum TimeOfDay: String, Codable, CaseIterable, Sendable { case dawn, day, sunset, night }
    public enum Weather: String, Codable, CaseIterable, Sendable { case clear, rain, snow, fog, storm }
    public enum PropKind: String, Codable, CaseIterable, Sendable { case tree, pine, rock, building, tower, house, lamp, car, crystal, campfire, bench, table, wall, ruin, ship }
    public enum VFXKind: String, Codable, CaseIterable, Sendable { case fire, smoke, rain, snow, sparks, magic, explosion, fireflies, dust, portal, lightning, energyBeam }
    public enum Verb: String, Codable, CaseIterable, Sendable { case idle, walk, run, wave, sit, jump, dance, fight, point, turn, kneel, cheer }
    public enum Shot: String, Codable, CaseIterable, Sendable { case establishing, wide, follow, orbit, dolly, crane, closeUp, tracking, overShoulder }

    public struct Vec: Codable, Equatable, Sendable { public var x: Double, z: Double; public init(_ x: Double, _ z: Double) { self.x = x; self.z = z } }
    public struct Prop: Codable, Equatable, Sendable { public var kind: PropKind; public var count: Int; public var radius: Double; public var center: Vec
        public init(kind: PropKind, count: Int, radius: Double = 30, center: Vec = Vec(0, 0)) { self.kind = kind; self.count = count; self.radius = radius; self.center = center } }
    public struct Effect: Codable, Equatable, Sendable { public var kind: VFXKind; public var at: Vec; public var intensity: Double; public var start: Double; public var end: Double
        public init(kind: VFXKind, at: Vec = Vec(0, 0), intensity: Double = 1, start: Double = 0, end: Double = .infinity) { self.kind = kind; self.at = at; self.intensity = intensity; self.start = start; self.end = end }
        enum CodingKeys: String, CodingKey { case kind, at, intensity, start, end }
        public init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            kind = try c.decode(VFXKind.self, forKey: .kind); at = try c.decodeIfPresent(Vec.self, forKey: .at) ?? Vec(0, 0)
            intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? 1; start = try c.decodeIfPresent(Double.self, forKey: .start) ?? 0
            end = try c.decodeIfPresent(Double.self, forKey: .end) ?? 1e9
        }
        public func encode(to e: Encoder) throws {
            var c = e.container(keyedBy: CodingKeys.self)
            try c.encode(kind, forKey: .kind); try c.encode(at, forKey: .at); try c.encode(intensity, forKey: .intensity); try c.encode(start, forKey: .start)
            try c.encode(end.isFinite ? end : 1e9, forKey: .end)
        }
    }
    public struct Character: Codable, Equatable, Sendable {
        public var name: String; public var appearance: ActorAppearance; public var start: Vec; public var heightM: Double
        /// Optional 3D scan (USDZ) of a real person who consented — the owner's digital double. Auto-rigged at build time.
        public var scanFile: String?
        public init(name: String, appearance: ActorAppearance, start: Vec, heightM: Double = 1.75, scanFile: String? = nil) {
            self.name = name; self.appearance = appearance; self.start = start; self.heightM = heightM; self.scanFile = scanFile
        }
    }
    public struct Action: Codable, Equatable, Sendable {
        public var character: Int; public var verb: Verb; public var to: Vec?; public var start: Double; public var duration: Double
        public init(character: Int, verb: Verb, to: Vec? = nil, start: Double, duration: Double) { self.character = character; self.verb = verb; self.to = to; self.start = start; self.duration = duration }
    }
    public struct CameraMove: Codable, Equatable, Sendable {
        public var shot: Shot; public var target: Int?; public var start: Double; public var duration: Double
        public init(shot: Shot, target: Int? = nil, start: Double, duration: Double) { self.shot = shot; self.target = target; self.start = start; self.duration = duration }
    }

    public var title: String
    public var terrain: Terrain
    public var time: TimeOfDay
    public var weather: Weather
    public var water: Bool
    public var seed: UInt64
    public var props: [Prop]
    public var effects: [Effect]
    public var characters: [Character]
    public var actions: [Action]
    public var camera: [CameraMove]
    public var duration: Double
    public var notes: [String]

    public init(title: String, terrain: Terrain = .hills, time: TimeOfDay = .day, weather: Weather = .clear, water: Bool = false, seed: UInt64 = 1,
                props: [Prop] = [], effects: [Effect] = [], characters: [Character] = [], actions: [Action] = [], camera: [CameraMove] = [], duration: Double = 10, notes: [String] = []) {
        self.title = title; self.terrain = terrain; self.time = time; self.weather = weather; self.water = water; self.seed = seed; self.props = props
        self.effects = effects; self.characters = characters; self.actions = actions; self.camera = camera; self.duration = duration; self.notes = notes
    }

    /// Clamp and repair anything a model produced: indexes, timings, counts.
    public mutating func sanitise() {
        duration = min(120, max(2, duration))
        props = props.map { var p = $0; p.count = min(400, max(0, p.count)); p.radius = min(200, max(2, p.radius)); return p }
        actions = actions.filter { characters.indices.contains($0.character) }.map { var a = $0; a.start = max(0, a.start); a.duration = max(0.3, a.duration); return a }
        camera = camera.map { var c = $0; if let t = c.target, !characters.indices.contains(t) { c.target = nil }; c.duration = max(0.5, c.duration); return c }
        if camera.isEmpty { camera = [CameraMove(shot: .establishing, start: 0, duration: duration)] }
        for e in effects.indices { if effects[e].end > duration { effects[e].end = duration } }
    }
}

/// Smooth value-noise heightfield shared by the renderer, choreography (feet on the ground) and tests.
public struct TerrainField: Sendable {
    public let kind: WorldRecipe.Terrain, seed: UInt64
    public init(kind: WorldRecipe.Terrain, seed: UInt64) { self.kind = kind; self.seed = seed }
    func hash(_ x: Int, _ z: Int) -> Double {
        var h = UInt64(bitPattern: Int64(x &* 374761393 &+ z &* 668265263)) &+ seed &* 0x9E3779B97F4A7C15
        h = (h ^ (h >> 30)) &* 0xBF58476D1CE4E5B9; h = (h ^ (h >> 27)) &* 0x94D049BB133111EB; h ^= h >> 31
        return Double(h % 1_000_000) / 1_000_000
    }
    func noise(_ x: Double, _ z: Double) -> Double {
        let xi = Int(floor(x)), zi = Int(floor(z)), fx = x - floor(x), fz = z - floor(z)
        let sx = fx * fx * (3 - 2 * fx), sz = fz * fz * (3 - 2 * fz)
        let a = hash(xi, zi), b = hash(xi + 1, zi), c = hash(xi, zi + 1), d = hash(xi + 1, zi + 1)
        return (a + (b - a) * sx) + ((c + (d - c) * sx) - (a + (b - a) * sx)) * sz
    }
    func fbm(_ x: Double, _ z: Double, octaves: Int) -> Double {
        var s = 0.0, amp = 0.5, f = 1.0
        for _ in 0..<octaves { s += amp * (noise(x * f, z * f) - 0.5); amp *= 0.5; f *= 2.03 }
        return s
    }
    /// Height in metres. The 12 m disc around the origin (the action area) is kept gentle so performers stay grounded.
    public func height(_ x: Double, _ z: Double) -> Double {
        let r = sqrt(x * x + z * z), stage = min(1, max(0, (r - 12) / 25))
        let base: Double
        switch kind {
        case .flat, .interior, .city: return 0
        case .hills, .forest: base = fbm(x / 40, z / 40, octaves: 5) * 14
        case .mountains: base = fbm(x / 70, z / 70, octaves: 6) * 34 + pow(stage, 2) * 30
        case .desert: base = abs(fbm(x / 35, z / 55, octaves: 4)) * 12
        case .snowfield: base = fbm(x / 50, z / 50, octaves: 5) * 10
        case .beach: base = min(2, fbm(x / 40, z / 40, octaves: 3) * 4) + (z < -10 ? (z + 10) * 0.08 : 0)
        case .alien: base = fbm(x / 25, z / 25, octaves: 6) * 18
        }
        return base * (0.15 + 0.85 * stage)
    }
}
