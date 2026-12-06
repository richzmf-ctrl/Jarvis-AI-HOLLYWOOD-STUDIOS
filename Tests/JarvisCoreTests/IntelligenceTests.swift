import XCTest
@testable import JarvisCore

final class IntelligenceTests: XCTestCase {
    let router = IntentRouter()

    func testExampleCommandsRoute() {
        XCTAssertEqual(router.route("JARVIS, turn this book into a Christmas movie."), .adaptSource(mode: .christmasHoliday, sourceHint: nil))
        XCTAssertEqual(router.route("JARVIS, add Oliver to the scene I just filmed."), .addCoStar(character: "Oliver", target: .lastRecorded))
        XCTAssertEqual(router.route("JARVIS, replace my bedroom with a university dormitory decorated for Christmas."),
                       .replaceBackground(description: "university dormitory decorated for Christmas", target: .lastRecorded))
        XCTAssertEqual(router.route("JARVIS, make it snow outside the window."), .addEnvironmentEffect(effect: "snow", region: "window", target: .lastRecorded))
        XCTAssertEqual(router.route("JARVIS, generate the missing establishing shot."), .generateEstablishingShot(scene: nil))
        XCTAssertEqual(router.route("JARVIS, edit these scenes into episode one."), .assembleCut(name: "Episode one", scenes: nil))
        XCTAssertEqual(router.route("JARVIS, create the official trailer."), .createTrailer(kind: "official"))
        XCTAssertEqual(router.route("JARVIS — BEGIN PRODUCTION"), .beginProduction)
        XCTAssertEqual(router.route("add Priya to scene 4"), .addCoStar(character: "Priya", target: .scene(4)))
        XCTAssertEqual(router.route("export in 4K HEVC"), .export(resolution: "4k", codec: "hevc"))
        if case .unknown = router.route("what's the weather like") {} else { XCTFail() }
    }

    func testAssistantStartsPipelineAndReportsMissingCapabilitiesHonestly() async throws {
        let store = try ProjectStore()
        let forge = SkillForge(store: store)
        let queue = JobQueue(store: store)
        let pipeline = ProductionPipeline(store: store, queue: queue, ownerCharacters: ["BEAU"])
        try BuiltinTools.register(in: forge)
        try BuiltinTools.registerServices(in: forge, store: store, pipeline: pipeline)
        let r = try SynchronisedMotionTemplate.install(into: store, contentDirectory: Fixtures.productionContent)
        let jarvis = JarvisAssistant(store: store, forge: forge, queue: queue)

        let begin = try await jarvis.handle("JARVIS — BEGIN PRODUCTION", projectID: r.project.id)
        XCTAssertEqual(begin.startedJobIDs.count, 1)
        XCTAssertNil(begin.usedModel)

        let add = try await jarvis.handle("JARVIS, add Oliver to the scene I just filmed.", projectID: r.project.id)
        XCTAssertEqual(add.analysis?.canProceed, false)
        XCTAssertTrue(add.analysis!.missing.contains("actor.render"))
        XCTAssertTrue(add.message.contains("Alternative now"))
        XCTAssertTrue(add.proposals.contains { $0.skillID == "forge.actor.render" && $0.status == .requiresSignedBuild })

        let unknown = try await jarvis.handle("sing me a song", projectID: r.project.id)
        XCTAssertTrue(unknown.message.contains("no local language model is installed"))

        let status = try await jarvis.handle("status", projectID: r.project.id)
        XCTAssertTrue(status.message.contains("Synchronised Motion: Under the Mistletoe"))
    }

    struct ScriptedLLM: LocalLanguageModel {
        let identifier = "test-local-model"
        func complete(system: String, prompt: String, maxTokens: Int) async throws -> String {
            prompt.contains("Classify") ? "qc" : "ok"
        }
    }

    func testAssistantUsesLocalModelForUnmatchedRequests() async throws {
        let store = try ProjectStore(); let forge = SkillForge(store: store); let queue = JobQueue(store: store)
        try BuiltinTools.register(in: forge); try BuiltinTools.registerServices(in: forge, store: store, pipeline: nil)
        let p = Project(title: "P", format: .shortFilm, genre: "x"); try store.save(p)
        let jarvis = JarvisAssistant(store: store, forge: forge, queue: queue, llm: ScriptedLLM())
        let r = try await jarvis.handle("double-check everything matches between shots", projectID: p.id)
        XCTAssertEqual(r.intent, .qualityControl)
        XCTAssertEqual(r.usedModel, "test-local-model")
    }
}
