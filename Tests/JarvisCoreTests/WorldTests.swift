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
