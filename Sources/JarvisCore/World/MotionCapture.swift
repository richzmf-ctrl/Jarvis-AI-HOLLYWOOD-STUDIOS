import Foundation

/// Captured full-body motion (e.g. Vision 3D body pose from a video of the owner) and retargeting onto the
/// J.A.R.V.I.S. 3D rig. Body frame is derived per frame from the hips, so camera angle and axis conventions cancel out.
public struct Vec3: Codable, Equatable, Sendable {
    public var x: Double, y: Double, z: Double
    public init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
    public static func - (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x - b.x, a.y - b.y, a.z - b.z) }
    public static func + (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x + b.x, a.y + b.y, a.z + b.z) }
    public static func * (a: Vec3, k: Double) -> Vec3 { Vec3(a.x * k, a.y * k, a.z * k) }
    public func dot(_ b: Vec3) -> Double { x * b.x + y * b.y + z * b.z }
    public func cross(_ b: Vec3) -> Vec3 { Vec3(y * b.z - z * b.y, z * b.x - x * b.z, x * b.y - y * b.x) }
    public var length: Double { sqrt(dot(self)) }
    public var normalized: Vec3 { let l = max(1e-9, length); return Vec3(x / l, y / l, z / l) }
}

public enum CaptureJoint: String, Codable, CaseIterable, Sendable {
    case root, spine, neck, head, leftShoulder, leftElbow, leftWrist, rightShoulder, rightElbow, rightWrist,
         leftHip, leftKnee, leftAnkle, rightHip, rightKnee, rightAnkle
}

public struct MocapClip: Codable, Equatable, Sendable {
    public var fps: Double
    public var frames: [[CaptureJoint: Vec3]]
    public var source: String
    public init(fps: Double, frames: [[CaptureJoint: Vec3]], source: String) { self.fps = fps; self.frames = frames; self.source = source }
    public var duration: Double { Double(frames.count) / max(1, fps) }

    func frame(at t: Double) -> [CaptureJoint: Vec3]? {
        guard !frames.isEmpty else { return nil }
        let f = t * fps, i = min(frames.count - 1, max(0, Int(f))), j = min(frames.count - 1, i + 1), u = min(1, max(0, f - Double(i)))
        var out: [CaptureJoint: Vec3] = [:]
        for (k, a) in frames[i] { let b = frames[j][k] ?? a; out[k] = a + (b - a) * u }
        return out
    }

    /// Standing hip height (max over the clip) for computing crouch/sit lift.
    var standingHipHeight: Double {
        frames.compactMap { f -> Double? in
            guard let r = f[.root], let la = f[.leftAnkle], let ra = f[.rightAnkle] else { return nil }
            return r.y - min(la.y, ra.y)
        }.max() ?? 1
    }

    /// Joint angles for the rig at time t (looping), plus hips lift scaled to a leg of `legLength` metres.
    public func pose(at t: Double, legLength: Double) -> (joints: [Joint: JointAngles], lift: Double)? {
        guard let f = frame(at: t.truncatingRemainder(dividingBy: max(0.01, duration))),
              let lh = f[.leftHip], let rh = f[.rightHip], let root = f[.root] else { return nil }
        let up = Vec3(0, 1, 0)
        let L = (lh - rh).normalized
        let F = L.cross(up).normalized
        let Lh = up.cross(F).normalized      // re-orthogonalised "left"
        func body(_ d: Vec3) -> Vec3 { Vec3(d.dot(Lh), d.dot(up), d.dot(F)) }
        var j: [Joint: JointAngles] = [:]
        func limb(_ a: CaptureJoint, _ b: CaptureJoint, _ c: CaptureJoint, upper: Joint, lower: Joint, outward: Double, lowerFlexForward: Bool) {
            guard let pa = f[a], let pb = f[b], let pc = f[c] else { return }
            let d1 = body(pb - pa).normalized, d2 = body(pc - pb).normalized
            var u = JointAngles()
            u.pitch = atan2(d1.z, max(0.05, -d1.y) + abs(d1.x) * 0.0)
            if -d1.y < 0 { u.pitch = atan2(d1.z, -d1.y) }
            u.roll = atan2(outward * d1.x, sqrt(d1.y * d1.y + d1.z * d1.z))
            if -d1.y < 0 && abs(d1.x) > abs(d1.z) { u.roll = atan2(outward * d1.x, -d1.y) }   // arm raised overhead sideways
            var l = JointAngles()
            l.bend = acos(max(-1, min(1, d1.dot(d2))))
            if !lowerFlexForward { l.bend = abs(l.bend) }
            j[upper] = u; j[lower] = l
        }
        limb(.leftShoulder, .leftElbow, .leftWrist, upper: .lShoulder, lower: .lElbow, outward: 1, lowerFlexForward: true)
        limb(.rightShoulder, .rightElbow, .rightWrist, upper: .rShoulder, lower: .rElbow, outward: -1, lowerFlexForward: true)
        limb(.leftHip, .leftKnee, .leftAnkle, upper: .lHip, lower: .lKnee, outward: 1, lowerFlexForward: false)
        limb(.rightHip, .rightKnee, .rightAnkle, upper: .rHip, lower: .rKnee, outward: -1, lowerFlexForward: false)
        if let neck = f[.neck] {
            let t = body(neck - root).normalized
            var s = JointAngles(); s.pitch = atan2(t.z, t.y); s.roll = atan2(-t.x, t.y); j[.spine] = s
            if let head = f[.head] { let h = body(head - neck).normalized; var a = JointAngles(); a.pitch = atan2(h.z, h.y) - s.pitch; a.roll = atan2(-h.x, h.y) - s.roll; j[.head] = a }
        }
        var lift = 0.0
        if let la = f[.leftAnkle], let ra = f[.rightAnkle] {
            let now = root.y - min(la.y, ra.y), stand = standingHipHeight
            lift = (now - stand) / max(0.3, stand) * legLength
        }
        return (j, lift)
    }
}

public extension Choreographer {
    /// Pose with optional captured motion: the capture drives the whole body in place; while the scene plan moves the
    /// character along a path (walk/run) the legs stay procedural so the feet don't slide.
    func pose(_ i: Int, at t: Double, mocap: MocapClip?, legLength: Double = 0.82) -> BodyPose3D {
        var p = pose(i, at: t)
        guard let clip = mocap, let m = clip.pose(at: t, legLength: legLength) else { return p }
        let moving = p.verb == .walk || p.verb == .run
        for (k, v) in m.joints where !(moving && [.lHip, .rHip, .lKnee, .rKnee, .lAnkle, .rAnkle].contains(k)) { p.joints[k] = v }
        if !moving { p.hipsLift = m.lift }
        return p
    }
}
