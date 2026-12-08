import XCTest
@testable import JarvisCore

struct SimulatedError: Error, CustomStringConvertible { var description: String { "simulated GPU error" } }

final class JobQueueTests: XCTestCase {
    final class Counter: @unchecked Sendable { var runs: [String] = []; var failOnce = true }

    func makeQueue(_ store: ProjectStore, _ c: Counter) -> JobQueue {
        let q = JobQueue(store: store)
        q.register(kind: "demo") { _ in
            (1...4).map { i in JobStep("step \(i)") { ctx in
                c.runs.append("step \(i)")
                if i == 3 && c.failOnce { c.failOnce = false; throw SimulatedError() }
                ctx.checkpoint["last"] = String(i)
                return .done
            } }
        }
        return q
    }

    func testFailRetryResumesFromLastCompletedStep() throws {
        let store = try ProjectStore(); let c = Counter(); let q = makeQueue(store, c)
        let j = try q.enqueue(projectID: "p", kind: "demo", title: "Demo")
        var r = try q.run(j.id)
        XCTAssertEqual(r.state, .failed)
        XCTAssertEqual(r.completedSteps, 2)
        XCTAssertTrue(r.error!.contains("simulated GPU error"))
        try q.retry(j.id)
        r = try q.run(j.id)
        XCTAssertEqual(r.state, .completed)
        XCTAssertEqual(c.runs, ["step 1", "step 2", "step 3", "step 3", "step 4"], "completed steps were not redone")
        XCTAssertEqual(r.checkpoint["last"], "4")
        XCTAssertEqual(r.progress, 1)
    }

    func testPauseResumeCancel() throws {
        let store = try ProjectStore(); let c = Counter(); c.failOnce = false; let q = makeQueue(store, c)
        let j = try q.enqueue(projectID: "p", kind: "demo", title: "Demo")
        try q.pause(j.id)
        XCTAssertEqual(try q.run(j.id).state, .paused)
        XCTAssertTrue(c.runs.isEmpty)
        try q.resume(j.id)
        XCTAssertEqual(try q.run(j.id).state, .completed)
        let k = try q.enqueue(projectID: "p", kind: "demo", title: "Demo 2")
        try q.cancel(k.id)
        XCTAssertEqual(try q.run(k.id).state, .cancelled)
        XCTAssertThrowsError(try q.resume(k.id))
    }

    func testRecoveryAfterProcessDeath() throws {
        let dir = tempDir("jobs")
        let c = Counter(); c.failOnce = false
        var jobID = ""
        do {
            let store = try ProjectStore(rootDirectory: dir)
            let q = JobQueue(store: store)
            q.register(kind: "demo") { _ in (1...4).map { i in JobStep("s\(i)") { _ in
                if i == 3 { throw CancellationError() } // stand-in for the process dying mid-step: state stays "running" below
                return .done } } }
            jobID = try q.enqueue(projectID: "p", kind: "demo", title: "Crashy").id
            _ = try q.run(jobID)
            // Simulate the crash: the process died while step 3 ran (no failure was recorded).
            try store.db.run("UPDATE jobs SET state='running', error=NULL, heartbeat=? WHERE id=?", [.real(Date().timeIntervalSince1970 - 60), .text(jobID)])
        }
        let store = try ProjectStore(rootDirectory: dir)
        let q = makeQueue(store, c)
        XCTAssertEqual(try q.recoverInterruptedJobs(), [jobID])
        XCTAssertEqual(try q.job(jobID)?.state, .interrupted)
        let r = try q.run(jobID)
        XCTAssertEqual(r.state, .completed)
        XCTAssertEqual(c.runs, ["step 3", "step 4"], "resumed from checkpoint after steps 1–2")
        XCTAssertTrue(try q.events(jobID).contains { $0.contains("recovered after interruption") })
    }

    func testNeedsUserAndManualIntervention() throws {
        let store = try ProjectStore()
        let q = JobQueue(store: store)
        final class Flag: @unchecked Sendable { var ready = false }
        let f = Flag()
        q.register(kind: "manual") { _ in [JobStep("wait for footage") { _ in f.ready ? .done : .needsUser("record scene 1") }] }
        let j = try q.enqueue(projectID: "p", kind: "manual", title: "Manual")
        let r = try q.run(j.id)
        XCTAssertEqual(r.state, .needsUser); XCTAssertEqual(r.needsUser, "record scene 1")
        f.ready = true
        try q.resolveManualIntervention(j.id, note: "recorded")
        XCTAssertEqual(try q.run(j.id).state, .completed)
    }
}
