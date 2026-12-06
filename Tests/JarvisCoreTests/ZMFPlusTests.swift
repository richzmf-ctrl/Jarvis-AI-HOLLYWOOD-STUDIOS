import XCTest
@testable import JarvisCore

final class ZMFPlusTests: XCTestCase {
    /// Verifier for tests: reads a tiny "media" text file "duration,width,height,video,audio". Real media is
    /// verified with ffprobe/AVFoundation in the acceptance run and on device.
    let fakeVerify: MediaVerifier = { url in
        let p = (try String(contentsOf: url, encoding: .utf8)).trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ",")
        return (Double(p[0])!, Int(p[1])!, Int(p[2])!, p[3] == "1", p[4] == "1")
    }
    func file(_ content: String) throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("m-\(UUID().uuidString).mp4")
        try content.write(to: u, atomically: true, encoding: .utf8); return u
    }

    func testImportVerifiesAndNeverMarksUnplayableMedia() throws {
        let store = try ProjectStore(); let lib = ZMFLibrary(store: store, verifier: fakeVerify)
        let ok = try lib.importMovie(try file("5400,1920,1080,1,1"), title: "My Home Movie", genres: ["Family"], collectionIDs: ["disney"])
        XCTAssertTrue(ok.playable); XCTAssertEqual(ok.runtime, 5400)
        XCTAssertThrowsError(try lib.importMovie(try file("12,0,0,0,1"), title: "Audio only"))
        XCTAssertEqual(try lib.titles().count, 1, "failed imports leave no library entry")
        let noVerifier = ZMFLibrary(store: store)
        XCTAssertThrowsError(try noVerifier.importMovie(try file("5,1,1,1,1"), title: "x"))
        let disney = CollectionCatalog.builtIn.first { $0.id == "disney" }!
        XCTAssertNotNil(disney.disclaimer)
        XCTAssertEqual(try lib.titles(inCollection: disney).map(\.title), ["My Home Movie"])
    }

    func testProfilesResumeWatchlistAndEpisodes() throws {
        let store = try ProjectStore(); let lib = ZMFLibrary(store: store, verifier: fakeVerify)
        let owner = try lib.ensureOwnerProfile()
        XCTAssertEqual(owner.name, "Zachary"); XCTAssertEqual(try lib.ensureOwnerProfile().id, owner.id)
        var series = LibraryTitle(title: "MyStreet Diaries", kind: .series, genres: ["Fantasy"])
        try store.save(series)
        let e1 = Episode(number: 1, title: "Pilot", media: try lib.verify(try file("1500,1280,720,1,1")))
        let e2 = Episode(number: 2, title: "Not rendered yet")
        let e3 = Episode(number: 3, title: "Finale", media: try lib.verify(try file("1600,1280,720,1,1")))
        for e in [e1, e2, e3] { series = try lib.addEpisode(seriesID: series.id, season: 1, episode: e) }
        XCTAssertTrue(series.playable)
        XCTAssertEqual(lib.nextEpisode(after: e1.id, in: series)?.id, e3.id, "autoplay skips unplayable episodes")
        XCTAssertEqual(lib.previousEpisode(before: e3.id, in: series)?.id, e1.id)
        try lib.recordPlayback(profileID: owner.id, titleID: series.id, episodeID: e1.id, position: 600, duration: 1500)
        var p = try store.fetch(ViewerProfile.self, id: owner.id)!
        XCTAssertEqual(lib.resumePosition(profile: p, titleID: series.id, episodeID: e1.id), 600)
        try lib.recordPlayback(profileID: owner.id, titleID: series.id, episodeID: e1.id, position: 1490, duration: 1500)
        p = try store.fetch(ViewerProfile.self, id: owner.id)!
        XCTAssertNil(lib.resumePosition(profile: p, titleID: series.id, episodeID: e1.id), "finished episodes leave Continue Watching")
        XCTAssertTrue(try lib.toggleWatchlist(profileID: owner.id, titleID: series.id))
        XCTAssertFalse(try lib.toggleWatchlist(profileID: owner.id, titleID: series.id))
    }

    func testHomeRowsAndRecommendations() throws {
        let store = try ProjectStore(); let lib = ZMFLibrary(store: store, verifier: fakeVerify)
        let owner = try lib.ensureOwnerProfile()
        var a = try lib.importMovie(try file("100,1280,720,1,1"), title: "Holiday Love", genres: ["Christmas romance"])
        a.isZMFOriginal = true; a.studioID = "everheart"; try store.save(a)
        let b = try lib.importMovie(try file("100,1280,720,1,1"), title: "Winter Kiss", genres: ["Christmas romance"])
        _ = try lib.importMovie(try file("100,1280,720,1,1"), title: "Slasher Night", genres: ["Horror"])
        try lib.recordPlayback(profileID: owner.id, titleID: a.id, position: 50, duration: 100)
        let p = try store.fetch(ViewerProfile.self, id: owner.id)!
        XCTAssertEqual(try lib.recommendations(for: p).first?.id, b.id, "genre affinity from local history")
        let rows = try lib.homeRows(for: p, upcoming: ProductionSlate.official())
        let ids = rows.map(\.id)
        for r in ["featured", "continue", "originals", "recent", "upcoming", "recommended", "movies", "holiday", "romance", "horror", "sbcu"] { XCTAssertTrue(ids.contains(r), r) }
        let upcoming = rows.first { $0.id == "upcoming" }!.items
        XCTAssertTrue(upcoming.allSatisfy { !$0.playable }, "upcoming releases never get a Play button")
        XCTAssertEqual(CollectionCatalog.builtIn.count, 15)
        for c in CollectionCatalog.builtIn { XCTAssertNoThrow(try lib.titles(inCollection: c)) }
    }

    func testPublishPipelineRunsThirteenCheckpointedSteps() throws {
        let store = try ProjectStore(); let queue = JobQueue(store: store); let lib = ZMFLibrary(store: store, verifier: fakeVerify)
        var svc = PublishingServices()
        svc.verify = fakeVerify
        svc.still = { _, _ in RGBAImage(width: 64, height: 36, fill: (0.2, 0.3, 0.5, 1)) }
        svc.typeset = { _, items, out in try "img \(items.count)".write(to: out, atomically: true, encoding: .utf8); return out }
        svc.titleCard = { _, _, d, out in try "\(d),640,360,1,0".write(to: out, atomically: true, encoding: .utf8); return out }
        svc.export = { pkg, out in try "\(pkg.timeline.duration),1280,720,1,1".write(to: out, atomically: true, encoding: .utf8); return out }
        let pipe = PublishPipeline(store: store, queue: queue, library: lib, services: svc)
        try ProductionSlate.install(into: store)
        try Storybound(store: store).installFoundation()
        let proj = try ProductionSlate.startProduction("slt_storyboundthestorykeeper", store: store, ownerName: "Zachary")
        let job = try pipe.publish(projectID: proj.id, video: try file("600,1280,720,1,1"))
        XCTAssertEqual(job.stepCount, 13)
        let done = try queue.run(job.id)
        XCTAssertEqual(done.state, .completed, done.error ?? "")
        let t = try lib.titles().first { $0.kind != .trailer }!
        XCTAssertTrue(t.playable); XCTAssertEqual(t.studioID, "eternity"); XCTAssertTrue(t.collectionIDs.contains("sbcu"))
        XCTAssertNotNil(t.posterPath); XCTAssertNotNil(t.landscapePath); XCTAssertNotNil(t.trailerTitleID); XCTAssertTrue(t.syntheticMedia)
        XCTAssertEqual(try store.all(UniverseEntry.self, projectID: SBCU.scope).first { $0.linkedProjectID == proj.id }?.released, true)
        XCTAssertEqual(try store.all(StudioNotification.self, projectID: "notifications").count, 1)
    }

    func testSchedulerRunsConcurrentlyWithinLimitsWithoutOverwrites() throws {
        let store = try ProjectStore(); let queue = JobQueue(store: store)
        queue.register(kind: "work") { p in (1...3).map { i in JobStep("step \(i)") { ctx in
            Thread.sleep(forTimeInterval: 0.05); ctx.checkpoint["s\(i)"] = p["tag"]; return .done } } }
        var ids: [String] = []
        for k in 0..<6 {
            let heavy = k % 2 == 0
            ids.append(try queue.enqueue(projectID: "p\(k)", kind: "work", title: "job \(k)", params: ["tag": "T\(k)", "resource": heavy ? "heavy" : "light", "priority": String(k % 3)]).id)
        }
        let dependent = try queue.enqueue(projectID: "p0", kind: "work", title: "after", params: ["tag": "AFTER", "dependsOn": ids[0]])
        let hw = HardwareProfile.iPhone16Pro
        let sched = JobScheduler(queue: queue, limits: .compute(profile: .balanced, hardware: hw))
        XCTAssertEqual(sched.limits, SchedulerLimits(light: 2, heavy: 1))
        XCTAssertFalse(try sched.ready().contains { $0.id == dependent.id }, "dependency not met yet")
        try sched.runUntilIdle()
        for (k, id) in ids.enumerated() {
            let j = try queue.job(id)!
            XCTAssertEqual(j.state, .completed); XCTAssertEqual(j.checkpoint["s3"], "T\(k)", "each job keeps its own data")
            XCTAssertEqual(j.attempts, 1, "no job is claimed twice")
        }
        XCTAssertEqual(try queue.job(dependent.id)?.state, .completed)
        XCTAssertLessThanOrEqual(sched.peakConcurrency.heavy, 1); XCTAssertLessThanOrEqual(sched.peakConcurrency.light, 2)
        XCTAssertGreaterThanOrEqual(sched.peakConcurrency.light + sched.peakConcurrency.heavy, 2, "jobs actually ran concurrently")
        var hot = hw; hot.thermalState = .critical
        XCTAssertEqual(SchedulerLimits.compute(profile: .maximum, hardware: hot).heavy, 0)
    }
}
