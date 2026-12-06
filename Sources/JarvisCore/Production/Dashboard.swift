import Foundation

/// Measured (not simulated) production status computed from the database.
public struct ProductionDashboard: Equatable, Sendable {
    public var projectTitle: String
    public var scenesTotal: Int
    public var scenesFilmed: Int
    public var scenesApproved: Int
    public var liveActionScenes: Int
    public var liveActionScenesWithTakes: Int
    public var takes: Int
    public var digitalActors: Int
    public var digitalActorsMissingReferences: Int
    public var locations: Int
    public var locationsWithSets: Int
    public var jobsRunning: Int
    public var jobsFailed: Int
    public var jobsNeedingUser: [String]
    public var timelines: Int
    public var exports: Int
    public var requiredActions: [String]

    /// Fraction of live-action scenes that have at least one take.
    public var shootingProgress: Double { liveActionScenes == 0 ? 0 : Double(liveActionScenesWithTakes) / Double(liveActionScenes) }

    public static func compute(store: ProjectStore, queue: JobQueue, projectID: String) throws -> ProductionDashboard {
        let project = try store.fetch(Project.self, id: projectID)
        let scenes = try store.all(SceneRecord.self, projectID: projectID)
        let takes = try store.all(Take.self, projectID: projectID)
        let chars = try store.all(CharacterProfile.self, projectID: projectID)
        let actorIDs = Set(chars.compactMap { $0.digitalActorID })
        let actors = try store.all(DigitalActor.self).filter { actorIDs.contains($0.id) || $0.projectID == projectID }
        let locs = try store.all(LocationRecord.self, projectID: projectID)
        let jobs = try queue.jobs(projectID: projectID)
        let live = scenes.filter { $0.requiresLiveAction }
        let liveWithTakes = live.filter { s in takes.contains { $0.sceneNumber == s.number } }
        var actions: [String] = jobs.filter { $0.state == .needsUser }.compactMap { $0.needsUser }
        if try store.sourceDocuments(projectID: projectID).isEmpty { actions.append("Import a screenplay or source book") }
        let noRefs = actors.filter { $0.referenceImageAssetIDs.isEmpty }
        if !noRefs.isEmpty { actions.append("Add reference images for \(noRefs.count) digital actor(s)") }
        for j in jobs where j.state == .failed { actions.append("Job failed: \(j.title) — \(j.error ?? "unknown") (retry available)") }
        return ProductionDashboard(projectTitle: project?.title ?? projectID, scenesTotal: scenes.count,
                                   scenesFilmed: scenes.filter { s in takes.contains { $0.sceneNumber == s.number } }.count,
                                   scenesApproved: scenes.filter { $0.status == .approved }.count, liveActionScenes: live.count,
                                   liveActionScenesWithTakes: liveWithTakes.count, takes: takes.count, digitalActors: actors.count,
                                   digitalActorsMissingReferences: noRefs.count, locations: locs.count,
                                   locationsWithSets: locs.filter { $0.virtualSetID != nil }.count,
                                   jobsRunning: jobs.filter { $0.state == .running }.count, jobsFailed: jobs.filter { $0.state == .failed }.count,
                                   jobsNeedingUser: jobs.filter { $0.state == .needsUser }.map { $0.title },
                                   timelines: try store.all(Timeline.self, projectID: projectID).count,
                                   exports: try store.all(MediaAsset.self, projectID: projectID).filter { $0.kind == .export }.count,
                                   requiredActions: actions)
    }

    public var summary: String {
        """
        \(projectTitle)
        Scenes: \(scenesTotal) (filmed \(scenesFilmed), approved \(scenesApproved))
        Live-action coverage: \(liveActionScenesWithTakes)/\(liveActionScenes) scenes have takes (\(Int(shootingProgress * 100))%) — \(takes) takes total
        Digital actors: \(digitalActors) (\(digitalActorsMissingReferences) missing references)
        Locations with virtual sets: \(locationsWithSets)/\(locations)
        Jobs: \(jobsRunning) running, \(jobsFailed) failed, \(jobsNeedingUser.count) waiting on you
        Timelines: \(timelines), exports: \(exports)
        Required actions:\(requiredActions.isEmpty ? " none" : "\n" + requiredActions.map { "  • " + $0 }.joined(separator: "\n"))
        """
    }
}
