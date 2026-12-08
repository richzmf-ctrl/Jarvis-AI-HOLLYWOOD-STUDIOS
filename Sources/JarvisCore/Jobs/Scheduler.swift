import Foundation

/// Resource class of a job. Heavy jobs (rendering, generation, inference) are limited by device resources.
public enum ResourceClass: String, Codable, Sendable { case light, heavy }

public enum PerformanceProfile: String, Codable, CaseIterable, Sendable {
    case batterySaver = "Battery Saver", balanced = "Balanced", performance = "Performance", maximum = "Maximum Supported Quality"
}

public struct SchedulerLimits: Equatable, Sendable {
    public var light: Int; public var heavy: Int
    /// Limits from the chosen profile and live device state. Thermal pressure or low memory always wins.
    public static func compute(profile: PerformanceProfile, hardware: HardwareProfile, batteryLevel: Double? = nil, charging: Bool = false) -> SchedulerLimits {
        var l: SchedulerLimits
        switch profile {
        case .batterySaver: l = .init(light: 1, heavy: 1)
        case .balanced: l = .init(light: 2, heavy: 1)
        case .performance: l = .init(light: 3, heavy: 1)
        case .maximum: l = .init(light: 4, heavy: hardware.physicalMemoryBytes >= 8 << 30 ? 2 : 1)
        }
        if hardware.lowPowerMode || (batteryLevel ?? 1) < 0.2 && !charging { l.heavy = min(l.heavy, 1); l.light = min(l.light, 2) }
        switch hardware.thermalState {
        case .serious: l.heavy = min(l.heavy, 1); l.light = min(l.light, 2)
        case .critical: l.heavy = 0; l.light = 1
        default: break
        }
        if hardware.freeDiskBytes < 2 << 30 { l.heavy = 0 }   // never start a render that cannot be written
        return l
    }
}

/// Runs many production jobs concurrently: priorities, dependencies, light/heavy concurrency limits.
/// Each job keeps its own checkpoints in the queue, so concurrent jobs never overwrite each other.
public final class JobScheduler: @unchecked Sendable {
    public let queue: JobQueue
    public var limits: SchedulerLimits
    private let lock = NSLock()
    private var running: [String: ResourceClass] = [:]
    public private(set) var peakConcurrency = (light: 0, heavy: 0)

    public init(queue: JobQueue, limits: SchedulerLimits) { self.queue = queue; self.limits = limits }

    public static func resource(_ j: JobRecord) -> ResourceClass { ResourceClass(rawValue: j.params["resource"] ?? "") ?? .light }
    public static func priority(_ j: JobRecord) -> Int { Int(j.params["priority"] ?? "") ?? 1 }
    public static func dependencies(_ j: JobRecord) -> [String] { (j.params["dependsOn"] ?? "").split(separator: ",").map(String.init) }

    /// Jobs whose dependencies are complete, highest priority first, then oldest.
    public func ready() throws -> [JobRecord] {
        let all = try queue.jobs()
        let state = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0.state) })
        return all.filter { j in
            (j.state == .queued || j.state == .interrupted) && Self.dependencies(j).allSatisfy { state[$0] == .completed }
        }.sorted { (Self.priority($0), $1.createdAt) > (Self.priority($1), $0.createdAt) }
    }

    /// Starts as many ready jobs as the limits allow; returns the ids started.
    @discardableResult
    public func tick(onFinish: ((JobRecord) -> Void)? = nil) throws -> [String] {
        var started: [String] = []
        for j in try ready() {
            let rc = Self.resource(j)
            lock.lock()
            let inUse = running.values.filter { $0 == rc }.count
            let cap = rc == .heavy ? limits.heavy : limits.light
            guard running[j.id] == nil, inUse < cap else { lock.unlock(); continue }
            running[j.id] = rc
            let l = running.values.filter { $0 == .light }.count, h = running.values.filter { $0 == .heavy }.count
            peakConcurrency = (max(peakConcurrency.light, l), max(peakConcurrency.heavy, h))
            lock.unlock()
            started.append(j.id)
            let q = queue
            Thread.detachNewThread { [weak self] in
                let r = (try? q.run(j.id)) ?? j
                self?.lock.lock(); self?.running[j.id] = nil; self?.lock.unlock()
                onFinish?(r)
            }
        }
        return started
    }

    public var runningCount: Int { lock.lock(); defer { lock.unlock() }; return running.count }

    /// Drives the queue until nothing is runnable or running (used by tests and the companion).
    public func runUntilIdle(poll: TimeInterval = 0.02, timeout: TimeInterval = 120) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            try tick()
            if runningCount == 0, try ready().isEmpty { return }
            Thread.sleep(forTimeInterval: poll)
        }
    }
}
