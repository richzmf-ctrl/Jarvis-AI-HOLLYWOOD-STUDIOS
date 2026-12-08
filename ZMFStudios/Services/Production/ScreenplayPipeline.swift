import Foundation
import SwiftData

/// The nine-stage incremental screenplay pipeline. Every scene is saved as soon as it is written,
/// so an interrupted job resumes from the first unwritten scene.
@MainActor
final class ScreenplayPipeline {
    enum Stage: Int, CaseIterable {
        case sourceAnalysis = 0, outline, actStructure, episodeBreakdown, sceneList, screenplay, continuity, runtime, approval
        var title: String {
            ["Source analysis", "Narrative outline", "Act structure", "Episode breakdown", "Scene list",
             "Detailed screenplay", "Continuity review", "Runtime review", "Final screenplay approval"][rawValue]
        }
    }

    let production: Production
    let context: ModelContext
    let engine: any LanguageEngine
    let profile: PerformanceProfile
    var onProgress: (Double, String) -> Void = { _, _ in }
    private(set) var log: [String] = []

    init(production: Production, context: ModelContext, engine: any LanguageEngine, profile: PerformanceProfile) {
        self.production = production
        self.context = context
        self.engine = engine
        self.profile = profile
    }

    static let averageSceneSeconds: Double = 95

    private func note(_ s: String) { log.append(s) }

    /// AI calls made / answered — reported honestly in the revision note.
    private(set) var aiCalls = 0
    private(set) var aiAnswers = 0

    private func ask(_ system: String, _ prompt: String, tokens: Int? = nil, temperature: Double = 0.8) async -> String? {
        guard engine.isGenerative else { return nil }
        aiCalls += 1
        do {
            let r = try await engine.generate(system: system, prompt: String(prompt.prefix(engine.promptBudgetCharacters)),
                                              maxTokens: tokens ?? profile.maxResponseTokens, temperature: temperature)
            let t = r.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { aiAnswers += 1; return t }
            note("⚠︎ \(engine.name) returned no text for one request (rule-based text used there).")
        } catch {
            note("⚠︎ \(engine.name): \(error.localizedDescription) (rule-based text used there).")
        }
        return nil
    }

    private var storyBrief: String {
        var parts: [String] = ["Title: \(production.title)", "Format: \(production.productionFormat.rawValue)", "Genre: \(production.genres.joined(separator: ", "))"]
        if !production.logline.isEmpty { parts.append("Logline: \(production.logline)") }
        if !production.storyPrompt.isEmpty { parts.append("Premise: \(production.storyPrompt)") }
        if let a = production.sourceBook?.analysis, !a.bookSummary.isEmpty { parts.append("Source summary: \(a.bookSummary)") }
        parts.append("Adaptation rule: \(production.adaptation.guidance)")
        if !production.customChanges.isEmpty { parts.append("User-requested changes (apply these): \(production.customChanges)") }
        let cast = production.characters.map { "\($0.name) (\($0.role.rawValue))" }.joined(separator: ", ")
        if !cast.isEmpty { parts.append("Characters: \(cast)") }
        return parts.joined(separator: "\n")
    }

    private let writerSystem = "You are the head screenwriter of ZMF Hollywood Studios writing live-action television and film. Be concrete, visual and emotionally specific. Never use markdown."

    // MARK: Run

    func run(job: RenderJob) async throws {
        job.status = JobStatus.running.rawValue
        job.totalSteps = Stage.allCases.count
        production.status = ProductionStatus.scripting.rawValue
        for stage in Stage.allCases where stage.rawValue >= job.completedSteps {
            try Task.checkCancellation()
            onProgress(Double(stage.rawValue) / Double(Stage.allCases.count), stage.title)
            job.log += "\n▶︎ \(stage.title)"
            switch stage {
            case .sourceAnalysis: await analyseSource()
            case .outline: await writeOutline()
            case .actStructure: await writeActStructure()
            case .episodeBreakdown: await breakdownEpisodes()
            case .sceneList: await buildSceneLists()
            case .screenplay: try await writeScenes(job: job)
            case .continuity:
                let issues = ContinuitySupervisor.review(production: production)
                note("Continuity: \(issues.count) issue(s) flagged")
            case .runtime: await runtimeReview()
            case .approval:
                if engine.isGenerative { note("AI writer: \(engine.name) answered \(aiAnswers) of \(aiCalls) requests.") }
                saveRevision(stage: "Draft for approval")
            }
            job.completedSteps = stage.rawValue + 1
            job.progress = Double(job.completedSteps) / Double(job.totalSteps)
            job.updatedAt = Date()
            try? context.save()
        }
        job.log += "\n" + log.joined(separator: "\n")
        job.status = JobStatus.done.rawValue
        production.status = ProductionStatus.preProduction.rawValue
        try? context.save()
    }

    // MARK: 1 Source analysis

    private func analyseSource() async {
        guard let book = production.sourceBook, book.analysis == nil else { return }
        let analysis = await BookAnalyzer.analyze(chapters: book.sortedChapters, engine: engine, maxTokens: profile.maxResponseTokens) { [weak self] p, s in
            self?.onProgress(p * 0.1, s)
        }
        book.analysis = analysis
        book.analyzedAt = Date()
        if production.characters.isEmpty {
            for (i, c) in analysis.characters.prefix(12).enumerated() {
                let role: RoleType = i < 2 ? .lead : (i < 6 ? .supporting : .recurring)
                let ch = StoryCharacter(name: c.name, role: role, summary: "Appears from chapter \(c.firstChapter + 1); often with \(c.coOccurs.joined(separator: ", ")).")
                ch.production = production
                context.insert(ch)
            }
        }
    }

    // MARK: 2–3 Outline and act structure

    private func writeOutline() async {
        guard production.outline.isEmpty else { return }
        if let text = await ask(writerSystem, "Write a narrative outline (beginning, middle, end, 8–12 numbered beats) for:\n\(storyBrief)") {
            production.outline = text
        } else {
            production.outline = TemplateWriter.outline(production: production)
            note("Outline built by the rule-based Structured Draft Engine (no local LLM available).")
        }
    }

    private func writeActStructure() async {
        guard !production.outline.contains("ACT ONE") else { return }
        let acts = production.productionFormat == .series ? "a teaser and four acts per episode" : "three acts with a midpoint reversal"
        if let text = await ask(writerSystem, "Restructure this outline into \(acts). Label ACT ONE, ACT TWO, ACT THREE (and ACT FOUR if needed).\n\n\(production.outline)") {
            production.outline += "\n\n" + text
        } else {
            production.outline += "\n\n" + TemplateWriter.actStructure(production: production)
        }
    }

    // MARK: 4 Episodes

    private func breakdownEpisodes() async {
        guard production.episodes.isEmpty else { return }
        let fmt = production.productionFormat
        let count = fmt == .series ? max(1, production.episodeCount) : 1
        let minutes = fmt == .trailer ? max(1, production.trailerSeconds / 60) : production.targetMinutes
        let chapterGroups = SeasonPlanner.groupChapters(production.sourceBook?.sortedChapters ?? [], into: count)
        for n in 1...count {
            let title: String
            switch fmt {
            case .series: title = "Episode \(n)"
            case .feature: title = production.title
            case .short: title = production.title
            case .trailer: title = "\(production.title) — Trailer"
            }
            let ep = Episode(season: 1, number: n, title: title, targetMinutes: minutes)
            let group = n - 1 < chapterGroups.count ? chapterGroups[n - 1] : []
            if !group.isEmpty {
                ep.synopsis = group.map { $0.summary }.joined(separator: " ")
                ep.title = fmt == .series ? "Episode \(n): \(group.first?.title ?? "")" : title
            }
            if fmt == .series, let text = await ask(writerSystem, "Write a title and a 3-sentence synopsis for episode \(n) of \(count). Format:\nTITLE: ...\nSYNOPSIS: ...\n\nSeries brief:\n\(storyBrief)\n\nOutline:\n\(production.outline.prefix(3000))\n\nSource material for this episode:\n\(ep.synopsis.prefix(2500))", tokens: 300) {
                if let t = TextUtils.matches("TITLE:\\s*(.+)", in: text).first?[1] { ep.title = "Episode \(n): " + t.trimmingCharacters(in: .whitespaces) }
                if let s = TextUtils.matches("(?s)SYNOPSIS:\\s*(.+)", in: text).first?[1] { ep.synopsis = s.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
            if ep.synopsis.isEmpty { ep.synopsis = TemplateWriter.episodeSynopsis(production: production, number: n, of: count) }
            ep.production = production
            context.insert(ep)
        }
    }

    // MARK: 5 Scene lists

    private func buildSceneLists() async {
        for ep in production.sortedEpisodes where ep.scenes.isEmpty {
            let target = production.productionFormat == .trailer ? Double(production.trailerSeconds) : Double(ep.targetMinutes) * 60
            let sceneCount = max(production.productionFormat == .trailer ? 6 : 3, Int((target / Self.averageSceneSeconds).rounded()))
            var lines: [PlannedScene] = []
            if engine.isGenerative {
                var batchStart = 1
                while lines.count < sceneCount, batchStart < sceneCount + 12 {
                    let batchEnd = min(sceneCount, batchStart + 7)
                    let previous = lines.suffix(6).map { "- \($0.heading) | \($0.summary)" }.joined(separator: "\n")
                    let prompt = """
                    \(storyBrief)
                    Episode: \(ep.title)
                    Synopsis: \(ep.synopsis.prefix(1500))
                    Write scenes \(batchStart) to \(batchEnd) of \(sceneCount) for this \(production.productionFormat == .series ? "episode" : "film").
                    Previous scenes:
                    \(previous.isEmpty ? "(none)" : previous)
                    One line per scene, exactly this format:
                    N. INT. LOCATION - DAY | what happens, one sentence | CHARACTER, CHARACTER
                    """
                    guard let text = await ask(writerSystem, prompt, tokens: 700, temperature: 0.7) else { break }
                    let parsed = TextUtils.matches("(?m)^\\s*\\d+[.)]\\s*((?:INT|EXT|I/E)[^|]+)\\|([^|\\n]+)(?:\\|([^\\n]*))?$", in: text)
                    if parsed.isEmpty { break }
                    for m in parsed where lines.count < sceneCount {
                        let chars = m[3].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).uppercased() }.filter { !$0.isEmpty }
                        lines.append(PlannedScene(heading: m[1].trimmingCharacters(in: .whitespaces).uppercased(), summary: m[2].trimmingCharacters(in: .whitespaces), chars: chars))
                    }
                    batchStart = lines.count + 1
                }
            }
            if lines.count < sceneCount {
                let extra = TemplateWriter.sceneList(production: production, episode: ep, count: sceneCount, startingAt: lines.count)
                lines.append(contentsOf: extra)
                note("\(ep.title): \(extra.count) scene(s) planned by the rule-based engine.")
            }
            for (i, l) in lines.enumerated() {
                let s = SceneItem(number: i + 1, heading: l.heading, summary: l.summary)
                s.characterNames = l.chars
                s.interior = l.heading.hasPrefix("INT")
                let parts = l.heading.components(separatedBy: " - ")
                s.location = parts.first.map { $0.replacingOccurrences(of: "INT. ", with: "").replacingOccurrences(of: "EXT. ", with: "") } ?? ""
                s.timeOfDay = parts.count > 1 ? parts.last! : "DAY"
                s.storyDay = 1 + i / 6
                s.episode = ep
                context.insert(s)
            }
        }
    }

    // MARK: 6 Detailed screenplay (resumable)

    private func writeScenes(job: RenderJob) async throws {
        let all = production.sortedEpisodes.flatMap { $0.sortedScenes }
        let todo = all.filter { $0.screenplayText.isEmpty }
        for (i, scene) in todo.enumerated() {
            try Task.checkCancellation()
            onProgress(0.55 + 0.3 * Double(i) / Double(max(1, todo.count)), "Writing scene \(scene.number): \(scene.heading)")
            let targetWords = Int(Self.averageSceneSeconds * 2.1)
            var text: String? = nil
            if engine.isGenerative {
                let prev = all.first(where: { $0.episode === scene.episode && $0.number == scene.number - 1 })?.summary ?? "(opening scene)"
                let prompt = """
                \(storyBrief)
                Write scene \(scene.number) in Fountain screenplay format, about \(targetWords) words, live-action.
                Scene heading: \(scene.heading)
                What happens: \(scene.summary)
                Characters present: \(scene.characterNames.joined(separator: ", "))
                Previous scene: \(prev)
                Rules: start with the scene heading line; action in present tense; CHARACTER NAMES IN CAPS on their own line before dialogue; parentheticals like (beat) on their own line; no markdown, no commentary.
                """
                text = await ask(writerSystem, prompt, tokens: profile.maxResponseTokens, temperature: 0.85)
                if let t = text, FountainParser.parse(t).scenes.isEmpty { text = scene.heading + "\n\n" + t }
            }
            let final = text ?? TemplateWriter.sceneScreenplay(scene: scene, production: production)
            scene.screenplayText = final.trimmingCharacters(in: .whitespacesAndNewlines)
            scene.estimatedSeconds = RuntimeEstimator.seconds(forFountain: scene.screenplayText)
            job.checkpointData = JSONBlob.encode(["lastScene": "\(scene.episode?.code ?? "") #\(scene.number)"])
            job.updatedAt = Date()
            try? context.save()
        }
    }

    // MARK: 8 Runtime review

    private func runtimeReview() async {
        for ep in production.sortedEpisodes {
            let target = production.unitTargetSeconds
            var actual = ep.estimatedSeconds
            var attempts = 0
            while actual < target * 0.9, engine.isGenerative, attempts < ep.scenes.count {
                guard let shortest = ep.sortedScenes.min(by: { $0.estimatedSeconds < $1.estimatedSeconds }) else { break }
                attempts += 1
                onProgress(0.9, "Extending \(ep.code) scene \(shortest.number) for runtime")
                if let more = await ask(writerSystem, "Continue this scene with additional dialogue and action (about 150 words), same Fountain format, no new heading:\n\n\(shortest.screenplayText.suffix(2500))", temperature: 0.85) {
                    shortest.screenplayText += "\n\n" + more.trimmingCharacters(in: .whitespacesAndNewlines)
                    shortest.estimatedSeconds = RuntimeEstimator.seconds(forFountain: shortest.screenplayText)
                }
                actual = ep.estimatedSeconds
            }
            let pct = Int(actual / max(1, target) * 100)
            note("\(ep.code) runtime estimate \(RuntimeEstimator.format(actual)) of \(RuntimeEstimator.format(target)) target (\(pct)%).")
            if actual < target * 0.9 {
                note("⚠︎ \(ep.code) is SHORT of its target runtime. It is not labelled as a complete \(production.targetMinutes)-minute script.")
            }
        }
    }

    // MARK: 9 Revision

    @discardableResult
    func saveRevision(stage: String) -> ScreenplayRevision {
        let text = ScreenplayAssembler.fountain(for: production)
        let minutes = production.sortedEpisodes.reduce(0) { $0 + $1.estimatedSeconds } / 60
        let rev = ScreenplayRevision(stage: stage, fountainText: text, estimatedMinutes: minutes, engine: engine.name, note: log.joined(separator: "\n"))
        rev.production = production
        context.insert(rev)
        return rev
    }
}

struct PlannedScene: Hashable {
    var heading: String
    var summary: String
    var chars: [String]
}

enum ScreenplayAssembler {
    static func fountain(for production: Production) -> String {
        var out = FountainWriter.titlePage(title: production.title, author: "ZMF Hollywood Studios")
        for ep in production.sortedEpisodes {
            if production.productionFormat == .series {
                out += "\n/* \(ep.code) — \(ep.title) */\n\n> OPENING TITLES <\n\n"
                if ep.number > 1 { out += "PREVIOUSLY ON \(production.title.uppercased())\n\n" }
            }
            for s in ep.sortedScenes {
                out += "\n" + (s.screenplayText.isEmpty ? s.heading + "\n\n" + s.summary : s.screenplayText) + "\n"
            }
            out += "\n> END CREDITS <\n"
        }
        return out
    }

    static func runtimeSummary(_ production: Production) -> (actual: Double, target: Double) {
        let actual = production.sortedEpisodes.reduce(0) { $0 + $1.estimatedSeconds }
        return (actual, production.unitTargetSeconds * Double(max(1, production.sortedEpisodes.count)))
    }
}

/// Splits a source into episodes along narrative arcs: balanced word counts, nudged to end on turning-point chapters.
enum SeasonPlanner {
    static let turningWords = ["suddenly", "realized", "realised", "decided", "finally", "kissed", "race", "final", "never again", "goodbye", "secret", "truth"]

    static func turningScore(_ c: Chapter) -> Int {
        let tail = c.text.suffix(3000).lowercased()
        return turningWords.reduce(0) { $0 + (tail.contains($1) ? 1 : 0) }
    }

    static func groupChapters(_ chapters: [Chapter], into count: Int) -> [[Chapter]] {
        guard !chapters.isEmpty, count > 0 else { return [] }
        if chapters.count <= count { return chapters.map { [$0] } }
        let total = chapters.reduce(0) { $0 + max(1, $1.wordCount) }
        let perEpisode = Double(total) / Double(count)
        var groups: [[Chapter]] = []
        var current: [Chapter] = []
        var acc = 0
        for (i, c) in chapters.enumerated() {
            current.append(c)
            acc += max(1, c.wordCount)
            let remainingChapters = chapters.count - i - 1
            let remainingGroups = count - groups.count - 1
            let threshold = perEpisode * Double(groups.count + 1)
            let nearBoundary = Double(acc) >= threshold * 0.85
            let strongTurn = turningScore(c) >= 2
            if remainingGroups > 0 && remainingChapters >= remainingGroups && (Double(acc) >= threshold || (nearBoundary && strongTurn)) {
                groups.append(current)
                current = []
            }
        }
        if !current.isEmpty { groups.append(current) }
        return groups
    }
}
