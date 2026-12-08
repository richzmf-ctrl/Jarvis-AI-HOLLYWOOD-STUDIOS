import Foundation
import SwiftData
import UIKit

// MARK: - Reading the production development plan

/// What J.A.R.V.I.S. understood from the uploaded development plan.
struct ProductionBrief: Equatable {
    struct Role: Equatable { var name: String; var role: RoleType; var age: String; var description: String; var appearance: String }
    var title = ""
    var logline = ""
    var format: ProductionFormat = .feature
    var episodes = 1
    var minutes = 20
    var genres: [String] = []
    var premise = ""
    var tone = ""
    var visualStyle = ""
    var aspect: AspectRatioOption = .widescreen
    var characters: [Role] = []
    var locations: [String] = []
    var readBy = ""
}

@MainActor
enum PlanReader {
    static let system = "You are the head of development at a film studio. You read production development plans and extract the facts exactly as written. Never invent a different story. Answer with JSON only."

    /// Reads the whole plan: long plans are condensed chunk by chunk first, so nothing is skipped.
    static func read(_ text: String, engine: any LanguageEngine, progress: (String) -> Void) async -> ProductionBrief {
        var brief = heuristic(text)
        guard engine.isGenerative else { brief.readBy = "Rule-based reader (no language model available)"; return brief }
        let budget = max(3000, engine.promptBudgetCharacters - 2500)
        var material = text
        if text.count > budget {
            let chunks = TextUtils.chunk(text, limit: budget)
            var notes: [String] = []
            for (i, c) in chunks.enumerated() {
                progress("Reading the plan · part \(i + 1) of \(chunks.count)")
                if let n = try? await engine.generate(system: "You condense production documents into dense factual notes. Keep every name, number, character, location, tone and plot point.",
                                                      prompt: "Condense this part of a production development plan into notes (max 250 words):\n\n\(c)", maxTokens: 450, temperature: 0.2) {
                    notes.append(n)
                }
            }
            material = notes.joined(separator: "\n")
            if material.count > budget { material = String(material.prefix(budget)) }
        }
        progress("Understanding the plan")
        let prompt = """
        Production development plan:
        \(material)

        Extract the production. Reply with ONE JSON object with these keys:
        "title", "logline" (one sentence), "format" (series | feature | short | trailer), "episodes" (number), "minutesPerEpisode" (number),
        "genres" (list), "premise" (the story in 4-8 sentences, as the plan describes it), "tone", "visualStyle", "aspect" (16:9 | 2.39:1 | 9:16 | 1:1),
        "characters" (list of {"name","role" (lead|supporting|antagonist|romantic|family|recurring|guest),"age" (e.g. 20-25),"description","appearance"}),
        "locations" (list).
        Use only what the plan says; if something is missing, make a sensible choice that fits the plan.
        """
        guard let answer = try? await engine.generate(system: system, prompt: prompt, maxTokens: 1500, temperature: 0.2),
              let parsed = parse(answer, fallback: brief) else {
            brief.readBy = "Rule-based reader (the language model's answer could not be used)"
            return brief
        }
        var b = parsed
        b.readBy = engine.name
        return b
    }

    static func parse(_ text: String, fallback: ProductionBrief) -> ProductionBrief? {
        guard let s = text.firstIndex(of: "{"), let e = text.lastIndex(of: "}"), s < e,
              let data = String(text[s...e]).data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func str(_ k: String) -> String? { (o[k] as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0.trimmingCharacters(in: .whitespacesAndNewlines) } }
        func num(_ k: String) -> Int? { (o[k] as? NSNumber)?.intValue ?? (o[k] as? String).flatMap { Int($0.filter(\.isNumber)) } }
        var b = fallback
        if let t = str("title") { b.title = t }
        if let l = str("logline") { b.logline = l }
        if let f = str("format") { b.format = format(f) ?? b.format }
        if let n = num("episodes") { b.episodes = min(24, max(1, n)) }
        if let m = num("minutesPerEpisode") ?? num("minutes") { b.minutes = min(120, max(1, m)) }
        if let g = o["genres"] as? [String], !g.isEmpty { b.genres = g.map { $0.capitalized } }
        else if let g = str("genres") { b.genres = g.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).capitalized } }
        if let p = str("premise") { b.premise = p }
        if let t = str("tone") { b.tone = t }
        if let v = str("visualStyle") { b.visualStyle = v }
        if let a = str("aspect") { b.aspect = AspectRatioOption.allCases.first { a.contains($0.rawValue) } ?? b.aspect }
        if let cs = o["characters"] as? [[String: Any]], !cs.isEmpty {
            b.characters = cs.compactMap { c in
                guard let n = (c["name"] as? String)?.trimmingCharacters(in: .whitespaces), !n.isEmpty else { return nil }
                return ProductionBrief.Role(name: n.uppercased(), role: role(c["role"] as? String), age: (c["age"] as? String) ?? ((c["age"] as? NSNumber).map { "\($0.intValue - 2)-\($0.intValue + 2)" } ?? ""),
                                            description: (c["description"] as? String) ?? "", appearance: (c["appearance"] as? String) ?? "")
            }
        }
        if let l = o["locations"] as? [String] { b.locations = l }
        if b.format == .feature && b.minutes < 40 { b.format = .short }
        return b
    }

    static func format(_ s: String) -> ProductionFormat? {
        let t = s.lowercased()
        if t.contains("series") || t.contains("episod") || t.contains("tv") || t.contains("show") { return .series }
        if t.contains("trailer") || t.contains("teaser") { return .trailer }
        if t.contains("short") { return .short }
        if t.contains("feature") || t.contains("film") || t.contains("movie") { return .feature }
        return nil
    }

    static func role(_ s: String?) -> RoleType {
        let t = (s ?? "").lowercased()
        if t.contains("lead") || t.contains("protagonist") || t.contains("main") { return .lead }
        if t.contains("antag") || t.contains("villain") { return .antagonist }
        if t.contains("love") || t.contains("romant") { return .romantic }
        if t.contains("family") || t.contains("mother") || t.contains("father") { return .family }
        if t.contains("recurring") { return .recurring }
        if t.contains("guest") || t.contains("cameo") { return .guest }
        return .supporting
    }

    /// Reads labelled lines ("Title:", "Logline:", "Format:", "Genre:", "Episodes:", "Characters:" …) without any model.
    static func heuristic(_ text: String) -> ProductionBrief {
        var b = ProductionBrief()
        func field(_ names: [String]) -> String? {
            for n in names {
                if let m = TextUtils.matches("(?im)^\\s*(?:#+\\s*)?\\**\(n)\\**\\s*[:\\-–]\\s*(.+)$", in: text).first?[1] {
                    let v = m.trimmingCharacters(in: CharacterSet(charactersIn: " *#\t"))
                    if !v.isEmpty { return v }
                }
            }
            return nil
        }
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        b.title = field(["title", "working title", "project", "production title"]) ?? lines.first.map { String($0.prefix(60)) } ?? "Untitled Production"
        b.logline = field(["logline", "log line", "tagline", "one-liner", "pitch"]) ?? ""
        if let f = field(["format", "type", "medium"]) { b.format = format(f) ?? b.format }
        else if text.lowercased().contains("episode") { b.format = .series }
        if let e = field(["episodes", "number of episodes", "episode count"]), let n = Int(e.filter(\.isNumber).prefix(2)) { b.episodes = max(1, min(24, n)) }
        if let r = field(["runtime", "length", "duration", "episode length", "running time"]), let n = Int(r.filter(\.isNumber).prefix(3)) { b.minutes = max(1, min(120, n)) }
        if b.format == .series && b.episodes < 2 { b.episodes = 6 }
        if b.format == .series && b.minutes == 20 { b.minutes = 30 }
        if let g = field(["genre", "genres"]) { b.genres = g.split(whereSeparator: { ",/&".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces).capitalized }.filter { !$0.isEmpty } }
        if b.genres.isEmpty { b.genres = ["Drama"] }
        b.tone = field(["tone", "mood"]) ?? ""
        b.visualStyle = field(["visual style", "look", "style", "visuals"]) ?? ""
        b.premise = field(["premise", "synopsis", "summary", "story"]) ?? String(text.prefix(1500))
        // Character lines: "NAME (age) – description" or "- Name: description" inside a Characters section.
        if let range = text.range(of: "(?is)characters?\\s*[:\\n](.*?)(\\n\\s*\\n[A-Z][^\\n]{0,40}[:\\n]|$)", options: .regularExpression) {
            let block = String(text[range])
            for m in TextUtils.matches("(?m)^[ \\t]*[-•*\\d.]*[ \\t]*([A-Z][A-Za-z'’\\-]+(?: [A-Z][A-Za-z'’\\-]+)?)[ \\t]*(?:\\(([^)\\n]*)\\))?[ \\t]*[:\\-–—][ \\t]*(.+)$", in: block).prefix(12) {
                let name = m[1].uppercased()
                guard !["CHARACTERS", "CHARACTER", "CAST", "MAIN"].contains(name) else { continue }
                b.characters.append(.init(name: name, role: role(m[3]), age: m[2].filter { $0.isNumber || $0 == "-" }, description: m[3], appearance: ""))
            }
            if let first = b.characters.indices.first, !b.characters.contains(where: { $0.role == .lead }) { b.characters[first].role = .lead }
        }
        b.readBy = "Rule-based reader"
        return b
    }
}

// MARK: - Storyboards with @characters

@MainActor
enum StoryboardArtist {
    /// The shot written the same way as the Film tab: "@MayaRose and @Theo · action".
    static func atPrompt(for shot: Shot) -> String {
        let cast = shot.actorNames.map { "@" + MentionParser.tokenText($0) }.joined(separator: " and ")
        let action = shot.action.isEmpty ? (shot.scene?.summary ?? "") : shot.action
        return [cast, String(action.prefix(160))].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Resolves every @character to the look of the actor who plays them (plus the character's own appearance notes).
    static func imagePrompt(for shot: Shot, production p: Production) -> String {
        var parts = ["film still", "\(shot.type.rawValue.lowercased()) shot"]
        for name in shot.actorNames {
            guard let ch = p.characters.first(where: { $0.name.uppercased() == name.uppercased() }) else { continue }
            var look: [String] = []
            if let a = ch.actor {
                look.append("\(a.playingAgeLow)-\(a.playingAgeHigh) year old")
                look += [a.hair, a.appearance, a.skin, a.build].filter { !$0.isEmpty }
            }
            if !ch.appearanceNeeds.isEmpty { look.append(ch.appearanceNeeds) }
            parts.append("person (\(look.joined(separator: ", ")))")
        }
        if !shot.action.isEmpty { parts.append(String(shot.action.prefix(140))) }
        if let s = shot.scene { parts.append(s.heading.lowercased().replacingOccurrences(of: "int. ", with: "interior ").replacingOccurrences(of: "ext. ", with: "exterior ")) }
        if !shot.lighting.isEmpty { parts.append(shot.lighting) }
        if !p.visualStyle.isEmpty { parts.append(p.visualStyle) }
        parts.append("\(shot.lens) lens, cinematic live-action, photorealistic, color graded")
        return parts.joined(separator: ", ")
    }

    /// Draws one storyboard frame. Single-character shots start from that actor's approved headshot (identity anchor).
    static func draw(_ shot: Shot, production p: Production, jarvis: JarvisDirector, context: ModelContext) async -> String {
        let cast = shot.actorNames.compactMap { n in p.characters.first(where: { $0.name.uppercased() == n.uppercased() })?.actor }
        if let blocked = cast.first(where: { !ConsentGuard.check($0, for: .likeness).allowed }) {
            return "Blocked: \(ConsentGuard.check(blocked, for: .likeness).reason)"
        }
        let anchor = cast.count == 1 ? MediaStore.image(cast[0].headshotFile) : nil
        let canImg2Img = jarvis.models.diffusionModel?.operations.contains("image-to-image") ?? false
        let (img, msg) = await jarvis.generateImage(prompt: imagePrompt(for: shot, production: p), reference: canImg2Img ? anchor : nil,
                                                    strength: 0.72, seed: UInt32(truncatingIfNeeded: shot.seed), context: context)
        if let img, let f = MediaStore.saveJPEG(img) {
            shot.storyboardFile = f
            shot.modelVersion = jarvis.models.diffusionModel?.displayName ?? ""
            if shot.takes.isEmpty { shot.status = ShotStatus.storyboarded.rawValue }
            try? context.save()
        }
        return msg
    }
}

// MARK: - Autopilot

enum AutopilotStage: Int, CaseIterable, Identifiable {
    case development = 0, screenplay, casting, storyboards, design, filming, released
    var id: Int { rawValue }
    var title: String {
        ["Read the development plan", "Write the screenplay", "Cast the characters", "Storyboard every shot",
         "Design VFX, SFX, sets & camera", "Film, edit & export the final cut", "Released on ZMF+"][rawValue]
    }
    var symbol: String {
        ["doc.text.magnifyingglass", "text.book.closed", "person.2.crop.square.stack", "photo.on.rectangle.angled",
         "sparkles", "video.fill", "play.tv"][rawValue]
    }
    /// Stages that stop for the director's approval when their work is done.
    var approval: String? {
        switch self {
        case .development: return "Approve the production brief"
        case .screenplay: return "Approve the screenplay"
        case .casting: return "Approve the cast"
        case .design: return "Approve storyboards & effects"
        case .filming: return "Approve the final cut and release it"
        default: return nil
        }
    }
}

@Observable
@MainActor
final class ProductionAutopilot {
    static let shared = ProductionAutopilot()
    var runningID: UUID?
    var progress: Double = 0
    var status = ""
    var lastError: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored weak var jarvis: JarvisDirector?

    var isRunning: Bool { task != nil }

    func log(_ p: Production, _ s: String) {
        let stamp = Date().formatted(date: .omitted, time: .shortened)
        p.autopilotLog += (p.autopilotLog.isEmpty ? "" : "\n") + "[\(stamp)] " + s
    }

    // MARK: Creating a production from the plan

    func createProduction(planText: String, fileName: String?, book: SourceBook?, rightsConfirmed: Bool, context: ModelContext) -> Production {
        let firstLine = planText.split(separator: "\n").first.map { String($0.prefix(60)) } ?? "New Production"
        let p = Production(title: firstLine.trimmingCharacters(in: .whitespaces).isEmpty ? "New Production" : firstLine, format: .feature)
        p.developmentPlan = planText
        p.planFileName = fileName
        p.autopilotStage = AutopilotStage.development.rawValue
        if let book {
            p.sourceBook = book
            book.rightsConfirmed = rightsConfirmed
            p.adaptationMode = AdaptationMode.cinematic.rawValue
            p.rights = rightsConfirmed ? RightsStatus.licensed.rawValue : RightsStatus.userSource.rawValue
        }
        context.insert(p)
        log(p, "Development plan received (\(TextUtils.wordCount(planText)) words\(fileName.map { " from \($0)" } ?? "")).")
        try? context.save()
        return p
    }

    // MARK: Control

    func start(_ p: Production, context: ModelContext) {
        guard task == nil else { status = "Autopilot is already working on a production."; return }
        guard let jarvis else { status = "J.A.R.V.I.S. is still starting up."; return }
        guard !jarvis.isBusy else { status = "J.A.R.V.I.S. is busy with another job — wait for it to finish."; return }
        if p.autopilotStage < 0 { p.autopilotStage = 0 }
        lastError = nil
        runningID = p.uid
        UIApplication.shared.isIdleTimerDisabled = true
        task = Task { [weak self] in
            await self?.loop(p, jarvis: jarvis, context: context)
            UIApplication.shared.isIdleTimerDisabled = false
            self?.task = nil
            self?.runningID = nil
        }
    }

    func cancel() {
        task?.cancel()
        LlamaRuntime.shared.cancel()
        status = "Pausing after the current step…"
    }

    func approve(_ p: Production, context: ModelContext) {
        guard p.autopilotAwaitingApproval, let stage = AutopilotStage(rawValue: p.autopilotStage) else { return }
        p.autopilotAwaitingApproval = false
        log(p, "✓ Director approved: \(stage.approval ?? stage.title).")
        if stage == .screenplay, let rev = p.revisions.sorted(by: { $0.createdAt > $1.createdAt }).first { rev.approved = true }
        if stage == .filming { release(p, context: context); return }
        p.autopilotStage = stage.rawValue + 1
        try? context.save()
        start(p, context: context)
    }

    /// Throws away this stage's work and does it again.
    func redo(_ p: Production, notes: String, context: ModelContext) {
        guard let stage = AutopilotStage(rawValue: p.autopilotStage), task == nil else { return }
        p.autopilotAwaitingApproval = false
        if !notes.isEmpty { p.customChanges += (p.customChanges.isEmpty ? "" : "\n") + notes }
        switch stage {
        case .development:
            for c in p.characters where c.actor == nil { context.delete(c) }
        case .screenplay:
            for e in p.episodes { context.delete(e) }
            for r in p.revisions { context.delete(r) }
            p.outline = ""
        case .casting:
            for c in p.characters { c.actor = nil }
        case .storyboards, .design:
            for s in p.allShots { s.aiDesign = ""; if stage == .storyboards || !notes.isEmpty { s.storyboardFile = nil } }
            if stage == .design { p.autopilotStage = AutopilotStage.storyboards.rawValue }
        case .filming:
            for s in p.allShots { for t in s.takes where t.kind == .virtualProduction && !t.approved { context.delete(t) } }
        case .released: return
        }
        log(p, "↺ Redo \(stage.title)\(notes.isEmpty ? "" : " — notes: \(notes)").")
        try? context.save()
        start(p, context: context)
    }

    // MARK: The pipeline

    private func loop(_ p: Production, jarvis: JarvisDirector, context: ModelContext) async {
        while let stage = AutopilotStage(rawValue: p.autopilotStage), stage != .released, !p.autopilotAwaitingApproval {
            if Task.isCancelled { status = "Paused at: \(stage.title). Tap Continue to resume."; log(p, "Paused at \(stage.title)."); break }
            guard jarvis.device.canRunHeavyJob else {
                status = "Paused — the iPhone is too warm (\(jarvis.device.thermalLabel)). Let it cool, then tap Continue."
                log(p, status)
                break
            }
            progress = 0
            status = stage.title
            jarvis.activeJobTitle = "Autopilot: \(p.title)"
            do {
                try await run(stage, p, jarvis: jarvis, context: context)
                if stage.approval != nil {
                    p.autopilotAwaitingApproval = true
                    status = "Waiting for your approval: \(stage.approval!)"
                    log(p, "Waiting for approval: \(stage.approval!).")
                    Haptics.success()
                } else {
                    p.autopilotStage = stage.rawValue + 1
                }
                try? context.save()
            } catch is CancellationError {
                status = "Paused at: \(stage.title). Tap Continue to resume."
                log(p, "Paused at \(stage.title).")
                break
            } catch {
                lastError = error.localizedDescription
                status = "Stopped at \(stage.title): \(error.localizedDescription)"
                log(p, "⚠︎ \(stage.title): \(error.localizedDescription)")
                break
            }
        }
        jarvis.activeJobTitle = nil
        try? context.save()
    }

    private func set(_ f: Double, _ s: String) {
        progress = f
        status = s
        jarvis?.activeProgress = f
        jarvis?.activeStatus = s
    }

    private func run(_ stage: AutopilotStage, _ p: Production, jarvis: JarvisDirector, context: ModelContext) async throws {
        switch stage {
        case .development: try await develop(p, jarvis: jarvis, context: context)
        case .screenplay: try await writeScreenplay(p, jarvis: jarvis, context: context)
        case .casting: try await cast(p, jarvis: jarvis, context: context)
        case .storyboards: try await storyboard(p, jarvis: jarvis, context: context)
        case .design: try await design(p, jarvis: jarvis, context: context)
        case .filming: try await film(p, jarvis: jarvis, context: context)
        case .released: break
        }
    }

    // 1 · Development
    private func develop(_ p: Production, jarvis: JarvisDirector, context: ModelContext) async throws {
        jarvis.prepareForLanguage()
        let engine = jarvis.languageEngine
        set(0.05, "Reading the development plan with \(engine.name)")
        var text = p.developmentPlan
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let book = p.sourceBook {
            text = book.sortedChapters.prefix(3).map(\.text).joined(separator: "\n\n")
        }
        let b = await PlanReader.read(text, engine: engine) { s in self.set(0.3, s) }
        try Task.checkCancellation()
        p.title = b.title.isEmpty ? p.title : String(b.title.prefix(80))
        p.logline = b.logline
        p.format = b.format.rawValue
        p.genres = b.genres.isEmpty ? ["Drama"] : b.genres
        p.aspectRatio = b.aspect.rawValue
        p.visualStyle = b.visualStyle
        switch b.format {
        case .series: p.episodeCount = b.episodes; p.targetMinutes = b.minutes
        case .feature: p.targetMinutes = max(40, b.minutes)
        case .short: p.targetMinutes = min(40, b.minutes)
        case .trailer: p.trailerSeconds = min(180, max(15, b.minutes * 60 < 15 ? 60 : min(b.minutes * 60, 120))); p.targetMinutes = 1
        }
        var premise = b.premise
        if !b.tone.isEmpty { premise += "\nTone: \(b.tone)" }
        if !b.locations.isEmpty { premise += "\nLocations: \(b.locations.prefix(8).joined(separator: "; "))" }
        p.storyPrompt = String(premise.prefix(2500))
        p.synopsis = b.premise
        if p.sourceBook == nil { p.adaptationMode = AdaptationMode.original.rawValue }
        for r in b.characters where !p.characters.contains(where: { $0.name.uppercased() == r.name }) {
            let c = StoryCharacter(name: r.name, role: r.role, summary: r.description)
            c.ageRange = r.age
            c.appearanceNeeds = r.appearance
            c.production = p
            context.insert(c)
        }
        if p.omniCode.isEmpty {
            OmniverseSeeder.ensureFounded(context)
            _ = UniverseRegistrar.register(p, context)
        }
        log(p, "Brief read by \(b.readBy): “\(p.title)”, \(p.productionFormat.rawValue), \(p.genres.joined(separator: "/")), \(p.characters.count) characters.")
        set(1, "Brief ready")
    }

    // 2 · Screenplay (the full nine-stage pipeline)
    private func writeScreenplay(_ p: Production, jarvis: JarvisDirector, context: ModelContext) async throws {
        jarvis.prepareForLanguage()
        let job = RenderJob(kind: "screenplay", title: "Screenplay: \(p.title)", productionTitle: p.title, totalSteps: ScreenplayPipeline.Stage.allCases.count)
        context.insert(job)
        let engine = jarvis.languageEngine
        let pipeline = ScreenplayPipeline(production: p, context: context, engine: engine, profile: jarvis.profile(context))
        pipeline.onProgress = { [weak self] f, s in self?.set(f, s) }
        try await pipeline.run(job: job)
        let n = ShotPlanner.planProduction(p, context: context, wardrobe: (try? context.fetch(FetchDescriptor<WardrobeItem>())) ?? [])
        let scenes = p.sortedEpisodes.flatMap(\.sortedScenes).count
        log(p, "Screenplay written by \(engine.name): \(scenes) scenes, \(RuntimeEstimator.format(ScreenplayAssembler.runtimeSummary(p).actual)) estimated, \(n) shots planned.")
        if !engine.isGenerative { log(p, "⚠︎ No language model was available, so the screenplay was assembled by the rule-based engine (not AI).") }
    }

    // 3 · Casting + headshots
    private func cast(_ p: Production, jarvis: JarvisDirector, context: ModelContext) async throws {
        set(0.05, "Casting")
        var actors = ((try? context.fetch(FetchDescriptor<DigitalActor>())) ?? []).filter { ConsentGuard.check($0, for: .likeness).allowed }
        var used = Set(p.characters.compactMap { $0.actor?.uid })
        var created = 0
        for role in p.characters.sorted(by: { $0.role == .lead && $1.role != .lead }) where role.actor == nil && role.role != .background {
            var best = CastingDirector.recommend(for: role, actors: actors.filter { !used.contains($0.uid) }, genres: p.genres).first?.actor
            if best == nil {
                let a = TemplateIdeas.newFictionalActor(for: role, context)
                if !role.appearanceNeeds.isEmpty { a.appearance = String(role.appearanceNeeds.prefix(120)) }
                a.biography = "Original fictional actor created by J.A.R.V.I.S. for \(p.title). Not a real person."
                actors.append(a)
                best = a
                created += 1
            }
            if let a = best { role.actor = a; used.insert(a.uid) }
        }
        try? context.save()
        let needShots = p.characters.compactMap(\.actor).filter { $0.headshotFile == nil }
        if !needShots.isEmpty, jarvis.models.diffusionModel != nil {
            set(0.4, "Generating \(needShots.count) headshot(s) on the Neural Engine")
            let msg = await jarvis.generateHeadshots(for: needShots, context: context)
            log(p, msg)
        }
        try Task.checkCancellation()
        let list = p.characters.compactMap { c in c.actor.map { "\(c.name) — \($0.displayName)" } }.joined(separator: "; ")
        log(p, "Cast: \(list)\(created > 0 ? " (\(created) new fictional actor(s) created)" : "").")
    }

    // 4 · Storyboards
    private func storyboard(_ p: Production, jarvis: JarvisDirector, context: ModelContext) async throws {
        _ = ShotPlanner.planProduction(p, context: context, wardrobe: (try? context.fetch(FetchDescriptor<WardrobeItem>())) ?? [])
        guard jarvis.models.diffusionModel != nil else { log(p, "No image model in this build — storyboards skipped."); return }
        let todo = p.allShots.filter { $0.storyboardFile == nil }
        var made = 0
        for (i, shot) in todo.enumerated() {
            try Task.checkCancellation()
            guard jarvis.device.canRunHeavyJob else { throw AutopilotError.tooHot(jarvis.device.thermalLabel) }
            set(Double(i) / Double(max(1, todo.count)), "Storyboard \(i + 1)/\(todo.count) · \(StoryboardArtist.atPrompt(for: shot))")
            let msg = await StoryboardArtist.draw(shot, production: p, jarvis: jarvis, context: context)
            if shot.storyboardFile != nil { made += 1 } else if msg.hasPrefix("Blocked") { log(p, "\(shot.code): \(msg)") }
        }
        if p.posterFile == nil {
            let still = p.allShots.compactMap { MediaStore.image($0.storyboardFile) }.first
            if let f = MediaStore.saveJPEG(TitleRenderer.poster(title: p.title, tagline: p.logline, background: still)) { p.posterFile = f }
        }
        log(p, "Storyboarded \(made) of \(todo.count) shot(s) from @character prompts (Core ML Stable Diffusion).")
    }

    // 5 · Effects & camera design
    private func design(_ p: Production, jarvis: JarvisDirector, context: ModelContext) async throws {
        jarvis.prepareForLanguage()
        let engine = jarvis.languageEngine
        let r = try await ShotDesigner.designAll(p, engine: engine, context: context) { f, s in self.set(f, s) }
        log(p, "Designed \(r.ai + r.rules) shot(s): \(r.ai) by \(engine.isGenerative ? engine.name : "AI") and \(r.rules) by the rule-based designer. Custom sounds and particle effects are synthesised on-device.")
    }

    // 6 · Filming → edit → export (image → video from storyboards, text → video for the rest)
    private func film(_ p: Production, jarvis: JarvisDirector, context: ModelContext) async throws {
        LlamaRuntime.shared.unload()
        let report = try await AutoFilmDirector.makeMovie(production: p, quality: .hd, jarvis: jarvis, context: context) { [weak self] f, s in self?.set(f, s) }
        log(p, report)
        if p.finalCutFile == nil { throw AutopilotError.noCut }
    }

    private func release(_ p: Production, context: ModelContext) {
        if p.rightsStatus.isRestricted {
            p.autopilotStage = AutopilotStage.released.rawValue
            log(p, "Final cut approved. Kept private: \(p.rightsStatus.rawValue) — adaptations without recorded rights are never published.")
        } else {
            p.status = ProductionStatus.released.rawValue
            p.releaseDate = Date()
            p.autopilotStage = AutopilotStage.released.rawValue
            (try? context.fetch(FetchDescriptor<Studio>()))?.first?.xp += 300
            log(p, "Premiered on ZMF+.")
            jarvis?.say("\(p.title) premiered on ZMF+.")
        }
        try? context.save()
        Haptics.success()
    }
}

enum AutopilotError: LocalizedError {
    case tooHot(String), noCut
    var errorDescription: String? {
        switch self {
        case .tooHot(let s): return "The iPhone is too warm (\(s)). Let it cool, then tap Continue."
        case .noCut: return "The final cut could not be exported."
        }
    }
}
