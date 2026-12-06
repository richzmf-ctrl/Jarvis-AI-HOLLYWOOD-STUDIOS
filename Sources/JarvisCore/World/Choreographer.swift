import Foundation

/// Full-body performance for 3D characters: root path over the terrain, facing, and joint angles for a 15-joint
/// humanoid, driven by the recipe's actions (walk, run, sit, jump, dance, fight, wave, point, kneel, cheer…).
/// Angles are semantic: pitch > 0 swings a limb forward, roll > 0 raises an arm sideways, bend > 0 flexes knee/elbow.
public enum Joint: String, CaseIterable, Codable, Sendable {
    case hips, spine, chest, neck, head, lShoulder, lElbow, rShoulder, rElbow, lHip, lKnee, lAnkle, rHip, rKnee, rAnkle
}

public struct JointAngles: Equatable, Sendable { public var pitch = 0.0, roll = 0.0, yaw = 0.0, bend = 0.0; public init() {} }

public struct BodyPose3D: Sendable {
    public var x: Double, y: Double, z: Double      // root (feet level) in metres
    public var heading: Double                       // radians; 0 = facing +z (toward the default camera)
    public var hipsLift: Double                      // vertical offset of the pelvis (sit/kneel/jump/bob), metres
    public var joints: [Joint: JointAngles]
    public var verb: WorldRecipe.Verb
    public func angle(_ j: Joint) -> JointAngles { joints[j] ?? JointAngles() }
}

public struct Choreographer: Sendable {
    public let recipe: WorldRecipe
    public let terrain: TerrainField
    public init(recipe: WorldRecipe) { self.recipe = recipe; terrain = TerrainField(kind: recipe.terrain, seed: recipe.seed) }

    struct Segment { var from: WorldRecipe.Vec; var to: WorldRecipe.Vec; var start: Double; var end: Double; var verb: WorldRecipe.Verb; var stride: Double }

    func segments(_ i: Int) -> [Segment] {
        var pos = recipe.characters[i].start, out: [Segment] = []
        for a in recipe.actions.filter({ $0.character == i }).sorted(by: { $0.start < $1.start }) {
            let to = a.to ?? pos
            let stride = a.verb == .run ? 2.6 : 1.45
            out.append(Segment(from: pos, to: to, start: a.start, end: a.start + a.duration, verb: a.verb, stride: stride))
            pos = to
        }
        return out
    }

    /// Root position, travelled distance and current verb at time t.
    func root(_ i: Int, _ t: Double) -> (WorldRecipe.Vec, Double, WorldRecipe.Verb, Double, Double) {
        let segs = segments(i)
        var pos = recipe.characters[i].start, dist = 0.0, verb: WorldRecipe.Verb = .idle, heading = 0.0, local = t
        for s in segs {
            let len = hypot(s.to.x - s.from.x, s.to.z - s.from.z)
            if len > 0.01 { heading = atan2(s.to.x - s.from.x, s.to.z - s.from.z) }
            if t < s.start { break }
            let u = min(1, (t - s.start) / max(0.01, s.end - s.start))
            pos = WorldRecipe.Vec(s.from.x + (s.to.x - s.from.x) * u, s.from.z + (s.to.z - s.from.z) * u)
            dist = len * u
            verb = (t <= s.end || len < 0.01) ? s.verb : .idle
            if t > s.end && len >= 0.01 { verb = .idle }
            local = t - s.start
        }
        if verb == .idle || verb == .fight || verb == .dance || verb == .wave || verb == .cheer || verb == .point {
            // Face partner for fights/dialogue, otherwise the camera side.
            let others = recipe.characters.indices.filter { $0 != i }
            if verb == .fight, let o = others.first { let p = root(o, -1).0; heading = atan2(p.x - pos.x, p.z - pos.z) }
            else if verb != .idle || segs.isEmpty { heading = 0 }
        }
        return (pos, dist, verb, heading, local)
    }

    public func pose(_ i: Int, at t: Double) -> BodyPose3D {
        let (pos, dist, verb, heading, lt) = root(i, t)
        var j: [Joint: JointAngles] = [:]
        func set(_ k: Joint, pitch: Double = 0, roll: Double = 0, yaw: Double = 0, bend: Double = 0) { var a = JointAngles(); a.pitch = pitch; a.roll = roll; a.yaw = yaw; a.bend = bend; j[k] = a }
        var lift = 0.0
        let breathe = sin(t * 2.1 + Double(i)) * 0.02
        set(.chest, pitch: breathe); set(.lShoulder, roll: 0.08); set(.rShoulder, roll: 0.08); set(.lElbow, bend: 0.15); set(.rElbow, bend: 0.15)
        switch verb {
        case .walk, .run:
            let run = verb == .run
            let stride = run ? 2.6 : 1.45
            let ph = dist / stride * 2 * .pi
            let amp = run ? 0.75 : 0.42
            set(.lHip, pitch: sin(ph) * amp); set(.rHip, pitch: -sin(ph) * amp)
            set(.lKnee, bend: max(0, -cos(ph)) * (run ? 1.4 : 0.7) + 0.05); set(.rKnee, bend: max(0, cos(ph)) * (run ? 1.4 : 0.7) + 0.05)
            set(.lAnkle, pitch: -sin(ph) * 0.2); set(.rAnkle, pitch: sin(ph) * 0.2)
            set(.lShoulder, pitch: -sin(ph) * amp * 0.9, roll: 0.1); set(.rShoulder, pitch: sin(ph) * amp * 0.9, roll: 0.1)
            set(.lElbow, bend: run ? 1.5 : 0.35); set(.rElbow, bend: run ? 1.5 : 0.35)
            set(.spine, pitch: run ? 0.22 : 0.04); set(.chest, yaw: sin(ph) * 0.12)
            lift = abs(cos(ph)) * (run ? 0.07 : 0.03) - (run ? 0.03 : 0)
        case .sit:
            set(.lHip, pitch: 1.5); set(.rHip, pitch: 1.5); set(.lKnee, bend: 1.55); set(.rKnee, bend: 1.55)
            set(.lShoulder, pitch: 0.35); set(.rShoulder, pitch: 0.35); set(.lElbow, bend: 0.9); set(.rElbow, bend: 0.9)
            lift = -0.42
        case .kneel:
            set(.lHip, pitch: 1.4); set(.lKnee, bend: 1.5); set(.rHip, pitch: -0.1); set(.rKnee, bend: 1.6); lift = -0.45
            set(.rShoulder, pitch: 0.9); set(.rElbow, bend: 0.4)
        case .jump:
            let c = (lt.truncatingRemainder(dividingBy: 1.4)) / 1.4
            let air = c > 0.25 && c < 0.75 ? sin((c - 0.25) / 0.5 * .pi) : 0
            let crouch = c < 0.25 ? sin(c / 0.25 * .pi) : (c > 0.75 ? sin((c - 0.75) / 0.25 * .pi) : 0)
            lift = air * 0.65 - crouch * 0.18
            set(.lHip, pitch: crouch * 0.8 + air * 0.4); set(.rHip, pitch: crouch * 0.8 + air * 0.4)
            set(.lKnee, bend: crouch * 1.2 + air * 0.6); set(.rKnee, bend: crouch * 1.2 + air * 0.6)
            set(.lShoulder, pitch: -0.4 + air * 2.4, roll: 0.2); set(.rShoulder, pitch: -0.4 + air * 2.4, roll: 0.2)
        case .wave:
            set(.rShoulder, pitch: 0.2, roll: 2.5); set(.rElbow, bend: 0.5 + sin(t * 9) * 0.35); set(.head, roll: sin(t * 1.3) * 0.05)
        case .cheer:
            let b = abs(sin(t * 5)); lift = b * 0.08
            set(.lShoulder, roll: 2.7 - b * 0.2); set(.rShoulder, roll: 2.7 - b * 0.2); set(.lElbow, bend: 0.2); set(.rElbow, bend: 0.2)
            set(.lKnee, bend: b * 0.25); set(.rKnee, bend: b * 0.25); set(.lHip, pitch: b * 0.15); set(.rHip, pitch: b * 0.15)
        case .point:
            set(.rShoulder, pitch: 1.45); set(.rElbow, bend: 0.05); set(.head, yaw: 0.1); set(.chest, yaw: -0.15)
        case .dance:
            let b = t * 2 * .pi * 1.0
            lift = abs(sin(b)) * 0.06 - 0.04
            set(.hips, roll: sin(b) * 0.12); set(.chest, roll: -sin(b) * 0.15, yaw: sin(b / 2) * 0.3)
            set(.lShoulder, pitch: 0.5 + sin(b) * 0.6, roll: 0.9); set(.rShoulder, pitch: 0.5 - sin(b) * 0.6, roll: 0.9)
            set(.lElbow, bend: 1.2); set(.rElbow, bend: 1.2)
            set(.lKnee, bend: 0.3 + max(0, sin(b)) * 0.4); set(.rKnee, bend: 0.3 + max(0, -sin(b)) * 0.4); set(.lHip, pitch: 0.2); set(.rHip, pitch: 0.2)
        case .fight:
            let c = (lt * 1.6 + Double(i) * 0.5).truncatingRemainder(dividingBy: 2)
            let punchL = c < 0.35 ? sin(c / 0.35 * .pi) : 0, punchR = (c > 1 && c < 1.35) ? sin((c - 1) / 0.35 * .pi) : 0
            set(.lShoulder, pitch: 0.9 + punchL * 0.6, roll: 0.25); set(.rShoulder, pitch: 0.9 + punchR * 0.6, roll: 0.25)
            set(.lElbow, bend: 1.9 - punchL * 1.8); set(.rElbow, bend: 1.9 - punchR * 1.8)
            set(.lHip, pitch: 0.35); set(.rHip, pitch: -0.25); set(.lKnee, bend: 0.45); set(.rKnee, bend: 0.3)
            set(.chest, yaw: (punchL - punchR) * 0.35); set(.spine, pitch: 0.12); lift = -0.06
        case .turn, .idle:
            set(.hips, roll: sin(t * 0.7 + Double(i)) * 0.03); set(.head, yaw: sin(t * 0.4 + Double(i) * 2) * 0.25)
        }
        let ground = terrain.height(pos.x, pos.z)
        return BodyPose3D(x: pos.x, y: ground, z: pos.z, heading: heading, hipsLift: lift, joints: j, verb: verb)
    }

    /// Distance (m) from a point to the nearest character path or start mark — used to keep a clear corridor for the
    /// action and the camera, so scenery never blocks the performance.
    public func clearance(_ x: Double, _ z: Double) -> Double {
        var best = Double.infinity
        for i in recipe.characters.indices {
            let st = recipe.characters[i].start
            best = min(best, hypot(x - st.x, z - st.z))
            for s in segments(i) {
                let dx = s.to.x - s.from.x, dz = s.to.z - s.from.z, l2 = dx * dx + dz * dz
                let u = l2 < 1e-9 ? 0 : max(0, min(1, ((x - s.from.x) * dx + (z - s.from.z) * dz) / l2))
                best = min(best, hypot(x - (s.from.x + dx * u), z - (s.from.z + dz * u)))
            }
        }
        for e in recipe.effects where e.kind == .portal || e.kind == .fire { best = min(best, hypot(x - e.at.x, z - e.at.z) + 2) }
        return best
    }

    /// Footstep times for SFX: moments when each foot plants during walk/run segments.
    public func footsteps(_ i: Int, fps: Double = 60) -> [(time: Double, run: Bool)] {
        var out: [(Double, Bool)] = [], last = -1.0
        let n = Int(recipe.duration * fps)
        for f in 0..<n {
            let t = Double(f) / fps
            let (_, dist, verb, _, _) = root(i, t)
            guard verb == .walk || verb == .run else { continue }
            let stride = verb == .run ? 2.6 : 1.45
            let half = floor(dist / (stride / 2))
            if half != last { if last >= 0 { out.append((t, verb == .run)) }; last = half }
        }
        return out
    }
}
