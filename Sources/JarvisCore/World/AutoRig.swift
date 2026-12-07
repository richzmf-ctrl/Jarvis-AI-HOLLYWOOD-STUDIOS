import Foundation

/// Auto-rigging for scanned people (Object Capture / photogrammetry USDZ): estimates a skeleton on the mesh and
/// computes smooth skin weights so the scan deforms with the same 15-joint rig as every J.A.R.V.I.S. 3D actor.
public struct BindSkeleton: Codable, Equatable, Sendable {
    /// Bind-pose joint positions in metres (feet at y = 0, facing +z, left at +x).
    public var joints: [Joint: Vec3]
    public var wristL: Vec3, wristR: Vec3, toeL: Vec3, toeR: Vec3, headTop: Vec3
    public var height: Double

    public static let parent: [Joint: Joint] = [.spine: .hips, .chest: .spine, .neck: .chest, .head: .neck, .lShoulder: .chest, .rShoulder: .chest,
                                                .lElbow: .lShoulder, .rElbow: .rShoulder, .lHip: .hips, .rHip: .hips, .lKnee: .lHip, .rKnee: .rHip,
                                                .lAnkle: .lKnee, .rAnkle: .rKnee]
    /// Order with parents before children.
    public static let order: [Joint] = [.hips, .spine, .chest, .neck, .head, .lShoulder, .lElbow, .rShoulder, .rElbow, .lHip, .lKnee, .lAnkle, .rHip, .rKnee, .rAnkle]

    /// The end point of the bone that starts at `j` (its child joint or extremity).
    public func boneEnd(_ j: Joint) -> Vec3 {
        switch j {
        case .hips: return joints[.spine]!
        case .spine: return joints[.chest]!
        case .chest: return joints[.neck]!
        case .neck: return joints[.head]!
        case .head: return headTop
        case .lShoulder: return joints[.lElbow]!
        case .rShoulder: return joints[.rElbow]!
        case .lElbow: return wristL + (wristL - joints[.lElbow]!) * 0.35   // include the hand
        case .rElbow: return wristR + (wristR - joints[.rElbow]!) * 0.35
        case .lHip: return joints[.lKnee]!
        case .rHip: return joints[.rKnee]!
        case .lKnee: return joints[.lAnkle]!
        case .rKnee: return joints[.rAnkle]!
        case .lAnkle: return toeL
        case .rAnkle: return toeR
        }
    }

    /// Rest direction of each bone in the animation convention (limbs hang down, spine points up, feet forward).
    public static func restDirection(_ j: Joint) -> Vec3 {
        switch j {
        case .hips, .spine, .chest, .neck, .head: return Vec3(0, 1, 0)
        case .lAnkle, .rAnkle: return Vec3(0, 0, 1)
        default: return Vec3(0, -1, 0)
        }
    }

    /// Skeleton from proportions of a standing human (fallback when body detection is unavailable), A- or T-pose.
    public static func proportional(height H: Double, centerX cx: Double = 0, centerZ cz: Double = 0, armAngleDeg: Double = 40) -> BindSkeleton {
        func v(_ x: Double, _ y: Double, _ z: Double = 0) -> Vec3 { Vec3(cx + x * H, y * H, cz + z * H) }
        let a = armAngleDeg * .pi / 180, upper = 0.17, lower = 0.15
        func arm(_ s: Double) -> (Vec3, Vec3, Vec3) {
            let sh = v(s * 0.13, 0.815), dir = Vec3(s * sin(a), -cos(a), 0)
            return (sh, sh + dir * (upper * H), sh + dir * ((upper + lower) * H))
        }
        let (ls, le, lw) = arm(1), (rs, re, rw) = arm(-1)
        return BindSkeleton(joints: [.hips: v(0, 0.53), .spine: v(0, 0.58), .chest: v(0, 0.70), .neck: v(0, 0.835), .head: v(0, 0.87),
                                     .lShoulder: ls, .lElbow: le, .rShoulder: rs, .rElbow: re,
                                     .lHip: v(0.055, 0.51), .lKnee: v(0.06, 0.285), .lAnkle: v(0.065, 0.045),
                                     .rHip: v(-0.055, 0.51), .rKnee: v(-0.06, 0.285), .rAnkle: v(-0.065, 0.045)],
                            wristL: lw, wristR: rw, toeL: v(0.07, 0.01, 0.09), toeR: v(-0.07, 0.01, 0.09), headTop: v(0, 1.0), height: H)
    }

    /// Skeleton from 2D body keypoints detected on an orthographic front render (x right = person's left? no — image
    /// x to the right is the person's RIGHT when they face the camera). `toWorld` maps image points to (x, y) metres;
    /// `depthAt` returns the mesh's mid-depth at a point. Missing points fall back to proportions.
    public static func fromKeypoints(_ k: [CaptureJoint: (x: Double, y: Double)], height H: Double, depthAt: (Double, Double) -> Double) -> BindSkeleton {
        var s = proportional(height: H)
        func p(_ j: CaptureJoint) -> Vec3? { k[j].map { Vec3($0.x, $0.y, depthAt($0.x, $0.y)) } }
        let map: [(CaptureJoint, Joint)] = [(.leftShoulder, .lShoulder), (.rightShoulder, .rShoulder), (.leftElbow, .lElbow), (.rightElbow, .rElbow),
                                            (.leftHip, .lHip), (.rightHip, .rHip), (.leftKnee, .lKnee), (.rightKnee, .rKnee), (.leftAnkle, .lAnkle), (.rightAnkle, .rAnkle)]
        for (c, j) in map { if let v = p(c) { s.joints[j] = v } }
        if let lw = p(.leftWrist) { s.wristL = lw }
        if let rw = p(.rightWrist) { s.wristR = rw }
        if let lh = s.joints[.lHip], let rh = s.joints[.rHip] {
            let mid = (lh + rh) * 0.5
            s.joints[.hips] = Vec3(mid.x, mid.y + 0.02 * H, mid.z)
            if let n = p(.neck) {
                s.joints[.neck] = n
                s.joints[.spine] = mid + (n - mid) * 0.15
                s.joints[.chest] = mid + (n - mid) * 0.55
                s.joints[.head] = n + Vec3(0, 0.035 * H, 0)
                s.headTop = Vec3(n.x, H, n.z)
            }
        }
        for (side, ank) in [(1.0, Joint.lAnkle), (-1.0, Joint.rAnkle)] {
            if let a = s.joints[ank] { let toe = Vec3(a.x + side * 0.005 * H, 0.01 * H, a.z + 0.09 * H); if side > 0 { s.toeL = toe } else { s.toeR = toe } }
        }
        return s
    }
}

public enum AutoRig {
    static func distanceToSegment(_ p: Vec3, _ a: Vec3, _ b: Vec3) -> Double {
        let ab = b - a, l2 = ab.dot(ab)
        let t = l2 < 1e-12 ? 0 : max(0, min(1, (p - a).dot(ab) / l2))
        return (p - (a + ab * t)).length
    }

    /// Per-vertex skin weights: up to 4 bones, inverse-distance^4 to bone segments, with side gating so arm/leg
    /// vertices never bind to the opposite limb. Returns (bone indices into `BindSkeleton.order`, weights).
    public static func weights(vertices: [Vec3], skeleton s: BindSkeleton) -> (indices: [[Int]], weights: [[Double]]) {
        let bones = BindSkeleton.order
        let segs = bones.map { (s.joints[$0]!, s.boneEnd($0)) }
        let midX = s.joints[.hips]!.x
        var idx: [[Int]] = [], wts: [[Double]] = []
        idx.reserveCapacity(vertices.count); wts.reserveCapacity(vertices.count)
        for v in vertices {
            var cand: [(Int, Double)] = []
            for (bi, b) in bones.enumerated() {
                // Side gating: left-limb bones only for vertices on the left of the midline (with a small overlap), etc.
                let left: Set<Joint> = [.lShoulder, .lElbow, .lHip, .lKnee, .lAnkle], right: Set<Joint> = [.rShoulder, .rElbow, .rHip, .rKnee, .rAnkle]
                if left.contains(b) && v.x < midX - 0.02 * s.height { continue }
                if right.contains(b) && v.x > midX + 0.02 * s.height { continue }
                let d = max(0.004 * s.height, distanceToSegment(v, segs[bi].0, segs[bi].1))
                cand.append((bi, d))
            }
            cand.sort { $0.1 < $1.1 }
            let top = cand.prefix(4)
            let raw = top.map { 1 / pow($0.1, 4) }
            let sum = raw.reduce(0, +)
            var w = raw.map { $0 / sum }
            // Prune tiny influences for clean deformation, renormalise.
            w = w.map { $0 < 0.02 ? 0 : $0 }; let s2 = w.reduce(0, +); w = w.map { $0 / s2 }
            idx.append(top.map(\.0)); wts.append(w)
        }
        return (idx, wts)
    }

    /// Normalises a scan: feet on the ground, centred, scaled to the given height (metres). Returns the transform
    /// (scale, translation) to apply to the original vertices.
    public static func normalisation(vertices: [Vec3], targetHeight: Double) -> (scale: Double, offset: Vec3) {
        guard let first = vertices.first else { return (1, Vec3(0, 0, 0)) }
        var lo = first, hi = first
        for v in vertices { lo = Vec3(min(lo.x, v.x), min(lo.y, v.y), min(lo.z, v.z)); hi = Vec3(max(hi.x, v.x), max(hi.y, v.y), max(hi.z, v.z)) }
        let k = targetHeight / max(1e-6, hi.y - lo.y)
        return (k, Vec3(-(lo.x + hi.x) / 2 * k, -lo.y * k, -(lo.z + hi.z) / 2 * k))
    }
}

/// Minimal unit quaternion (w, x, y, z) for rig maths that must run on every platform.
public struct Quat: Codable, Equatable, Sendable {
    public var w: Double, x: Double, y: Double, z: Double
    public init(w: Double, x: Double, y: Double, z: Double) { self.w = w; self.x = x; self.y = y; self.z = z }
    public static let identity = Quat(w: 1, x: 0, y: 0, z: 0)
    public init(axis: Vec3, angle: Double) {
        let a = axis.normalized, s = sin(angle / 2)
        self.init(w: cos(angle / 2), x: a.x * s, y: a.y * s, z: a.z * s)
    }
    /// Shortest rotation taking unit direction `a` to unit direction `b`.
    public init(from a: Vec3, to b: Vec3) {
        let u = a.normalized, v = b.normalized, d = max(-1, min(1, u.dot(v)))
        if d > 1 - 1e-9 { self = .identity; return }
        if d < -1 + 1e-9 {
            let ortho = abs(u.x) < 0.9 ? Vec3(1, 0, 0) : Vec3(0, 1, 0)
            self.init(axis: u.cross(ortho), angle: .pi); return
        }
        self.init(axis: u.cross(v), angle: acos(d))
    }
    /// SceneKit eulerAngles (pitch x, yaw y, roll z), applied roll first, then yaw, then pitch: R = Rx · Ry · Rz.
    public init(sceneKitEuler e: Vec3) {
        self = Quat(axis: Vec3(1, 0, 0), angle: e.x) * Quat(axis: Vec3(0, 1, 0), angle: e.y) * Quat(axis: Vec3(0, 0, 1), angle: e.z)
    }
    public static func * (a: Quat, b: Quat) -> Quat {
        Quat(w: a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
             x: a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
             y: a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
             z: a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w)
    }
    public var inverse: Quat { Quat(w: w, x: -x, y: -y, z: -z) }
    public func rotate(_ v: Vec3) -> Vec3 {
        let q = self * Quat(w: 0, x: v.x, y: v.y, z: v.z) * inverse
        return Vec3(q.x, q.y, q.z)
    }
}

/// Bind pose for a skinned scan: each joint's world rotation maps the animation rest direction of its bone onto the
/// scan's actual bone direction, so the standard J.A.R.V.I.S. joint angles (limbs hang down at zero) retarget the scan.
public struct BindFrame: Equatable, Sendable {
    public var worldPosition: Vec3, worldRotation: Quat
    /// Transform relative to the parent joint (the root for hips).
    public var localPosition: Vec3, localRotation: Quat
}

extension AutoRig {
    public static func bindFrames(_ s: BindSkeleton) -> [Joint: BindFrame] {
        var out: [Joint: BindFrame] = [:]
        let trunk: Set<Joint> = [.hips, .spine, .chest, .neck, .head]
        for j in BindSkeleton.order {
            let p = s.joints[j]!
            let rot = trunk.contains(j) ? Quat.identity : Quat(from: BindSkeleton.restDirection(j), to: s.boneEnd(j) - p)
            if let par = BindSkeleton.parent[j], let pf = out[par] {
                let inv = pf.worldRotation.inverse
                out[j] = BindFrame(worldPosition: p, worldRotation: rot, localPosition: inv.rotate(p - pf.worldPosition), localRotation: inv * rot)
            } else {
                out[j] = BindFrame(worldPosition: p, worldRotation: rot, localPosition: p, localRotation: rot)
            }
        }
        return out
    }

    /// Forward kinematics: world (position, rotation) of each joint for local Euler angles (SceneKit convention),
    /// keeping bind local positions. `hipsPosition` overrides the hips' local position (the animation sets it).
    public static func pose(_ frames: [Joint: BindFrame], euler: [Joint: Vec3], hipsPosition: Vec3? = nil) -> [Joint: (p: Vec3, r: Quat)] {
        var out: [Joint: (p: Vec3, r: Quat)] = [:]
        for j in BindSkeleton.order {
            let f = frames[j]!, local = Quat(sceneKitEuler: euler[j] ?? Vec3(0, 0, 0))
            if let par = BindSkeleton.parent[j], let pw = out[par] {
                out[j] = (pw.p + pw.r.rotate(f.localPosition), pw.r * local)
            } else {
                out[j] = (hipsPosition ?? f.localPosition, local)
            }
        }
        return out
    }

    /// Linear-blend skinning of one bind-pose vertex.
    public static func skin(_ v: Vec3, indices: [Int], weights: [Double], frames: [Joint: BindFrame], posed: [Joint: (p: Vec3, r: Quat)]) -> Vec3 {
        var acc = Vec3(0, 0, 0)
        for (i, w) in zip(indices, weights) where w > 0 {
            let j = BindSkeleton.order[i], f = frames[j]!, q = posed[j]!
            let local = f.worldRotation.inverse.rotate(v - f.worldPosition)
            acc = acc + (q.p + q.r.rotate(local)) * w
        }
        return acc
    }
}
