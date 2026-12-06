import SwiftUI
import JarvisCore

/// Owns every local service. All state lives in the app sandbox (Application Support/JarvisStudio).
@MainActor
final class AppModel: ObservableObject {
    let store: ProjectStore
    let queue: JobQueue
    let forge: SkillForge
    let gate: NetworkGate
    let models: ModelRegistry
    let pipeline: ProductionPipeline
    let assistant: JarvisAssistant
    let hardware = HardwareMonitor()

    @Published var projects: [Project] = []
    @Published var selectedProjectID: String?
    @Published var dashboard: ProductionDashboard?
    @Published var jobs: [JobRecord] = []
    @Published var mode: ProductionMode = .studio
    @Published var ownerRoles: [String] = UserDefaults.standard.stringArray(forKey: "ownerRoles") ?? ["BEAU"] {
        didSet { UserDefaults.standard.set(ownerRoles, forKey: "ownerRoles"); pipeline.ownerCharacters = Set(ownerRoles.map { $0.uppercased() }) }
    }
    @Published var lastError: String?
    @Published var llmStatus: String = "checking…"
    private var runningJobs: Set<String> = []

    init() {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("JarvisStudio", isDirectory: true)
        // Fatal here is deliberate: without its local database the app cannot do anything safely.
        store = try! ProjectStore(rootDirectory: root)
        queue = JobQueue(store: store)
        forge = SkillForge(store: store)
        gate = NetworkGate(store: store, airplaneMode: true)
        models = ModelRegistry(modelsDirectory: root.appendingPathComponent("Models", isDirectory: true))
        pipeline = ProductionPipeline(store: store, queue: queue, services: MediaServices(), ownerCharacters: ["BEAU"])
        assistant = JarvisAssistant(store: store, forge: forge, queue: queue, llm: nil)
        pipeline.ownerCharacters = Set(ownerRoles.map { $0.uppercased() })
        pipeline.services = AppleMediaServices.make(store: store)
        excludeFromCloudBackup(root)
    }

    func launch() async {
        do {
            try BuiltinTools.register(in: forge)
            try BuiltinTools.registerServices(in: forge, store: store, pipeline: pipeline)
            try AppleTools.register(in: forge, store: store)
            let recovered = try queue.recoverInterruptedJobs()
            if !recovered.isEmpty { lastError = "Recovered \(recovered.count) interrupted job(s); they will resume from their last checkpoint." }
            if try store.projects().isEmpty, let content = Bundle.main.url(forResource: "SynchronisedMotion-UnderTheMistletoe", withExtension: nil) {
                let r = try SynchronisedMotionTemplate.install(into: store, contentDirectory: content, ownerCharacters: ownerRoles)
                selectedProjectID = r.project.id
            }
            assistant.llm = LocalModels.bestLanguageModel()
            llmStatus = LocalModels.languageModelStatus()
            refresh()
            for id in recovered { runJob(id) }
        } catch { lastError = "\(error)" }
    }

    func refresh() {
        projects = (try? store.projects()) ?? []
        if selectedProjectID == nil { selectedProjectID = projects.first?.id }
        if let p = selectedProjectID {
            dashboard = try? ProductionDashboard.compute(store: store, queue: queue, projectID: p)
            jobs = (try? queue.jobs(projectID: p)) ?? []
            if let proj = try? store.fetch(Project.self, id: p) { mode = proj.mode }
        }
    }

    var selectedProject: Project? { selectedProjectID.flatMap { try? store.fetch(Project.self, id: $0) } }

    /// Runs a job off the main thread; every step is checkpointed by JobQueue.
    func runJob(_ id: String) {
        guard !runningJobs.contains(id) else { return }
        runningJobs.insert(id)
        let queue = self.queue
        Task.detached(priority: .userInitiated) {
            _ = try? queue.run(id)
            await MainActor.run { self.runningJobs.remove(id); self.refresh() }
        }
    }

    func beginProduction() {
        guard let p = selectedProjectID else { return }
        do { let j = try pipeline.begin(projectID: p); runJob(j.id) } catch { lastError = "\(error)" }
        refresh()
    }

    func control(_ job: JobRecord, _ action: String) {
        do {
            switch action {
            case "pause": try queue.pause(job.id)
            case "resume": if job.state == .needsUser { try queue.resolveManualIntervention(job.id, note: "owner resumed") } else { try queue.resume(job.id) }; runJob(job.id)
            case "cancel": try queue.cancel(job.id)
            case "retry": try queue.retry(job.id); runJob(job.id)
            default: break
            }
        } catch { lastError = "\(error)" }
        refresh()
    }

    func setMode(_ m: ProductionMode) {
        guard var p = selectedProject else { return }
        p.mode = m; try? store.save(p); mode = m
    }

    func prepareForBackground() {
        // Running steps keep their checkpoint; a killed process is recovered at next launch.
        try? store.backup(to: store.rootDirectory.appendingPathComponent("Backups/latest.sqlite"))
    }

    private func excludeFromCloudBackup(_ url: URL) {
        var u = url
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try? u.setResourceValues(values)
    }
}
