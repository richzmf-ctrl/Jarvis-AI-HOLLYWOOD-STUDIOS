import Foundation
import SwiftData
import UIKit
import BackgroundTasks

/// User limits for the autonomous department. Persisted on-device.
struct AutonomousSettings: Codable, Equatable {
    var enabled = false
    var paused = false
    var maxStorageGB: Double = 8
    var maxProductionsPerPhase = 3
    var maxActiveProductions = 1
    var storyboardFramesPerProduction = 6
    var minimumQuality: Double = 0.55
    var onlyWhileCharging = false
    var allowNewFictionalActors = true
    var allowPhaseGeneration = true
    // Consent restrictions that cannot be relaxed: autonomous work only uses fictional / consenting actors
    // and never touches third-party or unverified-rights material.
    var fictionalOrConsentingActorsOnly: Bool { true }
    var thirdPartyAllowed: Bool { false }

    static let key = "zmf.autonomous.settings"
    static func load() -> AutonomousSettings {
        guard let d = UserDefaults.standard.data(forKey: key), let s = try? JSONDecoder().decode(AutonomousSettings.self, from: d) else { return .init() }
        return s
    }
    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key) }
}

/// The 20 autonomous capabilities, mapped to what this build can really do on an iPhone.
enum AutonomousCapability: Int, CaseIterable, Identifiable {
    case ideas = 1, genres, characters, fictionalActors, casting, screenplays, schedules, storyboards, rendering, editing
    case evaluation, careerXP, promo, zmfPlus, omniRegistration, sequels, expandUniverse, phases, crossovers, continuity
    var id: Int { rawValue }
    var title: String {
        ["Develop original production ideas", "Select genres", "Create original characters", "Create fictional digital actors",
         "Cast existing approved actors", "Generate screenplays", "Develop production schedules", "Generate storyboards",
         "Execute supported local rendering tasks", "Edit available completed footage", "Evaluate performances",
         "Update actor career experience", "Generate promotional materials", "Register completed productions in ZMF+",
         "Register every production in the Omniverse", "Develop sequels and spin-offs", "Expand the cinematic universe",
         "Create future phases and sagas", "Develop crossover events", "Maintain canonical continuity"][rawValue - 1]
    }
    /// Honest description of how it is done (or why it is limited).
    var how: String {
        switch self {
        case .ideas, .screenplays: return "Apple on-device Foundation Model when available; otherwise the rule-based Structured Draft Engine (labelled, not AI)."
        case .storyboards, .promo: return "Bundled Core ML Stable Diffusion on the Neural Engine — stills and posters only."
        case .rendering: return "Films shots on the ZMF virtual stage: cast performers (2.5D, from approved references), generated or CGI sets, VFX, SFX and cloned-voice dialogue — real video, labelled as virtual-production renders. No photoreal video model runs on iPhone, so no live-action footage is invented."
        case .editing: return "Assembles cuts that report exactly how many shots are live action and how many are virtual-production renders. Shots with neither stay slates."
        case .evaluation: return "Measured image/audio quality (Vision, signal analysis) — separate from XP."
        case .zmfPlus: return "Listed as In Development with storyboards and poster; never shown as a finished film without footage."
        case .fictionalActors: return "Original fictional actors only (no real-person likeness)."
        case .casting: return "Fictional or consenting actors only; consent is re-checked before every use."
        default: return "Rule-based on-device planning."
        }
    }
}

/// Stages of one autonomous production. Each stage is checkpointed in a RenderJob so work resumes after suspension.
enum AutonomousStage: Int, CaseIterable {
    case idea = 0, cast, register, screenplay, continuity, schedule, storyboards, promo, evaluate, list, expand
    var title: String {
        ["Develop idea & genre", "Characters, actors & casting", "Omniverse registration", "Screenplay", "Continuity check",
         "Production schedule (shot plan)", "Storyboards & virtual-production filming", "Poster & promotional still", "Evaluate & career XP", "Register in ZMF+", "Expand: sequels, phases, crossovers"][rawValue]
    }
}

@Observable
@MainActor
final class AutonomousStudio {
    static let shared = AutonomousStudio()
    static let bgIdentifier = "com.zmfhollywood.studios.autonomous"

    private var storedSettings = AutonomousSettings.load()
    var settings: AutonomousSettings {
        get { storedSettings }
        set { storedSettings = newValue; newValue.save() }
    }
    var status = "Idle"
    var log: [String] = []
    var isWorking = false
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored weak var jarvis: JarvisDirector?
    @ObservationIgnored var container: ModelContainer?

    private func note(_ s: String) {
        log.insert("\(Date().formatted(date: .omitted, time: .shortened))  \(s)", at: 0)
        if log.count > 200 { log.removeLast() }
        status = s
    }

    // MARK: Lifecycle

    func attach(container: ModelContainer, jarvis: JarvisDirector) {
        self.container = container
        self.jarvis = jarvis
        if settings.enabled && !settings.paused { start() }
    }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while let self, !Task.isCancelled, self.settings.enabled, !self.settings.paused {
                let worked = await self.step()
                try? await Task.sleep(nanoseconds: worked ? 2_000_000_000 : 60_000_000_000)
            }
            self?.loop = nil
            self?.isWorking = false
        }
        scheduleBackground()
    }

    func stop() { loop?.cancel(); loop = nil; isWorking = false }

    func setPaused(_ p: Bool) {
        settings.paused = p
        if p { stop(); note("Paused by director.") } else if settings.enabled { start() }
    }

    // MARK: Guards

    func blockReason() -> String? {
        guard let jarvis else { return "Not attached." }
        jarvis.device.refresh()
        if !jarvis.device.canRunHeavyJob { return "Waiting: device is \(jarvis.device.thermalLabel)." }
        if jarvis.isBusy || jarvis.activeJobTitle != nil { return "Waiting: another job is running." }
        if settings.onlyWhileCharging {
            UIDevice.current.isBatteryMonitoringEnabled = true
            let st = UIDevice.current.batteryState
            if st != .charging && st != .full { return "Waiting: only runs while charging." }
        }
        let usedGB = Double(MediaStore.folderSize(MediaStore.root)) / 1_073_741_824
        if usedGB >= settings.maxStorageGB { return String(format: "Storage limit reached (%.1f / %.1f GB). Raise the limit or free space.", usedGB, settings.maxStorageGB) }
        return nil
    }

    // MARK: Work loop

    /// Performs at most one stage. Returns true if work was done.
    @discardableResult
    func step() async -> Bool {
        guard let container else { return false }
        let ctx = container.mainContext
        if let reason = blockReason() { status = reason; return false }
        isWorking = true
        defer { isWorking = false }
        OmniverseSeeder.ensureFounded(ctx)

        let jobs = (try? ctx.fetch(FetchDescriptor<RenderJob>(predicate: #Predicate { $0.kind == "autonomous" }))) ?? []
        let active = jobs.filter { [JobStatus.queued, .running, .interrupted, .paused].contains($0.jobStatus) }
        if let job = active.sorted(by: { $0.createdAt < $1.createdAt }).first {
            await advance(job, ctx)
            return true
        }
        // Nothing in progress: start a new production if limits allow.
        let phase = Omni.currentPhase(ctx)
        let autoThisPhase = Omni.productions(ctx).filter { $0.isAutonomous && $0.phaseNumber == phase }.count
        if autoThisPhase >= settings.maxProductionsPerPhase {
            if settings.allowPhaseGeneration && !Omni.phases(ctx).contains(where: { $0.number > phase }) {
                let next = PhaseGenerator.generateNext(ctx)
                note("Phase limit reached. Planned \(next.title) (not activated — the director decides when it begins).")
                return true
            }
            status = "Production limit for this phase reached (\(autoThisPhase)/\(settings.maxProductionsPerPhase))."
            return false
        }
        guard active.count < settings.maxActiveProductions else { return false }
        let p = await developIdea(ctx)
        let job = RenderJob(kind: "autonomous", title: "Autonomous: \(p.title)", productionTitle: p.title, totalSteps: AutonomousStage.allCases.count)
        job.checkpointData = Data(p.uid.uuidString.utf8)
        job.completedSteps = AutonomousStage.cast.rawValue
        job.status = JobStatus.queued.rawValue
        ctx.insert(job)
        try? ctx.save()
        note("New production in development: \(p.title) (\(p.genres.joined(separator: "/"))).")
        return true
    }

    func production(for job: RenderJob, _ ctx: ModelContext) -> Production? {
        guard let s = String(data: job.checkpointData, encoding: .utf8), let id = UUID(uuidString: s) else { return nil }
        return (try? ctx.fetch(FetchDescriptor<Production>(predicate: #Predicate { $0.uid == id })))?.first
    }

    private func advance(_ job: RenderJob, _ ctx: ModelContext) async {
        guard let p = production(for: job, ctx), let stage = AutonomousStage(rawValue: job.completedSteps) else {
            job.status = JobStatus.done.rawValue; try? ctx.save(); return
        }
        job.status = JobStatus.running.rawValue
        status = "\(p.title): \(stage.title)"
        var proceed = true
        switch stage {
        case .idea: break
        case .cast: castProduction(p, ctx)
        case .register:
            UniverseRegistrar.register(p, ctx)
            note("\(p.title) registered as \(p.omniCode) in \(p.universeCode) · \(p.registrationClass).")
        case .screenplay:
            proceed = await writeScreenplay(p, ctx)
        case .continuity:
            let report = OmniContinuity.check(p, ctx)
            OmniContinuity.record(report, ctx)
            if !report.blockers.isEmpty {
                // Autonomous mode never rewrites canon. It parks the production for the director.
                job.status = JobStatus.paused.rawValue
                job.log += "\nContinuity blockers — waiting for the director: " + report.blockers.map(\.detail).joined(separator: " | ")
                note("\(p.title) needs director review: \(report.blockers.count) canon conflict(s). Resolve them in the Omniverse.")
                try? ctx.save()
                return
            }
            if let rev = p.latestScreenplay { rev.note += "\nOmniverse continuity: passed (\(report.issues.count) note(s))." }
        case .schedule:
            let n = ShotPlanner.planProduction(p, context: ctx, wardrobe: (try? ctx.fetch(FetchDescriptor<WardrobeItem>())) ?? [])
            p.status = ProductionStatus.preProduction.rawValue
            note("\(p.title): \(n) shots scheduled.")
        case .storyboards:
            proceed = await storyboard(p, ctx)
            if proceed { proceed = await filmVirtual(p, ctx) }
        case .promo:
            await poster(p, ctx)
        case .evaluate:
            evaluate(p, ctx)
        case .list:
            // Honest status: without filmed footage it is In Development, never "released".
            let shots = p.allShots
            let live = shots.filter { s in s.takes.contains { $0.kind.isLiveAction } }
            let covered = shots.filter { s in s.takes.contains { $0.kind.coversShot } }
            if !shots.isEmpty && live.count == shots.count {
                note("\(p.title): every shot has real footage — ready for the editor to assemble a cut.")
            } else if !shots.isEmpty && covered.count == shots.count {
                note("\(p.title): every shot is covered (\(live.count) live-action, \(covered.count - live.count) virtual-production renders) — ready for a labelled virtual-production cut.")
            } else {
                note("\(p.title) listed in ZMF+ as In Development (\(live.count) live-action + \(covered.count - live.count) rendered of \(shots.count) shots). No finished film is claimed.")
            }
        case .expand:
            expand(after: p, ctx)
        }
        guard proceed else { job.status = JobStatus.interrupted.rawValue; try? ctx.save(); return }
        job.completedSteps = stage.rawValue + 1
        job.progress = Double(job.completedSteps) / Double(job.totalSteps)
        job.updatedAt = Date()
        if job.completedSteps >= AutonomousStage.allCases.count { job.status = JobStatus.done.rawValue }
        try? ctx.save()
    }

    // MARK: Stages

    static let genreSets: [[String]] = [["Sports", "Drama"], ["Romance", "Comedy"], ["Family", "Drama"], ["Mystery", "Thriller"],
                                        ["Fantasy", "Adventure"], ["Science Fiction", "Drama"], ["Horror"], ["Superhero", "Action"]]

    func developIdea(_ ctx: ModelContext) async -> Production {
        let studio = try? ctx.fetch(FetchDescriptor<Studio>()).first
        // Prefer greenlighting a planned slate entry (sequels / spin-offs / origins) over inventing.
        if let phase = Omni.phases(ctx).first(where: { $0.number == Omni.currentPhase(ctx) }),
           let entry = phase.slate.first(where: { $0.hasPrefix("PLANNED: ") && !$0.contains("crossover") && !$0.contains("Marvel") && !$0.contains("Once Upon") }),
           let p = PhaseGenerator.greenlight(entry, in: phase, ctx), !p.rightsStatus.isRestricted {
            p.isAutonomous = true
            p.storyPrompt = p.storyPrompt.isEmpty ? "\(p.title): continue the story of \(p.universeName) in its own genre (\(p.genres.joined(separator: ", ")))." : p.storyPrompt
            p.episodeCount = p.productionFormat == .series ? 3 : 1
            p.targetMinutes = p.productionFormat == .series ? 22 : 30
            return p
        }
        let preferred = studio?.preferredGenres ?? []
        let genres = Self.genreSets.first { !Set($0).isDisjoint(with: Set(preferred)) && Bool.random() } ?? Self.genreSets.randomElement()!
        var title = "Untitled \(genres[0]) Project"
        var logline = TemplateIdeas.logline(for: genres)
        let engine = LanguageEngineRouter.best()
        if engine is AppleOnDeviceEngine,
           let out = try? await engine.generate(system: "You are a film studio development executive. Reply in exactly two lines: TITLE: <title> and LOGLINE: <one sentence>. Original story, no existing franchises.",
                                                prompt: "Pitch an original live-action \(genres.joined(separator: " ")) production.", maxTokens: 120, temperature: 0.9) {
            for line in out.components(separatedBy: .newlines) {
                if line.uppercased().hasPrefix("TITLE:") { title = line.dropFirst(6).trimmingCharacters(in: .whitespaces.union(.init(charactersIn: "\"*"))) }
                if line.uppercased().hasPrefix("LOGLINE:") { logline = line.dropFirst(8).trimmingCharacters(in: .whitespaces) }
            }
        } else {
            title = TemplateIdeas.title(for: genres)
        }
        let p = Production(title: title, format: .short)
        p.genres = genres
        p.logline = logline
        p.storyPrompt = logline
        p.targetMinutes = 12
        p.episodeCount = 1
        p.isAutonomous = true
        p.synopsis = "Developed by J.A.R.V.I.S. Autonomous Studio (\(engine.name))."
        ctx.insert(p)
        for (i, ch) in TemplateIdeas.characters(for: genres).enumerated() {
            let c = StoryCharacter(name: ch.0, role: i < 2 ? .lead : .supporting, summary: ch.1)
            c.ageRange = ch.2
            c.production = p
            ctx.insert(c)
        }
        return p
    }

    func castProduction(_ p: Production, _ ctx: ModelContext) {
        var actors = ((try? ctx.fetch(FetchDescriptor<DigitalActor>())) ?? []).filter { a in
            !a.isRealPersonLikeness || (a.consent.map { !$0.isRevoked && $0.likenessAllowed && $0.voiceSynthesisAllowed } ?? false)
        }
        if p.characters.isEmpty {
            for (i, ch) in TemplateIdeas.characters(for: p.genres).enumerated() {
                let c = StoryCharacter(name: ch.0, role: i < 2 ? .lead : .supporting, summary: ch.1)
                c.ageRange = ch.2; c.production = p; ctx.insert(c)
            }
        }
        var used = Set(p.characters.compactMap { $0.actor?.uid })
        for role in p.characters where role.actor == nil && role.role != .background {
            var best = CastingDirector.recommend(for: role, actors: actors.filter { !used.contains($0.uid) }, genres: p.genres).first?.actor
            if best == nil && settings.allowNewFictionalActors {
                let a = TemplateIdeas.newFictionalActor(for: role, ctx)
                actors.append(a)
                best = a
                note("Created fictional actor \(a.displayName) for the role of \(role.name.capitalized).")
            }
            if let a = best { role.actor = a; used.insert(a.uid) }
        }
        try? ctx.save()
    }

    func writeScreenplay(_ p: Production, _ ctx: ModelContext) async -> Bool {
        guard let jarvis else { return false }
        let job = RenderJob(kind: "screenplay", title: "Screenplay: \(p.title)", productionTitle: p.title, totalSteps: ScreenplayPipeline.Stage.allCases.count)
        ctx.insert(job)
        let pipeline = ScreenplayPipeline(production: p, context: ctx, engine: jarvis.languageEngine, profile: jarvis.profile(ctx))
        pipeline.onProgress = { [weak self] _, s in self?.status = "\(p.title): \(s)" }
        do {
            try await pipeline.run(job: job)
            note("Screenplay drafted for \(p.title) (\(jarvis.languageEngine.name)).")
            return true
        } catch {
            job.status = JobStatus.failed.rawValue
            note("Screenplay failed for \(p.title): \(error.localizedDescription)")
            return false
        }
    }

    func storyboard(_ p: Production, _ ctx: ModelContext) async -> Bool {
        guard let jarvis, jarvis.models.diffusionModel != nil else { note("No image model in this build — storyboards skipped."); return true }
        let byName = Dictionary(p.characters.compactMap { c in c.actor.map { (c.name.uppercased(), $0) } }, uniquingKeysWith: { a, _ in a })
        let todo = p.allShots.filter { $0.storyboardFile == nil }.prefix(settings.storyboardFramesPerProduction)
        for shot in todo {
            if blockReason() != nil { return false }
            let prompt = PromptBuilder.storyboard(shot: shot, scene: shot.scene, actorsByName: byName)
            let (img, msg) = await jarvis.generateImage(prompt: prompt, seed: UInt32(truncatingIfNeeded: shot.seed), context: ctx)
            if let img, let f = MediaStore.saveJPEG(img) {
                shot.storyboardFile = f
                shot.modelVersion = jarvis.models.diffusionModel?.displayName ?? ""
                if shot.takes.isEmpty { shot.status = ShotStatus.storyboarded.rawValue }
                try? ctx.save()
            } else { note("Storyboard: \(msg)"); return msg.contains("safety") }
        }
        note("\(p.title): storyboards generated on-device.")
        return true
    }

    /// Shots filmed on the virtual stage per production (0 = off). Stored separately so existing settings keep decoding.
    nonisolated static let virtualShotsKey = "zmf.autonomous.virtualShots"
    var virtualShotsPerProduction: Int {
        get { UserDefaults.standard.object(forKey: Self.virtualShotsKey) as? Int ?? 4 }
        set { UserDefaults.standard.set(newValue, forKey: Self.virtualShotsKey) }
    }

    func filmVirtual(_ p: Production, _ ctx: ModelContext) async -> Bool {
        guard let jarvis, virtualShotsPerProduction > 0 else { return true }
        let todo = p.allShots.filter { s in !s.takes.contains { $0.kind.coversShot } }.prefix(virtualShotsPerProduction)
        var filmed = 0
        for shot in todo {
            if blockReason() != nil { return false }
            guard VirtualProductionStudio.blockers(for: shot, in: p).isEmpty else { continue }
            do {
                _ = try await VirtualProductionStudio.film(shot: shot, production: p, options: FilmingOptions.suggested(for: shot), jarvis: jarvis, context: ctx)
                filmed += 1
            } catch {
                note("\(shot.code): \(error.localizedDescription)")
            }
        }
        if filmed > 0 { note("\(p.title): filmed \(filmed) shot(s) on the virtual stage (labelled renders, awaiting director approval).") }
        return true
    }

    func poster(_ p: Production, _ ctx: ModelContext) async {
        let still = p.allShots.compactMap { MediaStore.image($0.storyboardFile) }.first
        let img = TitleRenderer.poster(title: p.title, tagline: p.logline, background: still)
        if let f = MediaStore.saveJPEG(img) { p.posterFile = f }
        try? ctx.save()
        note("\(p.title): poster created\(still == nil ? " (typographic — no still available)" : " from a storyboard still").")
    }

    func evaluate(_ p: Production, _ ctx: ModelContext) {
        var scored = 0, below = 0
        for shot in p.allShots {
            guard let img = MediaStore.image(shot.storyboardFile)?.cgImage else { continue }
            let q = QualityAnalyzer.analyze(image: img, reference: nil)
            if q.overall < settings.minimumQuality { below += 1 }
            scored += 1
        }
        for c in p.characters { if let a = c.actor {
            _ = CareerEngine.grant(to: a, activity: .tableRead, category: .conversation, approved: true, screenSeconds: 30, productionTitle: p.title, context: ctx, studio: nil)
        } }
        note("\(p.title): \(scored) still(s) measured, \(below) below the \(Int(settings.minimumQuality * 100))% quality bar (flagged for the director). Table-read XP only — no performance XP without footage.")
    }

    func expand(after p: Production, _ ctx: ModelContext) {
        guard let phase = Omni.phases(ctx).first(where: { $0.number == p.phaseNumber }) else { return }
        if !p.rightsStatus.isRestricted {
            let next = "PLANNED: " + PhaseGenerator.followUp(for: p, ctx)
            if let future = Omni.phases(ctx).first(where: { $0.number == p.phaseNumber + 1 }) {
                if !future.slate.contains(next) { future.slate.append(next) }
            } else if !phase.seeds.contains(next) {
                phase.seeds.append("Sequel seed: \(next.dropFirst(9))")
            }
        }
        try? ctx.save()
        note("\(p.title): sequel seeded for the next phase.")
    }

    // MARK: Background processing (iOS decides when; nothing runs if the system does not grant time)

    static func registerBackgroundTask() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: bgIdentifier, using: nil) { task in
            guard let task = task as? BGProcessingTask else { return }
            Task { @MainActor in
                let studio = AutonomousStudio.shared
                var done = false
                task.expirationHandler = { done = true }
                for _ in 0..<3 where !done && studio.settings.enabled && !studio.settings.paused {
                    if !(await studio.step()) { break }
                }
                studio.scheduleBackground()
                task.setTaskCompleted(success: true)
            }
        }
    }

    func scheduleBackground() {
        guard settings.enabled && !settings.paused else { return }
        let req = BGProcessingTaskRequest(identifier: Self.bgIdentifier)
        req.requiresExternalPower = settings.onlyWhileCharging
        req.requiresNetworkConnectivity = false
        req.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(req)
    }
}

/// Offline idea templates used when no on-device language model is available. Clearly rule-based.
enum TemplateIdeas {
    static let first = ["Ava", "Jonah", "Mira", "Caleb", "Rosa", "Felix", "Iris", "Silas", "Nadia", "Owen", "Tessa", "Rafael", "June", "Elias", "Priya", "Hugo"]
    static let last = ["Hartwell", "Quinlan", "Moreau", "Castellan", "Brightwater", "Okonkwo", "Lindqvist", "Ferreira", "Ashby", "Kowalczyk", "Delmar", "Strand"]
    static let places: [String: String] = ["Sports": "a small-town rowing club", "Romance": "a seaside bakery", "Family": "a crowded farmhouse",
                                           "Mystery": "a fog-bound island village", "Fantasy": "a forest that rearranges itself", "Science Fiction": "a research station under the ice",
                                           "Horror": "an empty ski lodge", "Superhero": "a city whose lights fail every night"]

    static func title(for genres: [String]) -> String {
        let nouns = ["Tide", "Ember", "Signal", "Harbour", "Thread", "Lantern", "Current", "Orbit", "Hollow", "Crown", "Echo", "Meridian"]
        let adj = ["Quiet", "Last", "Silver", "Hidden", "Second", "Long", "Burning", "Northern", "Borrowed", "Open"]
        return "The \(adj.randomElement()!) \(nouns.randomElement()!)"
    }

    static func logline(for genres: [String]) -> String {
        let place = genres.compactMap { places[$0] }.first ?? "a city on the edge of change"
        switch genres.first ?? "Drama" {
        case "Sports": return "In \(place), two teammates who can't stand each other must win together or lose everything."
        case "Romance": return "In \(place), a stubborn baker and a stranger with a deadline discover that some recipes need two."
        case "Family": return "In \(place), three estranged siblings return for one last harvest and the secret their mother kept."
        case "Mystery": return "In \(place), a ferry captain investigates a disappearance that everyone insists never happened."
        case "Fantasy": return "In \(place), an apprentice mapmaker must chart a path home before the trees forget her name."
        case "Science Fiction": return "At \(place), a crew receives a signal from their own future selves — asking them not to answer."
        case "Horror": return "At \(place), a caretaker realises the guests checking in each night left decades ago."
        case "Superhero": return "In \(place), a night-shift electrician discovers she can hold back the dark — for a price."
        default: return "In \(place), an ordinary person faces an extraordinary choice."
        }
    }

    static func characters(for genres: [String]) -> [(String, String, String)] {
        var used = Set<String>()
        func name() -> String {
            var n = first.randomElement()!
            while used.contains(n) { n = first.randomElement()! }
            used.insert(n)
            return n.uppercased()
        }
        return [(name(), "Protagonist; wants something they're afraid to say out loud.", "20-30"),
                (name(), "Counterpart; challenges the protagonist and changes because of them.", "20-30"),
                (name(), "Mentor figure with a secret.", "45-60")]
    }

    @MainActor
    static func newFictionalActor(for role: StoryCharacter, _ ctx: ModelContext) -> DigitalActor {
        let name = "\(first.randomElement()!) \(last.randomElement()!)"
        let a = DigitalActor(fullName: name, stageName: name, mode: .original)
        let age = CastingDirector.parseAge(role.ageRange) ?? 20...30
        a.playingAgeLow = age.lowerBound; a.playingAgeHigh = age.upperBound
        a.appearance = ["warm expressive eyes", "sharp cheekbones", "open friendly face", "serious steady gaze"].randomElement()!
        a.hair = ["short dark hair", "long auburn hair", "curly black hair", "sandy blond hair", "silver-streaked hair"].randomElement()!
        a.build = ["athletic", "slender", "sturdy", "tall and lean"].randomElement()!
        a.biography = "Original fictional actor created by J.A.R.V.I.S. Autonomous Studio. Not a real person."
        a.promptDNA = "zmf-\(a.actorCode.lowercased())"
        let voices = DemoCast.specs.map(\.key)
        a.demoVoiceResource = "demo_\(voices[abs(a.visualSeed) % voices.count])"
        a.voiceMode = VoiceMode.cloned.rawValue
        let c = ConsentRecord(subjectName: name, grantedBy: "Fictional (autonomous)", isFictional: true)
        c.actor = a
        ctx.insert(a); ctx.insert(c)
        return a
    }
}
