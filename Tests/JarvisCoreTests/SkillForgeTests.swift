import XCTest
@testable import JarvisCore

final class SkillForgeTests: XCTestCase {
    func makeForge() throws -> (ProjectStore, SkillForge) {
        let store = try ProjectStore(); let forge = SkillForge(store: store)
        try BuiltinTools.register(in: forge)
        return (store, forge)
    }

    func testBuiltinSkillsPassTheirValidationTests() throws {
        let (_, forge) = try makeForge()
        for skill in try forge.library() {
            let report = try forge.test(skill)
            XCTAssertTrue(report.passed, "\(skill.skillID): \(report.results)")
        }
    }

    /// End-to-end Skill Forge workflow: request → gap → design → test → approval → register → resume task.
    func testForgeSynthesisesTestsApprovesAndRunsNewCapability() throws {
        let (_, forge) = try makeForge()
        // 1–5: the request needs subtitles from a screenplay; no installed skill provides it.
        let before = try forge.analyse(requiredCapabilities: ["subtitles.fromScript", "script.breakdown"])
        XCTAssertEqual(before.missing, ["subtitles.fromScript"])
        XCTAssertNotNil(before.available["script.breakdown"])
        // 6–7: design a workflow by chaining installed tools.
        let proposal = try forge.propose(capability: "subtitles.fromScript", inputs: ["script": "fountainText"], output: (name: "srt", type: "srtText"))
        XCTAssertEqual(proposal.status, .draft)
        guard case .workflow(let wf) = proposal.implementation else { return XCTFail("expected workflow") }
        XCTAssertEqual(wf.steps.map { $0.tool }, ["script.parse", "text.extractDialogue", "subtitle.srtFromDialogue"])
        XCTAssertEqual(proposal.validationTests.count, 1, "auto-generated from fixtures")
        try forge.put(proposal)
        // Approval before testing is refused.
        XCTAssertThrowsError(try forge.approve(skillID: proposal.skillID, version: proposal.version))
        // 8: test.
        let report = try forge.test(proposal)
        XCTAssertTrue(report.passed, "\(report.results)")
        XCTAssertEqual(try forge.versions(proposal.skillID).last?.status, .validated)
        // 9–10: owner approval activates and registers it.
        try forge.approve(skillID: proposal.skillID, version: proposal.version)
        XCTAssertTrue(try forge.analyse(requiredCapabilities: ["subtitles.fromScript"]).canProceed)
        // 11: resume the original task.
        let script = String(decoding: Fixtures.data("screenplay.fountain"), as: UTF8.self)
        let out = try forge.execute(capability: "subtitles.fromScript", inputs: ["script": .string(script)])
        let srt = try XCTUnwrap(out["srt"]?.string)
        XCTAssertTrue(srt.hasPrefix("1\n00:00:00,000 --> "))
        XCTAssertTrue(srt.contains("You're in my lane."))
        let perf = try forge.performance(skillID: proposal.skillID, version: proposal.version)
        XCTAssertEqual(perf.runs, 2); XCTAssertEqual(perf.successes, 2)
    }

    func testVersioningAndRollback() throws {
        let (_, forge) = try makeForge()
        let v1 = try forge.propose(capability: "dialogue.srt", inputs: ["script": "fountainText"], output: (name: "srt", type: "srtText"))
        try forge.put(v1); _ = try forge.test(v1); try forge.approve(skillID: v1.skillID, version: v1.version)
        let v2 = try forge.propose(capability: "dialogue.srt", inputs: ["script": "fountainText"], output: (name: "srt", type: "srtText"))
        XCTAssertEqual(v1.version, "1.0.0"); XCTAssertEqual(v2.version, "1.1.0")
        try forge.put(v2); _ = try forge.test(v2); try forge.approve(skillID: v2.skillID, version: v2.version)
        XCTAssertEqual(try forge.active(v1.skillID)?.version, "1.1.0")
        XCTAssertEqual(try forge.versions(v1.skillID).first?.status, .superseded)
        let restored = try forge.rollback(skillID: v1.skillID)
        XCTAssertEqual(restored.version, "1.0.0")
        XCTAssertEqual(try forge.active(v1.skillID)?.version, "1.0.0")
        XCTAssertEqual(try forge.versions(v1.skillID).last?.status, .rolledBack)
    }

    func testImpossibleCapabilityBecomesSignedBuildProposalAndCannotActivate() throws {
        let (_, forge) = try makeForge()
        let p = try forge.propose(capability: "actor.render", inputs: ["shot": "shotPlan"], output: (name: "video", type: "renderedVideo"))
        XCTAssertEqual(p.status, .requiresSignedBuild)
        guard case .sourceProposal(let src) = p.implementation else { return XCTFail() }
        XCTAssertTrue(src.contains("NOT compiled, NOT active"))
        try forge.put(p)
        XCTAssertFalse(try forge.test(p).passed)
        XCTAssertThrowsError(try forge.approve(skillID: p.skillID, version: p.version))
        XCTAssertFalse(try forge.analyse(requiredCapabilities: ["actor.render"]).canProceed)
    }

    func testSkillWithoutTestsCannotBeValidated() throws {
        let (_, forge) = try makeForge()
        var p = try forge.propose(capability: "x.dialogue", inputs: ["s": "screenplay"], output: (name: "l", type: "dialogueLines"))
        p.validationTests = []
        try forge.put(p)
        XCTAssertFalse(try forge.test(p).passed)
        XCTAssertEqual(try forge.versions(p.skillID).last?.status, .failedValidation)
    }
}
