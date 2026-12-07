import XCTest
@testable import JarvisCore

struct JSONWorldModel: LocalLanguageModel {
    let identifier = "test-json"
    let reply: String
    func complete(system: String, prompt: String, maxTokens: Int) async throws -> String { reply }
}

final class WorldTests: XCTestCase {
    func testPromptPlanning() {
        let r = WorldDirector.plan(prompt: "Two friends run through a burning forest at night as a portal opens")
        XCTAssertEqual(r.terrain, .forest); XCTAssertEqual(r.time, .night)
        XCTAssertEqual(r.characters.count, 2)
        XCTAssertTrue(r.effects.contains { $0.kind == .fire }); XCTAssertTrue(r.effects.contains { $0.kind == .portal })
        XCTAssertTrue(r.actions.contains { $0.verb == .run })
        XCTAssertGreaterThanOrEqual(r.camera.count, 3)
        let city = WorldDirector.plan(prompt: "A lone hero walks down a rainy city street")
        XCTAssertEqual(city.terrain, .city); XCTAssertEqual(city.weather, .rain); XCTAssertEqual(city.characters.count, 1)
    }

    func testScreenplaySceneAndModelPlanning() async {
        let scene = "EXT. SNOWY MOUNTAIN PASS - NIGHT\n\nNOVA and KAI walk through the blizzard.\n\nNOVA\nKeep moving.\n\nKAI\nI can't feel my hands.\n"
        let r = WorldDirector.plan(scene: scene)
        XCTAssertEqual(r.time, .night); XCTAssertEqual(r.characters.map(\.name), ["Nova", "Kai"]); XCTAssertEqual(r.weather, .snow)
        let json = #"Sure: {"terrain":"desert","time":"sunset","effects":[{"kind":"dust","at":{"x":0,"z":0}}],"actions":[{"character":0,"verb":"dance","start":0,"duration":5},{"character":9,"verb":"run","start":0,"duration":2}],"duration":500}"#
        let m = await WorldDirector.plan(prompt: "x", cast: [.init(name: "A", appearance: .from(name: "A"), start: .init(0, 0))], model: JSONWorldModel(reply: json))
        XCTAssertEqual(m.terrain, .desert); XCTAssertEqual(m.time, .sunset)
        XCTAssertEqual(m.actions.count, 1, "out-of-range character actions are dropped")
        XCTAssertEqual(m.duration, 120, "durations are clamped")
        XCTAssertTrue(m.notes[0].contains("test-json"))
        let bad = await WorldDirector.plan(prompt: "a forest", cast: [], model: JSONWorldModel(reply: "no json here"))
        XCTAssertEqual(bad.terrain, .forest)
    }

    func testChoreographyMovesFeetOnGroundAndPoses() {
        var r = WorldRecipe(title: "t", terrain: .hills, seed: 4)
        r.characters = [.init(name: "A", appearance: .from(name: "A"), start: .init(0, 6))]
        r.actions = [.init(character: 0, verb: .walk, to: .init(0, -6), start: 0, duration: 8), .init(character: 0, verb: .sit, start: 8, duration: 3)]
        r.duration = 11
        let c = Choreographer(recipe: r)
        let p0 = c.pose(0, at: 0.5), p1 = c.pose(0, at: 4)
        XCTAssertLessThan(p1.z, p0.z - 4, "walks toward -z")
        XCTAssertEqual(p1.y, c.terrain.height(p1.x, p1.z), accuracy: 1e-9)
        XCTAssertEqual(p1.heading, .pi, accuracy: 0.01)
        XCTAssertNotEqual(c.pose(0, at: 3).angle(.lHip).pitch, c.pose(0, at: 3.4).angle(.lHip).pitch)
        XCTAssertLessThan(c.pose(0, at: 9).hipsLift, -0.3, "sitting lowers the hips")
        let steps = c.footsteps(0)
        XCTAssertEqual(Double(steps.count), 12 / 0.725, accuracy: 3)   // 12 m / half-stride
    }

    func testSoundDesign() {
        var r = WorldDirector.plan(prompt: "Two soldiers walk across a desert when an explosion hits")
        r.duration = 8; r.sanitise()
        let a = SFXSynth.render(r)
        XCTAssertEqual(a.duration, 8, accuracy: 0.01)
        let start = Int(3 * Double(a.sampleRate))
        let before = a.samples[0..<start].map { abs($0) }.max()!, after = a.samples[start..<(start + a.sampleRate)].map { abs($0) }.max()!
        XCTAssertGreaterThan(after, before * 1.5, "explosion is louder than the bed")
        XCTAssertLessThanOrEqual(a.samples.map { abs($0) }.max()!, 1)
    }
}

final class MotionCaptureTests: XCTestCase {
    /// Person facing +z (left = +x). Arms raised sideways to horizontal, knees straight, then a deep squat.
    func frame(armsUp: Bool, squat: Bool, facing: Double = 0) -> [CaptureJoint: Vec3] {
        func rot(_ v: Vec3) -> Vec3 { Vec3(v.x * cos(facing) + v.z * sin(facing), v.y, -v.x * sin(facing) + v.z * cos(facing)) }
        let hipY = squat ? 0.55 : 0.95
        var f: [CaptureJoint: Vec3] = [.root: Vec3(0, hipY, 0), .neck: Vec3(0, hipY + 0.55, 0), .head: Vec3(0, hipY + 0.75, 0),
                                       .leftHip: Vec3(0.1, hipY, 0), .rightHip: Vec3(-0.1, hipY, 0),
                                       .leftAnkle: Vec3(0.1, 0.05, 0), .rightAnkle: Vec3(-0.1, 0.05, 0)]
        f[.leftKnee] = squat ? Vec3(0.1, 0.45, 0.35) : Vec3(0.1, 0.5, 0); f[.rightKnee] = squat ? Vec3(-0.1, 0.45, 0.35) : Vec3(-0.1, 0.5, 0)
        f[.leftShoulder] = Vec3(0.18, hipY + 0.5, 0); f[.rightShoulder] = Vec3(-0.18, hipY + 0.5, 0)
        f[.leftElbow] = armsUp ? Vec3(0.46, hipY + 0.5, 0) : Vec3(0.18, hipY + 0.22, 0); f[.rightElbow] = armsUp ? Vec3(-0.46, hipY + 0.5, 0) : Vec3(-0.18, hipY + 0.22, 0)
        f[.leftWrist] = armsUp ? Vec3(0.72, hipY + 0.5, 0) : Vec3(0.18, hipY - 0.04, 0); f[.rightWrist] = armsUp ? Vec3(-0.72, hipY + 0.5, 0) : Vec3(-0.18, hipY - 0.04, 0)
        return f.mapValues(rot)
    }

    func testRetargetIsCameraIndependent() throws {
        for facing in [0.0, 1.2, -2.5] {
            let clip = MocapClip(fps: 1, frames: [frame(armsUp: false, squat: false, facing: facing), frame(armsUp: true, squat: true, facing: facing)], source: "test")
            let stand = try XCTUnwrap(clip.pose(at: 0, legLength: 0.82)), up = try XCTUnwrap(clip.pose(at: 1, legLength: 0.82))
            XCTAssertEqual(stand.joints[.lShoulder]!.roll, 0, accuracy: 0.05)
            XCTAssertEqual(up.joints[.lShoulder]!.roll, .pi / 2, accuracy: 0.1, "left arm raised sideways (facing \(facing))")
            XCTAssertEqual(up.joints[.rShoulder]!.roll, .pi / 2, accuracy: 0.1)
            XCTAssertGreaterThan(up.joints[.lHip]!.pitch, 0.5, "thigh swings forward in a squat")
            XCTAssertGreaterThan(up.joints[.lKnee]!.bend, 1.0)
            XCTAssertLessThan(up.lift, -0.25)
            XCTAssertEqual(stand.lift, 0, accuracy: 0.01)
        }
    }
}

final class ClearanceTests: XCTestCase {
    func testClearanceFollowsCharacterPaths() {
        let r = WorldDirector.plan(prompt: "Two friends run through a forest")
        let c = Choreographer(recipe: r)
        let mid = c.pose(0, at: r.duration * 0.5)
        XCTAssertLessThan(c.clearance(mid.x, mid.z), 0.01, "points on the path have zero clearance")
        XCTAssertGreaterThan(c.clearance(mid.x + 20, mid.z), 15)
    }
}

final class AutoRigTests: XCTestCase {
    func testWeightsBindLimbsToTheRightBones() {
        let s = BindSkeleton.proportional(height: 1.8)
        let lElbow = s.joints[.lElbow]!, lWrist = s.wristL, lKnee = s.joints[.lKnee]!, rKnee = s.joints[.rKnee]!
        let samples = [lElbow + (lWrist - lElbow) * 0.5, Vec3(0, 1.38, 0.08), s.joints[.lKnee]! + Vec3(0, -0.2, 0), rKnee + Vec3(0, 0.15, 0), Vec3(0, 1.7, 0)]
        let (idx, w) = AutoRig.weights(vertices: samples, skeleton: s)
        func main(_ i: Int) -> Joint { BindSkeleton.order[idx[i][w[i].firstIndex(of: w[i].max()!)!]] }
        XCTAssertEqual(main(0), .lElbow); XCTAssertEqual(main(1), .chest); XCTAssertEqual(main(2), .lKnee)
        XCTAssertEqual(main(3), .rHip); XCTAssertEqual(main(4), .head)
        for ws in w { XCTAssertEqual(ws.reduce(0, +), 1, accuracy: 1e-9) }
        XCTAssertFalse(idx[2].contains { [.rHip, .rKnee, .rAnkle].contains(BindSkeleton.order[$0]) }, "left shin never binds to the right leg")
        _ = lKnee
    }

    func testNormalisationAndKeypointSkeleton() {
        let verts = [Vec3(10, 5, 3), Vec3(10.4, 6.9, 3.3), Vec3(9.6, 5.2, 2.9)]
        let n = AutoRig.normalisation(vertices: verts, targetHeight: 1.75)
        let top = verts[1] * n.scale + n.offset
        XCTAssertEqual(top.y, 1.75, accuracy: 1e-9); XCTAssertEqual((verts[0] * n.scale + n.offset).y, 0, accuracy: 1e-9)
        let s = BindSkeleton.fromKeypoints([.leftShoulder: (0.25, 1.45), .rightShoulder: (-0.25, 1.45), .leftHip: (0.1, 0.95), .rightHip: (-0.1, 0.95), .neck: (0, 1.5)],
                                           height: 1.8, depthAt: { _, _ in 0.02 })
        XCTAssertEqual(s.joints[.lShoulder]!.x, 0.25); XCTAssertEqual(s.joints[.hips]!.y, 0.986, accuracy: 0.01)
        XCTAssertEqual(s.joints[.neck]!.z, 0.02)
    }
}

final class BindPoseTests: XCTestCase {
    func testAPoseScanRetargetsToRestConvention() {
        let s = BindSkeleton.proportional(height: 1.8, armAngleDeg: 40)
        let frames = AutoRig.bindFrames(s)
        // Child offsets in bind-local space point along the rest direction (arms hang down at zero angles).
        let el = frames[.lElbow]!.localPosition
        XCTAssertEqual(el.x, 0, accuracy: 1e-9); XCTAssertEqual(el.z, 0, accuracy: 1e-9); XCTAssertLessThan(el.y, -0.2)
        let (idx, w) = AutoRig.weights(vertices: [s.wristL], skeleton: s)
        // At animation rest (all zero), the A-pose wrist swings down to hang below the shoulder.
        let rest = AutoRig.pose(frames, euler: [:])
        let wrist = AutoRig.skin(s.wristL, indices: idx[0], weights: w[0], frames: frames, posed: rest)
        let sh = s.joints[.lShoulder]!
        XCTAssertEqual(wrist.x, sh.x, accuracy: 0.03 * 1.8)
        XCTAssertEqual(wrist.y, sh.y - 0.32 * 1.8, accuracy: 0.03 * 1.8)
        // Raising the arm forward (shoulder pitch -90° in SceneKit = -pitch convention) moves the wrist in front (+z).
        let fwd = AutoRig.pose(frames, euler: [.lShoulder: Vec3(-.pi / 2, 0, 0)])
        let w2 = AutoRig.skin(s.wristL, indices: idx[0], weights: w[0], frames: frames, posed: fwd)
        XCTAssertGreaterThan(abs(w2.z - sh.z), 0.4)
        XCTAssertEqual(w2.y, sh.y, accuracy: 0.08)
    }

    func testQuatFromTo() {
        let q = Quat(from: Vec3(0, -1, 0), to: Vec3(1, 0, 0))
        let r = q.rotate(Vec3(0, -1, 0))
        XCTAssertEqual(r.x, 1, accuracy: 1e-9); XCTAssertEqual(r.y, 0, accuracy: 1e-9)
    }
}
