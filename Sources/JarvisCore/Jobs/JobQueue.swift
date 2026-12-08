import Foundation

public enum JobState: String, Codable, Sendable {
    case queued, running, paused, cancelled, failed, completed
    case interrupted      // the process died mid-run (killed, out of memory); resumable from last checkpoint
    case needsUser        // blocked on a manual intervention
}

public struct JobRecord: Equatable, Sendable {
    public var id: String
    public var projectID: String
    public var kind: String
    public var title: String
    public var state: JobState
    public var params: [String: String]
    public var stepCount: Int
    public var completedSteps: Int
    public var checkpoint: [String: String]
    public var error: String?
    public var attempts: Int
    public var needsUser: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var progress: Double { stepCount == 0 ? 0 : Double(completedSteps) / Double(stepCount) }
}

/// Context handed to a step: read/write the checkpoint, report events, observe cancellation.
public final class JobContext: @unchecked Sendable {
    public let job: JobRecord
    fileprivate let queue: JobQueue
    public var checkpoint: [String: String]
    init(job: JobRecord, queue: JobQueue) { self.job = job; self.queue = queue; checkpoint = job.checkpoint }
    public func log(_ message: String) { queue.log(job.id, message) }
    public var shouldStop: Bool { (try? queue.currentState(job.id)).map { $0 == .paused || $0 == .cancelled } ?? false }
    /// Persist intermediate progress inside a long step (e.g. frames rendered so far).
    public func saveCheckpoint() throws { try queue.persistCheckpoint(job.id, checkpoint) }
}

public enum StepOutcome: Sendable { case done, needsUser(String) }

public struct JobStep {
    public let name: String
    public let run: (JobContext) throws -> StepOutcome
    public init(_ name: String, run: @escaping (JobContext) throws -> StepOutcome) { self.name = name; self.run = run }
}

/// Persistent, crash-safe production job queue. Every step completion is committed to SQLite
/// before the next begins, so killing the app loses at most the step in flight.
public final class JobQueue: @unchecked Sendable {
    public let store: ProjectStore
    private var db: Database { store.db }
    private var definitions: [String: ([String: String]) -> [JobStep]] = [:]
    private let lock = NSLock()
    /// Heartbeats older than this mark a "running" job as interrupted on recovery.
    public var staleAfter: TimeInterval = 10

    public init(store: ProjectStore) { self.store = store }

    /// Register a job kind: a function from parameters to an ordered list of steps.
    public func register(kind: String, steps: @escaping ([String: String]) -> [JobStep]) {
        lock.lock(); definitions[kind] = steps; lock.unlock()
    }

    @discardableResult
    public func enqueue(projectID: String, kind: String, title: String, params: [String: String] = [:]) throws -> JobRecord {
        lock.lock(); let def = definitions[kind]; lock.unlock()
        guard let def else { throw JobError.unknownKind(kind) }
        let steps = def(params)
        let now = Date().timeIntervalSince1970
        let id = newID("job")
        try db.run("""
            INSERT INTO jobs(id,project_id,kind,title,state,params,step_count,completed_steps,checkpoint,attempts,created_at,updated_at)
            VALUES(?,?,?,?,?,?,?,0,'{}',0,?,?)
            """, [.text(id), .text(projectID), .text(kind), .text(title), .text(JobState.queued.rawValue),
                  .text(Self.json(params)), .integer(Int64(steps.count)), .real(now), .real(now)])
        log(id, "queued with \(steps.count) steps")
        return try job(id)!
    }

    public func job(_ id: String) throws -> JobRecord? {
        try db.query("SELECT * FROM jobs WHERE id=?", [.text(id)]).first.map(Self.record)
    }

    public func jobs(projectID: String? = nil) throws -> [JobRecord] {
        let rows = projectID == nil ? try db.query("SELECT * FROM jobs ORDER BY created_at")
            : try db.query("SELECT * FROM jobs WHERE project_id=? ORDER BY created_at", [.text(projectID!)])
        return rows.map(Self.record)
    }

    public func events(_ id: String) throws -> [String] {
        try db.query("SELECT message FROM job_events WHERE job_id=? ORDER BY seq", [.text(id)]).compactMap { $0["message"]?.stringValue }
    }

    func currentState(_ id: String) throws -> JobState? { try job(id)?.state }

    // MARK: Controls

    public func pause(_ id: String) throws { try transition(id, to: .paused, from: [.queued, .running, .interrupted]) }
    public func cancel(_ id: String) throws { try transition(id, to: .cancelled, from: [.queued, .running, .paused, .interrupted, .needsUser, .failed]) }
    public func resume(_ id: String) throws { try transition(id, to: .queued, from: [.paused, .interrupted, .needsUser]) }
    /// Retry a failed job from its last successful step (completed steps are not redone).
    public func retry(_ id: String) throws {
        try transition(id, to: .queued, from: [.failed, .cancelled])
        try db.run("UPDATE jobs SET error=NULL WHERE id=?", [.text(id)])
    }
    /// Mark a manual intervention as resolved and continue.
    public func resolveManualIntervention(_ id: String, note: String) throws {
        log(id, "manual intervention resolved: \(note)")
        try db.run("UPDATE jobs SET needs_user=NULL WHERE id=?", [.text(id)])
        try resume(id)
    }

    private func transition(_ id: String, to state: JobState, from allowed: [JobState]) throws {
        guard let j = try job(id) else { throw JobError.notFound(id) }
        guard allowed.contains(j.state) else { throw JobError.invalidTransition(from: j.state, to: state) }
        try db.run("UPDATE jobs SET state=?, updated_at=? WHERE id=?", [.text(state.rawValue), .real(Date().timeIntervalSince1970), .text(id)])
        log(id, "\(j.state.rawValue) → \(state.rawValue)")
    }

    // MARK: Recovery

    /// Call at launch: any job still marked running with a stale heartbeat was killed mid-flight.
    @discardableResult
    public func recoverInterruptedJobs(now: Date = Date()) throws -> [String] {
        let rows = try db.query("SELECT id, heartbeat FROM jobs WHERE state='running'")
        var recovered: [String] = []
        for r in rows {
            let hb = r["heartbeat"]?.doubleValue ?? 0
            if now.timeIntervalSince1970 - hb >= staleAfter || hb == 0 {
                let id = r["id"]!.stringValue!
                try db.run("UPDATE jobs SET state='interrupted', updated_at=? WHERE id=?", [.real(now.timeIntervalSince1970), .text(id)])
                log(id, "recovered after interruption; will resume from last checkpoint")
                recovered.append(id)
            }
        }
        return recovered
    }

    // MARK: Execution

    /// Runs one job until it completes, fails, pauses, is cancelled or needs the user.
    @discardableResult
    public func run(_ id: String) throws -> JobRecord {
        guard var j = try job(id) else { throw JobError.notFound(id) }
        lock.lock(); let def = definitions[j.kind]; lock.unlock()
        guard let def else { throw JobError.unknownKind(j.kind) }
        // Atomic claim: only one worker can move a job from queued/interrupted to running.
        let claimed: Bool = try db.transaction {
            guard let cur = try job(id), cur.state == .queued || cur.state == .interrupted else { return false }
            try db.run("UPDATE jobs SET state='running', attempts=attempts+1, heartbeat=?, updated_at=? WHERE id=?",
                       [.real(Date().timeIntervalSince1970), .real(Date().timeIntervalSince1970), .text(id)])
            return true
        }
        guard claimed else { return try job(id) ?? j }
        let steps = def(j.params)
        j = try job(id)!
        let ctx = JobContext(job: j, queue: self)
        var index = j.completedSteps
        while index < steps.count {
            if let s = try currentState(id), s == .paused || s == .cancelled { log(id, "stopped at step \(index) (\(s.rawValue))"); return try job(id)! }
            let step = steps[index]
            log(id, "step \(index + 1)/\(steps.count): \(step.name)")
            try heartbeat(id)
            let outcome: StepOutcome
            do { outcome = try step.run(ctx) }
            catch {
                try db.run("UPDATE jobs SET state='failed', error=?, checkpoint=?, updated_at=? WHERE id=?",
                           [.text("\(step.name): \(error)"), .text(Self.json(ctx.checkpoint)), .real(Date().timeIntervalSince1970), .text(id)])
                log(id, "FAILED at \(step.name): \(error)")
                return try job(id)!
            }
            if case .needsUser(let msg) = outcome {
                try db.run("UPDATE jobs SET state='needsUser', needs_user=?, checkpoint=?, updated_at=? WHERE id=?",
                           [.text(msg), .text(Self.json(ctx.checkpoint)), .real(Date().timeIntervalSince1970), .text(id)])
                log(id, "needs user: \(msg)")
                return try job(id)!
            }
            index += 1
            // Atomic commit of step completion + checkpoint.
            try db.run("UPDATE jobs SET completed_steps=?, checkpoint=?, heartbeat=?, updated_at=? WHERE id=?",
                       [.integer(Int64(index)), .text(Self.json(ctx.checkpoint)), .real(Date().timeIntervalSince1970),
                        .real(Date().timeIntervalSince1970), .text(id)])
        }
        try db.run("UPDATE jobs SET state='completed', updated_at=? WHERE id=?", [.real(Date().timeIntervalSince1970), .text(id)])
        log(id, "completed")
        return try job(id)!
    }

    /// Runs every queued/interrupted job in creation order.
    public func drain() throws -> [JobRecord] {
        try jobs().filter { $0.state == .queued || $0.state == .interrupted }.map { try run($0.id) }
    }

    func heartbeat(_ id: String) throws {
        try db.run("UPDATE jobs SET heartbeat=? WHERE id=?", [.real(Date().timeIntervalSince1970), .text(id)])
    }

    func persistCheckpoint(_ id: String, _ cp: [String: String]) throws {
        try db.run("UPDATE jobs SET checkpoint=?, heartbeat=? WHERE id=?", [.text(Self.json(cp)), .real(Date().timeIntervalSince1970), .text(id)])
    }

    func log(_ id: String, _ message: String) {
        _ = try? db.run("INSERT INTO job_events(job_id,at,message) VALUES(?,?,?)", [.text(id), .real(Date().timeIntervalSince1970), .text(message)])
    }

    static func json(_ d: [String: String]) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys])) ?? Data("{}".utf8), as: UTF8.self)
    }
    static func dict(_ s: String?) -> [String: String] {
        guard let s, let o = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: String] else { return [:] }
        return o
    }
    static func record(_ r: SQLRow) -> JobRecord {
        JobRecord(id: r["id"]!.stringValue!, projectID: r["project_id"]!.stringValue!, kind: r["kind"]!.stringValue!,
                  title: r["title"]!.stringValue!, state: JobState(rawValue: r["state"]!.stringValue!) ?? .failed,
                  params: dict(r["params"]?.stringValue), stepCount: Int(r["step_count"]!.intValue!),
                  completedSteps: Int(r["completed_steps"]!.intValue!), checkpoint: dict(r["checkpoint"]?.stringValue),
                  error: r["error"]?.stringValue, attempts: Int(r["attempts"]?.intValue ?? 0), needsUser: r["needs_user"]?.stringValue,
                  createdAt: Date(timeIntervalSince1970: r["created_at"]!.doubleValue!),
                  updatedAt: Date(timeIntervalSince1970: r["updated_at"]!.doubleValue!))
    }
}

public enum JobError: Error, Equatable, CustomStringConvertible {
    case unknownKind(String), notFound(String), invalidTransition(from: JobState, to: JobState)
    public var description: String {
        switch self {
        case .unknownKind(let k): return "No job definition registered for '\(k)'"
        case .notFound(let id): return "Job \(id) not found"
        case .invalidTransition(let f, let t): return "Cannot move job from \(f.rawValue) to \(t.rawValue)"
        }
    }
}
