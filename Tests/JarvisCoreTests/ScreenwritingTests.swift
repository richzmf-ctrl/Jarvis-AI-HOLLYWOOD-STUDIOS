import XCTest
@testable import JarvisCore

/// Deterministic stand-in model: writes unique scenes so the orchestration (chapters, memory, extension,
/// validation, export) can be tested. It tests the pipeline, not writing quality.
struct SceneWritingFakeModel: LocalLanguageModel {
    let identifier = "test-fake"
    func complete(system: String, prompt: String, maxTokens: Int) async throws -> String {
        var rng = SplitMix64(seed: UInt64(truncatingIfNeeded: prompt.utf8.reduce(5381) { ($0 &* 33) &+ Int($1) }))
        let vocab = ["harbor", "lantern", "signal", "winter", "promise", "engine", "orchard", "ticket", "violin", "garage", "comet", "ledger", "bridge", "mirror",
                     "rooftop", "station", "anchor", "festival", "rumor", "compass", "silver", "midnight", "garden", "letter", "storm", "river", "camera", "secret"]
        func sentence(_ n: Int) -> String { (0..<n).map { _ in rng.pick(vocab) }.joined(separator: " ").capitalized + "." }
        if prompt.hasPrefix("Write a numbered") { return (1...12).map { "\($0). " + sentence(8) }.joined(separator: "\n") }
        let scenes = prompt.contains("pages short") ? 4 : 8
        var out = ""
        for s in 0..<scenes {
            out += "\(s % 2 == 0 ? "INT." : "EXT.") \(rng.pick(vocab).uppercased()) \(rng.pick(vocab).uppercased()) - \(s % 3 == 0 ? "NIGHT" : "DAY")\n\n"
            out += sentence(18) + " " + sentence(10) + "\n\n" + sentence(16) + "\n\n"
            for k in 0..<10 { out += (k % 2 == 0 ? "NOVA" : "KAI") + "\n" + sentence(11) + "\n\n" }
        }
        if prompt.contains("End the screenplay") { out += "FADE OUT.\n\n> THE END <\n" }
        return out
    }
}

final class ScreenwritingTests: XCTestCase {
    func testValidatorRejectsPaddedAndIncompleteScripts() {
        let scene = "INT. ROOM - DAY\n\nNova waits by the window.\n\nNOVA\nWe should go now before the storm arrives.\n\n"
        let padded = "# ACT ONE\n\n" + String(repeating: scene, count: 200)
        let v = ScreenplayValidator.validate(padded, length: .feature)
        XCTAssertFalse(v.passed)
        XCTAssertTrue(v.issues.contains { $0.check == "Padding" || $0.check == "Repetition" })
        XCTAssertTrue(v.issues.contains { $0.check == "Acts" })
        XCTAssertTrue(v.issues.contains { $0.check == "Ending" })
        XCTAssertLessThan(v.effectivePages, 2, "repeated scenes must not count toward runtime")
        XCTAssertTrue(ScreenplayValidator.validate(scene + "TODO: write climax\n", length: .short).issues.contains { $0.check == "Placeholder" })
    }

    func testFeatureGeneratorWritesValidatedFeatureLengthScript() throws {
        let store = try ProjectStore()
        let q = JobQueue(store: store)
        let brief = ScreenplayBrief(title: "Lantern Season", logline: "Two rivals restore a harbor festival", genre: "Romantic drama", length: .feature,
                                    characters: ["NOVA — festival organiser", "KAI — engineer"])
        let gen = FeatureScreenplayGenerator(store: store, model: SceneWritingFakeModel())
        q.register(kind: FeatureScreenplayGenerator.jobKind) { _ in gen.steps(projectID: "p1", brief: brief) }
        let job = try q.enqueue(projectID: "p1", kind: FeatureScreenplayGenerator.jobKind, title: "Write")
        let done = try q.run(job.id)
        XCTAssertEqual(done.state, .completed, done.error ?? done.needsUser ?? "")
        let doc = try XCTUnwrap(try store.all(ProductionDocument.self, projectID: "p1").first { $0.docType == "screenplay" })
        let v = ScreenplayValidator.validate(doc.body, length: .feature)
        XCTAssertTrue(v.passed, v.report)
        XCTAssertGreaterThanOrEqual(v.estimatedMinutes, 85.5)
        XCTAssertTrue(doc.body.contains("#1#"))
        XCTAssertGreaterThan(try ProductionMemory(store: store).recall("harbor festival", projectID: "p1").count, 0)
        // Exports
        let pdf = ScreenplayExporter.pdf(doc.body)
        XCTAssertTrue(String(decoding: pdf.prefix(8), as: UTF8.self).hasPrefix("%PDF-1.4"))
        XCTAssertTrue(String(decoding: pdf.suffix(6), as: UTF8.self).contains("%%EOF"))
        let pageCount = String(decoding: pdf, as: UTF8.self).components(separatedBy: "/Type /Page ").count - 1
        XCTAssertGreaterThan(pageCount, 80)
        let json = try JSONSerialization.jsonObject(with: try ScreenplayExporter.json(doc.body)) as? [String: Any]
        XCTAssertGreaterThan((json?["scenes"] as? [Any])?.count ?? 0, 90)
        XCTAssertFalse(ScreenplayExporter.plainText(doc.body).isEmpty)
    }

    func testMemoryRecallRanksRelevantItems() throws {
        let store = try ProjectStore(); let m = ProductionMemory(store: store)
        try m.remember("Kai lost his father's compass on the bridge", kind: .fact, projectID: "p")
        try m.remember("The festival budget is approved", kind: .decision, projectID: "p")
        try m.remember("Owner prefers warm colour grades", kind: .preference, projectID: nil)
        XCTAssertEqual(try m.recall("where is the compass", projectID: "p").first?.text, "Kai lost his father's compass on the bridge")
        XCTAssertEqual(try m.recall("colour grade", projectID: "p").first?.kind, .preference)
    }
}

final class StoryScanPhotoVoiceTests: XCTestCase {
    func testSubtitlesAndShotDetection() throws {
        let srt = "1\n00:00:01,000 --> 00:00:03,000\nNOVA: Are you coming?\n\n2\n00:00:04,000 --> 00:00:06,500\n<v Kai>Give me a minute.\n\n3\n00:00:12,000 --> 00:00:14,000\nNOVA: Fine.\n"
        let cues = StoryScan.parseSubtitles(srt)
        XCTAssertEqual(cues.map(\.speaker), ["NOVA", "Kai", "NOVA"])
        XCTAssertEqual(cues[1].text, "Give me a minute.")
        // Synthetic local video: red for 10 s, then blue.
        let report = try StoryScan.analyse(projectID: "p", title: "Test", localVideo: URL(fileURLWithPath: "/x.mov"), duration: 20, subtitles: srt,
                                           sampleFrames: { _, times in times.map { t in (t, RGBAImage(width: 32, height: 18, fill: t < 10 ? (0.9, 0.1, 0.1, 1) : (0.1, 0.1, 0.9, 1))) } })
        XCTAssertEqual(report.shots.count, 2)
        XCTAssertEqual(report.shots[1].start, 10, accuracy: 1.01)
        XCTAssertEqual(report.locationCount, 2)
        XCTAssertEqual(report.characters["NOVA"], 2)
        let linkOnly = try StoryScan.analyse(projectID: "p", title: "Clip", link: "https://youtu.be/abc")
        XCTAssertTrue(linkOnly.coverage.statement.contains("NOT watched"))
        XCTAssertEqual(linkOnly.sourceKind, .linkOnly)
        XCTAssertTrue(StoryScan.isStreamingLink("https://www.youtube.com/watch?v=1"))
    }

    func testPhotoInstructionAndRender() throws {
        let i = PhotoInstruction.parse("Three friends waving and smiling at the pool, me in the middle")
        XCTAssertEqual(i.count, 3); XCTAssertEqual(i.pose, .wave); XCTAssertEqual(i.emotion, .happy); XCTAssertEqual(i.set, .poolDeck); XCTAssertEqual(i.ownerPlacement, 0.5)
        XCTAssertFalse(PhotoInstruction.parse("photo proof that I really met them").warnings.isEmpty)
        let cast = [PhotoCastMember(appearance: .from(name: "Zachary", hair: "brown short", wardrobe: ["navy jacket"]), isOwner: true)]
        let (img, _) = try PhotoComposer.render(mode: .b, instruction: "two people at the pool, happy", cast: cast, width: 320, height: 200)
        XCTAssertEqual(img.width, 320)
        XCTAssertThrowsError(try PhotoComposer.render(mode: .b, instruction: "x", cast: cast, realPeopleMentioned: ["Some Celebrity"]))
        XCTAssertThrowsError(try PhotoComposer.render(mode: .a, instruction: "x", cast: cast))
        let rec = PhotoComposer.record(projectID: "p", mode: .b, instruction: "x", assetID: nil, width: 1, height: 1, people: [])
        XCTAssertTrue(rec.synthetic); XCTAssertFalse(rec.depictsRealEvent)
    }

    func testVoiceLabelsAreHonest() {
        let tts = VoiceProfile(projectID: "p", characterName: "Kai", engine: .systemTTS, pronunciations: ["Zachary": "ZAK-uh-ree"])
        XCTAssertTrue(tts.label.contains("not a clone"))
        XCTAssertFalse(VoiceProfile(projectID: "p", characterName: "X", engine: .companionClone).usable)
        let ssml = VoiceDirection.ssml("Hi Zachary", profile: tts, emotion: .sad, delivery: .whisper)
        XCTAssertTrue(ssml.contains("ZAK-uh-ree")); XCTAssertTrue(ssml.contains("x-soft"))
        XCTAssertLessThan(VoiceDirection.prosody(emotion: .sad, delivery: .normal).rate, 1)
    }
}
