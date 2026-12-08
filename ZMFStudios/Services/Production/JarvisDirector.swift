import Foundation
import SwiftData
import UIKit
import AVFoundation

/// J.A.R.V.I.S. — the central local director. Coordinates departments through a deterministic workflow,
/// one model at a time, with checkpoints, thermal gating and truthful capability reporting.
@Observable
@MainActor
final class JarvisDirector {
    let models = ModelRegistry()
    let device = DeviceMonitor()
    var activeJobTitle: String?
    var activeProgress: Double = 0
    var activeStatus: String = ""
    var lastError: String?
    var messages: [String] = []
    var imageModelWarm = false
    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var currentTask: Task<Void, Never>?
    @ObservationIgnored private var diffusion: DiffusionImageEngine?

    var languageEngine: any LanguageEngine { LanguageEngineRouter.best() }

    func bootstrap(container: ModelContainer) async {
        self.container = container
        let ctx = container.mainContext
        // Crash / interruption recovery: anything left "running" becomes "interrupted" and can be resumed.
        let jobs = (try? ctx.fetch(FetchDescriptor<RenderJob>())) ?? []
        for j in jobs where j.jobStatus == .running {
            j.status = JobStatus.interrupted.rawValue
            j.log += "\nInterrupted (app closed or iOS suspended the task). Resume from step \(j.completedSteps + 1)."
        }
        try? ctx.save()
        say("J.A.R.V.I.S. online. Language engine: \(languageEngine.name).")
        prewarmImageModel()
    }

    /// Loads (and on first launch, compiles for the Neural Engine) the image model in the background, so the first
    /// headshot or storyboard doesn't wait for it. Skipped in Low Power Mode or when the iPhone is warm.
    func prewarmImageModel() {
        guard let engine = diffusionEngine(), !engine.isLoaded, device.canRunHeavyJob, !LlamaRuntime.shared.isLoaded,
              !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        imageModelWarm = false
        Task.detached(priority: .utility) { [weak self] in
            let start = Date()
            let ok = (try? engine.load()) != nil
            let secs = Date().timeIntervalSince(start)
            await MainActor.run {
                self?.imageModelWarm = ok
                if ok { self?.say(String(format: "Image model ready (warmed up in %.0f s).", secs)) }
            }
        }
    }

    func say(_ s: String) {
        messages.append(s)
        if messages.count > 50 { messages.removeFirst() }
    }

    func profile(_ ctx: ModelContext) -> PerformanceProfile {
        let s = try? ctx.fetch(FetchDescriptor<Studio>()).first
        return PerformanceProfile(rawValue: s?.performanceProfile ?? "") ?? .balanced
    }

    var isBusy: Bool { currentTask != nil }

    func cancel() {
        currentTask?.cancel()
        currentTask = nil
        activeJobTitle = nil
    }

    // MARK: Screenplay

    func runScreenplay(for production: Production, context: ModelContext, resume job: RenderJob? = nil) {
        guard currentTask == nil else { say("Busy — one heavy job at a time keeps memory and heat in check."); return }
        let job = job ?? {
            let j = RenderJob(kind: "screenplay", title: "Screenplay: \(production.title)", productionTitle: production.title, totalSteps: ScreenplayPipeline.Stage.allCases.count)
            context.insert(j)
            return j
        }()
        prepareForLanguage()
        let pipeline = ScreenplayPipeline(production: production, context: context, engine: languageEngine, profile: profile(context))
        pipeline.onProgress = { [weak self] p, s in
            self?.activeProgress = p
            self?.activeStatus = s
        }
        activeJobTitle = job.title
        currentTask = Task { [weak self] in
            do {
                try await pipeline.run(job: job)
                let n = ShotPlanner.planProduction(production, context: context, wardrobe: (try? context.fetch(FetchDescriptor<WardrobeItem>())) ?? [])
                self?.say("Screenplay complete for \(production.title). \(n) shots planned.")
                Haptics.success()
                if UserDefaults.standard.bool(forKey: AutoFilmDirector.autoFilmKey), let self {
                    self.activeJobTitle = "Filming: \(production.title)"
                    let report = try await AutoFilmDirector.makeMovie(production: production, jarvis: self, context: context) { p, s in
                        self.activeProgress = p
                        self.activeStatus = s
                    }
                    self.say(report)
                    Haptics.success()
                }
            } catch is CancellationError {
                job.status = JobStatus.paused.rawValue
                self?.say("Paused. Resume anytime from \(ScreenplayPipeline.Stage(rawValue: job.completedSteps)?.title ?? "the last checkpoint").")
            } catch {
                job.status = JobStatus.failed.rawValue
                job.log += "\n\(error.localizedDescription)"
                self?.lastError = error.localizedDescription
            }
            try? context.save()
            self?.currentTask = nil
            self?.activeJobTitle = nil
        }
    }

    // MARK: Images (Core ML diffusion)

    func diffusionEngine() -> DiffusionImageEngine? {
        guard let m = models.diffusionModel, let folder = models.folder(for: m) else { return nil }
        if diffusion?.modelFolder != folder { diffusion = DiffusionImageEngine(modelFolder: folder) }
        return diffusion
    }

    func unloadHeavyModels() {
        if let engine = diffusion { Task.detached(priority: .utility) { engine.unload() } }
        LlamaRuntime.shared.unload()
        imageModelWarm = false
        say("Unloaded image and language models to free memory.")
    }

    /// One big model in memory at a time: the writer and the image model take turns.
    func prepareForLanguage() {
        guard LlamaEngine.isAvailable, let engine = diffusion, engine.isLoaded else { return }
        Task.detached(priority: .utility) { engine.unload() }
        imageModelWarm = false
    }

    func prepareForImages() {
        if LlamaRuntime.shared.isLoaded { LlamaRuntime.shared.unload() }
    }

    /// Generates a real image locally. Returns nil with an explanation if no model is installed.
    func generateImage(prompt: String, negative: String = PromptBuilder.liveActionNegative, reference: UIImage? = nil,
                       strength: Float = 0.55, seed: UInt32 = UInt32.random(in: 1...UInt32.max), context: ModelContext) async -> (UIImage?, String) {
        guard let engine = diffusionEngine() else {
            return (nil, "No text-to-image model installed. Import a Core ML Stable Diffusion folder in Model Manager.")
        }
        guard device.canRunHeavyJob else { return (nil, "Device is too hot (\(device.thermalLabel)). Let it cool, then retry.") }
        prepareForImages()
        let steps = profile(context).diffusionSteps
        activeJobTitle = "Generating image"
        activeStatus = engine.isLoaded ? "Starting…" : "Loading image model (first image only)…"
        let started = Date()
        defer { activeJobTitle = nil }
        let refCG = reference?.cgImage.flatMap { Self.squareCrop($0, side: 512) }
        let result: Result<[CGImage], Error> = await Task.detached(priority: .userInitiated) {
            do {
                let imgs = try engine.generate(prompt: prompt, negativePrompt: negative, steps: steps, seed: seed, startingImage: refCG, strength: strength) { step, total in
                    Task { @MainActor in
                        self.activeProgress = Double(step) / Double(max(1, total))
                        self.activeStatus = "Diffusion step \(step)/\(total)"
                    }
                    return !Task.isCancelled
                }
                return .success(imgs)
            } catch { return .failure(error) }
        }.value
        device.refresh()
        switch result {
        case .success(let imgs):
            guard let cg = imgs.first else { return (nil, "The safety checker rejected the image. Try a different prompt.") }
            imageModelWarm = true
            return (UIImage(cgImage: cg), String(format: "Generated locally in %.1f s · %d steps · seed %u", Date().timeIntervalSince(started), steps, seed))
        case .failure(let e):
            return (nil, "Generation failed: \(e.localizedDescription)")
        }
    }

    /// Generates each actor's canonical headshot from its fixed seed + prompt DNA (deterministic → consistent identity).
    func generateHeadshots(for actors: [DigitalActor], context: ModelContext) async -> String {
        var made = 0
        for a in actors {
            guard ConsentGuard.check(a, for: .likeness).allowed else { continue }
            let (img, msg) = await generateImage(prompt: PromptBuilder.headshot(for: a), seed: UInt32(truncatingIfNeeded: a.visualSeed), context: context)
            guard let img, let f = MediaStore.saveJPEG(img) else { return "Stopped after \(made): \(msg)" }
            let r = ActorReference(kind: .candidate, fileName: f)
            r.approved = true
            r.note = "Canonical headshot · generated on-device · seed \(a.visualSeed)"
            r.faceDetected = img.cgImage.map { QualityAnalyzer.faceObservation($0) != nil } ?? false
            r.actor = a
            context.insert(r)
            a.headshotFile = f
            made += 1
            try? context.save()
        }
        return "Generated \(made) headshot(s) locally. Same seed + DNA always reproduces the same actor."
    }

    nonisolated static func squareCrop(_ img: CGImage, side: Int) -> CGImage? {
        let s = min(img.width, img.height)
        guard let cropped = img.cropping(to: CGRect(x: (img.width - s) / 2, y: (img.height - s) / 2, width: s, height: s)) else { return nil }
        let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        ctx?.interpolationQuality = .high
        ctx?.draw(cropped, in: CGRect(x: 0, y: 0, width: side, height: side))
        return ctx?.makeImage()
    }

    // MARK: Benchmarks (TEST 21)

    func benchmarkLanguage() async -> String {
        let engine = languageEngine
        guard engine.isGenerative else { return "No generative language model available on this device." }
        let start = Date()
        do {
            let out = try await engine.generate(system: "You are terse.", prompt: "Write one sentence describing an indoor swimming pool at dawn.", maxTokens: 60, temperature: 0.3)
            let secs = Date().timeIntervalSince(start)
            let words = TextUtils.wordCount(out)
            return String(format: "%@: %.1f s for %d words (~%.1f words/s). Output: %@", engine.name, secs, words, Double(words) / max(0.01, secs), out)
        } catch {
            return "Benchmark failed: \(error.localizedDescription)"
        }
    }

    func benchmarkDiffusion(context: ModelContext) async -> String {
        guard var m = models.diffusionModel else { return "No image model installed." }
        let start = Date()
        let (img, msg) = await generateImage(prompt: "cinematic photo of an empty indoor swimming pool, morning light", seed: 42, context: context)
        let secs = Date().timeIntervalSince(start)
        guard img != nil else { return "Benchmark failed: \(msg)" }
        m.benchmarkSeconds = secs
        m.benchmarkNote = "\(profile(context).diffusionSteps) steps, 512×512"
        m.verifiedDevice = device.deviceModel
        models.upsert(m)
        return String(format: "Image model verified on %@: %.1f s per 512×512 image (%d steps).", device.deviceModel, secs, profile(context).diffusionSteps)
    }

    // MARK: Director commands

    /// Interprets natural-language director notes into concrete, local edits. Only the targeted shot/scene is changed.
    func applyDirectorNote(_ note: String, to shot: Shot, context: ModelContext) async -> String {
        let n = note.lowercased()
        var changes: [String] = []
        if n.contains("emotional") { shot.action += " (play it more emotionally: let the silence land, eyes glassy)"; if shot.type != .extremeCloseUp { shot.shotType = ShotType.closeUp.rawValue; shot.lens = ShotType.closeUp.lens }; changes.append("tightened to close-up, emotional direction added") }
        if n.contains("camera angle") || n.contains("angle") {
            let all = ShotType.allCases
            let next = all[(all.firstIndex(of: shot.type)! + 1) % all.count]
            shot.shotType = next.rawValue; shot.lens = next.lens
            changes.append("camera changed to \(next.rawValue)")
        }
        if n.contains("early morning") || n.contains("morning") { shot.lighting = "soft early-morning light, low warm sun, gentle haze"; changes.append("lighting → early morning") }
        if n.contains("night") { shot.lighting = "low-key night lighting, practical sources"; changes.append("lighting → night") }
        if n.contains("original face") || n.contains("keep the actor") { shot.cameraDirection += " [identity lock: use approved reference only]"; changes.append("identity lock on approved reference") }
        if n.contains("reaction shot"), let scene = shot.scene {
            let r = Shot(code: shot.code + "R", order: shot.order, type: .reaction)
            r.actorNames = Array(shot.actorNames.dropFirst().prefix(1))
            r.action = "Reaction to: \(shot.dialogue.prefix(60))"
            r.lighting = shot.lighting
            r.wardrobeNote = shot.wardrobeNote
            r.intendedSeconds = 1.8
            for s in scene.shots where s.order > shot.order { s.order += 1 }
            r.order = shot.order + 1
            r.scene = scene
            context.insert(r)
            changes.append("reaction shot \(r.code) added")
        }
        if n.contains("redo") || n.contains("again") {
            for t in shot.takes where t.approved { t.approved = false; t.blooperCandidate = true }
            shot.status = ShotStatus.planned.rawValue
            changes.append("approved take released (kept for blooper reel); shot needs a new take")
        }
        if n.contains("natural") && !shot.dialogue.isEmpty {
            if engine_isGenerative, let rewritten = try? await languageEngine.generate(system: "You rewrite screen dialogue to sound natural and spoken. Keep meaning. Return only the line.", prompt: shot.dialogue, maxTokens: 120, temperature: 0.7) {
                shot.dialogue = rewritten.trimmingCharacters(in: .whitespacesAndNewlines)
                changes.append("dialogue rewritten by \(languageEngine.name)")
            } else {
                changes.append("no local language model — edit the line manually")
            }
        }
        if n.contains("christmas") {
            shot.lighting += ", warm fairy lights, falling snow outside windows"
            shot.wardrobeNote += " + winter knitwear"
            changes.append("Christmas romance treatment (lighting + wardrobe)")
        }
        try? context.save()
        return changes.isEmpty ? "No matching direction recognised. Try: more emotional, change the camera angle, early morning, add a reaction shot, redo, natural dialogue, Christmas." : "Applied to \(shot.code): " + changes.joined(separator: "; ") + "."
    }

    private var engine_isGenerative: Bool { languageEngine.isGenerative }
}
