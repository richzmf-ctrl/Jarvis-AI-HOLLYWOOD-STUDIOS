import XCTest
import SwiftData
@testable import ZMFStudios

final class CareerTests: XCTestCase {
    func testCastingWithoutPerformingEarnsNothing() {
        let a = CareerEngine.computeAward(activity: .sceneCompleted, category: .dramaticConfrontation, performed: false, approved: true, screenSeconds: 60)
        XCTAssertEqual(a.careerXP, 0)
        XCTAssertTrue(a.skillDeltas.isEmpty)
        let b = CareerEngine.computeAward(activity: .sceneCompleted, category: .dramaticConfrontation, performed: true, approved: false, screenSeconds: 60)
        XCTAssertEqual(b.careerXP, 0)
    }

    func testRelevantSkillsImprove() {
        let drama = CareerEngine.computeAward(activity: .sceneCompleted, category: .dramaticConfrontation, performed: true, approved: true, screenSeconds: 60)
        XCTAssertNotNil(drama.skillDeltas["drama"]); XCTAssertNotNil(drama.skillDeltas["emotional"]); XCTAssertNotNil(drama.skillDeltas["dialogue"])
        XCTAssertNil(drama.skillDeltas["movement"])
        let swim = CareerEngine.computeAward(activity: .sceneCompleted, category: .sportsCompetition, performed: true, approved: true, screenSeconds: 60)
        XCTAssertNotNil(swim.skillDeltas["movement"]); XCTAssertNotNil(swim.skillDeltas["action"]); XCTAssertNotNil(swim.skillDeltas["presence"])
        let romance = CareerEngine.computeAward(activity: .sceneCompleted, category: .romanticDialogue, performed: true, approved: true, screenSeconds: 60)
        XCTAssertNotNil(romance.skillDeltas["chemistry"]); XCTAssertNotNil(romance.skillDeltas["romantic"]); XCTAssertNotNil(romance.skillDeltas["vocal"])
    }

    func testRanksAndLevels() {
        XCTAssertEqual(CareerMath.level(forXP: 0), 1)
        XCTAssertEqual(ActorRank.rank(forLevel: 1), .newcomer)
        XCTAssertEqual(ActorRank.rank(forLevel: 45), .leading)
        XCTAssertEqual(ActorRank.rank(forLevel: 100), .hallOfFame)
        XCTAssertEqual(CareerMath.level(forXP: CareerMath.xpRequired(forLevel: 10)), 10)
        XCTAssertEqual(CareerMath.level(forXP: 10_000_000), 100)
        XCTAssertEqual(StudioRank.rank(forLevel: 1), .creator)
        XCTAssertEqual(SkillDefinition.catalogue.count, 15)
        XCTAssertEqual(Set(SkillDefinition.catalogue.map(\.id)).count, 15)
    }

    func testSceneClassifier() {
        XCTAssertEqual(SceneCategory.classify("They dive off the starting block into the pool"), .sportsCompetition)
        XCTAssertEqual(SceneCategory.classify("She confronts him and slams the door"), .dramaticConfrontation)
    }
}

@MainActor
final class PersistenceTests: XCTestCase {
    func testActorPersistsAcrossContainerRestart() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("zmf-\(UUID().uuidString).store")
        let schema = Schema(versionedSchema: SchemaV1.self)
        do {
            let c = try ModelContainer(for: schema, migrationPlan: ZMFMigrationPlan.self, configurations: [ModelConfiguration(schema: schema, url: url)])
            let a = DigitalActor(fullName: "Test Actor")
            a.skillXP = ["drama": 120]
            c.mainContext.insert(a)
            let v = VoiceSample(category: .happy, fileName: "Audio/x.caf")
            v.actor = a
            c.mainContext.insert(v)
            try c.mainContext.save()
        }
        let c2 = try ModelContainer(for: schema, migrationPlan: ZMFMigrationPlan.self, configurations: [ModelConfiguration(schema: schema, url: url)])
        let actors = try c2.mainContext.fetch(FetchDescriptor<DigitalActor>())
        XCTAssertEqual(actors.count, 1)
        XCTAssertEqual(actors.first?.fullName, "Test Actor")
        XCTAssertEqual(actors.first?.skillXP["drama"], 120)
        XCTAssertEqual(actors.first?.voiceSamples.count, 1)
    }

    func testQualityStaysSeparateFromXP() throws {
        let c = PersistenceController.makeContainer(inMemory: true)
        let ctx = c.mainContext
        let actor = DigitalActor(fullName: "Q")
        ctx.insert(actor)
        let take = Take(number: 1, mediaFile: "Video/a.mov", kind: .importedFootage)
        var q = QualityReport(); q.sharpness = 0.4; q.exposure = 0.5
        take.quality = q
        ctx.insert(take)
        let before = take.quality?.overall
        for _ in 0..<20 {
            CareerEngine.grant(to: actor, activity: .productionCompleted, category: .dramaticConfrontation, approved: true, screenSeconds: 120, productionTitle: "T", context: ctx, studio: nil)
        }
        XCTAssertGreaterThan(actor.careerXP, 0)
        XCTAssertEqual(take.quality?.overall, before, "Measured quality must not change when XP is earned")
    }

    func testConsentRevocationBlocksUse() {
        let c = PersistenceController.makeContainer(inMemory: true)
        let a = DigitalActor(fullName: "Real Person", mode: .photo)
        a.isRealPersonLikeness = true
        c.mainContext.insert(a)
        XCTAssertFalse(ConsentGuard.check(a, for: .likeness).allowed, "Real person without consent must be blocked")
        let consent = ConsentRecord(subjectName: "Real Person", grantedBy: "Them", isFictional: false)
        consent.actor = a
        c.mainContext.insert(consent)
        XCTAssertTrue(ConsentGuard.check(a, for: .likeness).allowed)
        ConsentGuard.revoke(a, deleteSourceMedia: false)
        XCTAssertFalse(ConsentGuard.check(a, for: .likeness).allowed)
        XCTAssertFalse(ConsentGuard.check(a, for: .voice).allowed)
        XCTAssertFalse(ConsentGuard.check(a, for: .export).allowed)
        let role = StoryCharacter(name: "LEAD", role: .lead)
        XCTAssertTrue(CastingDirector.recommend(for: role, actors: [a], genres: []).isEmpty, "Revoked actors cannot be cast")
    }
}

final class ScreenplayTests: XCTestCase {
    let sample = """
    Title: Test
    Author: ZMF

    INT. AQUATIC CENTRE - DAY

    Beau climbs onto the starting block. The hall echoes.

    OLIVER
    (beat)
    You're late again.

    BEAU
    I'm never late. I'm dramatically on time.

    CUT TO:

    EXT. CAMPUS QUAD - NIGHT

    They walk in silence.
    """

    func testFountainParsing() {
        let doc = FountainParser.parse(sample)
        XCTAssertEqual(doc.titlePage["title"], "Test")
        XCTAssertEqual(doc.scenes.count, 2)
        XCTAssertEqual(doc.scenes[0].heading, "INT. AQUATIC CENTRE - DAY")
        XCTAssertTrue(doc.scenes[0].elements.contains(.character("OLIVER")))
        XCTAssertTrue(doc.scenes[0].elements.contains(.parenthetical("(beat)")))
        XCTAssertTrue(doc.scenes[0].elements.contains(.dialogue("You're late again.")))
        XCTAssertTrue(doc.scenes[0].elements.contains(.transition("CUT TO:")))
    }

    func testRuntimeEstimateUsesContent() {
        let short = RuntimeEstimator.seconds(forFountain: sample)
        XCTAssertGreaterThan(short, 5)
        XCTAssertLessThan(short, 60)
        let longer = RuntimeEstimator.seconds(forFountain: sample + "\n\nBEAU\n" + String(repeating: "word ", count: 250) + "\n")
        XCTAssertEqual(longer - short, 100, accuracy: 2)
    }

    func testWriterRoundTrip() {
        let text = FountainWriter.render([.heading("INT. POOL - DAY"), .action("Water ripples."), .character("MAYA"), .dialogue("Lane four.")])
        let doc = FountainParser.parse(text)
        XCTAssertEqual(doc.scenes.first?.heading, "INT. POOL - DAY")
        XCTAssertTrue(doc.scenes.first?.elements.contains(.dialogue("Lane four.")) ?? false)
    }
}

final class BookTests: XCTestCase {
    func testChapterSplitting() {
        var text = ""
        for i in 1...5 { text += "Chapter \(i)\n\n" + String(repeating: "Beau swam another length while Oliver watched from lane four. ", count: 30) + "\n\n" }
        let chapters = BookImporter.splitChapters(text)
        XCTAssertEqual(chapters.count, 5)
        XCTAssertEqual(chapters.first?.title, "Chapter 1")
    }

    func testFallbackChunking() {
        let text = (0..<2000).map { "Paragraph \($0) has a handful of words in it for testing." }.joined(separator: "\n\n")
        let chapters = BookImporter.splitChapters(text)
        XCTAssertGreaterThan(chapters.count, 1)
        XCTAssertEqual(chapters.map { TextUtils.wordCount($0.text) }.reduce(0, +), TextUtils.wordCount(text))
    }

    func testStripHTML() {
        XCTAssertEqual(TextUtils.stripHTML("<p>Hello&nbsp;<b>world</b></p><script>x()</script>"), "Hello world")
    }

    func testEntitiesFound() {
        let facts = BookAnalyzer.entities(in: "Oliver Grant met Beau Carter in London. Later Oliver Grant returned to London with Beau Carter.")
        XCTAssertFalse(facts.people.isEmpty && facts.places.isEmpty, "NaturalLanguage should find at least one named entity")
        XCTAssertFalse(facts.keyEvent.isEmpty)
    }
}

final class PlanningTests: XCTestCase {
    func testSwimmingShotPlan() {
        let scene = SceneItem(number: 1, heading: "INT. AQUATIC CENTRE - DAY", summary: "Race")
        scene.characterNames = ["BEAU", "OLIVER"]
        scene.screenplayText = "INT. AQUATIC CENTRE - DAY\n\nBeau dives and swims underwater.\n\nOLIVER\nGo!\n\nBEAU\nWatch me.\n"
        let shots = ShotPlanner.plan(scene: scene) { _, _ in "jammers" }
        XCTAssertTrue(shots.contains { $0.type == .establishing })
        XCTAssertTrue(shots.contains { $0.type == .tracking }, "Swimming action gets an underwater tracking shot")
        XCTAssertTrue(shots.allSatisfy { $0.intendedSeconds <= 8 }, "Shots are sized for local engines")
        XCTAssertTrue(shots.allSatisfy { !$0.lighting.isEmpty })
    }

    func testCapabilityReportIsHonest() {
        let report = ModelRegistry().capabilityReport()
        XCTAssertEqual(report.first { $0.category == .textToVideo }?.status, .unavailable)
        XCTAssertEqual(report.first { $0.category == .imageToVideo }?.status, .unavailable)
        XCTAssertEqual(report.first { $0.category == .lipSync }?.status, .unavailable)
        XCTAssertNotEqual(report.first { $0.category == .musicGeneration }?.status, .available)
    }

    func testVoiceRankIsCoverageBased() {
        XCTAssertEqual(VoiceProfileRank.rank(for: []), .basic)
    }
}
