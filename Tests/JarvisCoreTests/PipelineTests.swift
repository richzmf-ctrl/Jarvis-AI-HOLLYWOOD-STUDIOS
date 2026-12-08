import XCTest
@testable import JarvisCore

final class PipelineTests: XCTestCase {
    func testBeginProductionRunsUntilHonestBlockersThenContinues() throws {
        let dir = tempDir("pipeline")
        let store = try ProjectStore(rootDirectory: dir)
        let queue = JobQueue(store: store)
        let pipeline = ProductionPipeline(store: store, queue: queue, ownerCharacters: ["BEAU"])
        let r = try SynchronisedMotionTemplate.install(into: store, contentDirectory: Fixtures.productionContent)
        let p = r.project.id
        let job = try pipeline.begin(projectID: p)
        var j = try queue.run(job.id)
        XCTAssertEqual(j.state, .needsUser, j.error ?? "")
        XCTAssertEqual(j.completedSteps, 8, "steps 1–8 done; step 9 waits for live-action footage")
        XCTAssertTrue(j.needsUser!.contains("Record live-action takes"))
        XCTAssertEqual(try store.all(SceneRecord.self, projectID: p).count, 9)
        XCTAssertGreaterThan(try store.all(ShotPlan.self, projectID: p).count, 9)
        let docs = Set(try store.all(ProductionDocument.self, projectID: p).map { $0.docType })
        XCTAssertTrue(docs.isSuperset(of: ["budget", "live-digital-split", "recording-instructions", "schedule", "canon-report"]))
        let oliver = try XCTUnwrap(store.all(CharacterProfile.self, projectID: p).first { $0.name == "OLIVER" })
        XCTAssertNotNil(oliver.digitalActorID, "draft digital actor prepared")
        XCTAssertEqual(try store.all(LocationRecord.self, projectID: p).filter { $0.virtualSetID == nil }.count, 0)

        // Owner records one take per live-action scene (shot B = master), then resumes.
        let scenes = try store.all(SceneRecord.self, projectID: p).filter { $0.requiresLiveAction }
        for s in scenes {
            let master = try store.all(ShotPlan.self, projectID: p).first { $0.sceneNumber == s.number && $0.framing == "WS MASTER" }!
            let f = writeFile(dir, "scene\(s.number).mov", bytes: 2048 + s.number)
            var a = try store.ingestFile(projectID: p, at: f, kind: .video)
            a.durationSeconds = 6; a.width = 1920; a.height = 1080; a.frameRate = 24; try store.save(a)
            try store.save(Take(projectID: p, sceneNumber: s.number, shot: master.shot, takeNumber: 1, assetID: a.id))
        }
        try queue.resolveManualIntervention(job.id, note: "takes recorded")
        j = try queue.run(job.id)
        XCTAssertEqual(j.state, .needsUser)
        XCTAssertEqual(j.completedSteps, 10, "step 11 needs digital co-star layers; no renderer is claimed")
        XCTAssertTrue(j.needsUser!.contains("no on-device digital-actor renderer"))
        let dash = try ProductionDashboard.compute(store: store, queue: queue, projectID: p)
        XCTAssertEqual(dash.liveActionScenesWithTakes, dash.liveActionScenes)
        XCTAssertEqual(dash.jobsNeedingUser.count, 1)

        // Owner imports a co-star layer (e.g. practical stand-in plate) for each recorded co-star shot, and composites are
        // provided by a platform service; export is unavailable on this platform → honest blocker at the end.
        let shots = try store.all(ShotPlan.self, projectID: p)
        let takes = try store.all(Take.self, projectID: p)
        for sh in shots where !sh.digitalPerformers.isEmpty && (sh.liveActionPerformers.isEmpty || takes.contains(where: { $0.sceneNumber == sh.sceneNumber && $0.shot == sh.shot })) {
            _ = try store.ingestFile(projectID: p, at: writeFile(dir, "costar-\(sh.id).mov", bytes: 999), kind: .video, tags: ["costar", sh.id])
        }
        var composited = 0
        pipeline.services.composite = { shot, take, layer in
            composited += 1
            XCTAssertEqual(layer != nil, !shot.digitalPerformers.isEmpty, "co-star layer supplied exactly when the shot has digital performers")
            return writeFile(dir, "comp-\(shot.id).mov", bytes: 1500 + composited)
        }
        try queue.resolveManualIntervention(job.id, note: "co-star layers imported")
        j = try queue.run(job.id)
        XCTAssertEqual(j.state, .needsUser)
        XCTAssertEqual(j.completedSteps, 16, "approval gate")
        XCTAssertGreaterThan(composited, 0)
        let tl = try XCTUnwrap(store.all(Timeline.self, projectID: p).first { $0.name == "First Cut" })
        XCTAssertEqual(tl.tracks[0].clips.count, scenes.count)
        XCTAssertEqual(tl.duration, Double(scenes.count) * 5.5, accuracy: 0.01)
        XCTAssertTrue(try store.all(ProductionDocument.self, projectID: p).contains { $0.docType == "qc-report" })

        try store.save(ProductionDocument(projectID: p, docType: "cut-approval", title: "Approval", body: "APPROVED by owner", generatedBy: "owner"))
        try queue.resolveManualIntervention(job.id, note: "approved")
        j = try queue.run(job.id)
        XCTAssertEqual(j.state, .needsUser)
        XCTAssertTrue(j.needsUser!.contains("Export requires AVFoundation"))
        pipeline.services.export = { pkg, out in try pkg.encoded().write(to: out); return out }
        try queue.resolveManualIntervention(job.id, note: "exporter available")
        j = try queue.run(job.id)
        XCTAssertEqual(j.state, .completed)
        XCTAssertEqual(j.completedSteps, 18)
    }
}
