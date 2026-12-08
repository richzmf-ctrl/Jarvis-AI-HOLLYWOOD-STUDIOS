import Foundation
import JarvisCore

// jarvis-cli — the desktop/companion front end to JarvisCore.
// Runs fully offline. Usage: jarvis-cli <command> [--root DIR] [options]

var args = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let v = args[i + 1]; args.removeSubrange(i...(i + 1)); return v
}
func flag(_ name: String) -> Bool { if let i = args.firstIndex(of: name) { args.remove(at: i); return true }; return false }
/// Positional arguments = everything that is not a --flag (flags are always consumed before use).
func positionals() -> [String] { args.filter { !$0.hasPrefix("--") } }
func fail(_ msg: String) -> Never { FileHandle.standardError.write(Data("error: \(msg)\n".utf8)); exit(1) }
func out(_ s: String) { print(s) }

let root = URL(fileURLWithPath: option("--root") ?? FileManager.default.currentDirectoryPath + "/JarvisStudio")
let owners = (option("--owner") ?? "BEAU").split(separator: ",").map { String($0).uppercased() }
guard let command = args.first else {
    out("""
    jarvis-cli — J.A.R.V.I.S. AI Hollywood Studios (desktop / companion)
    Commands: init | template --content DIR | projects | import --project ID FILE | breakdown --project ID
              ask --project ID "text" | status --project ID | begin --project ID | run-jobs | jobs | recover
              take --project ID --scene N [--shot B] FILE | costar --project ID --shot SHOT_ID FILE
              plate --project ID --location NAME FILE | music --project ID FILE | approve --project ID
              export --project ID [--resolution 1080p] [--codec H.264] | edit-split --project ID --at SECONDS
              composite-frame FG.ppm PLATE.ppm OUT.ppm [--snow] | forge-demo | crash-demo | privacy-audit
    Global: --root DIR (default ./JarvisStudio), --owner BEAU (roles you perform)
    """)
    exit(0)
}
args.removeFirst()

do {
    let store = try ProjectStore(rootDirectory: root)
    let queue = JobQueue(store: store)
    let forge = SkillForge(store: store)
    let gate = NetworkGate(store: store, airplaneMode: true)
    var services = MediaServices()
    let ffmpegAvailable = FFmpeg.which("ffmpeg") != nil && FFmpeg.which("ffprobe") != nil
    if ffmpegAvailable {
        services.probe = { url in let p = try FFmpeg.probe(url); return (p.duration, p.width, p.height, p.fps) }
        services.composite = { shot, take, layer in
            let takeURL = try store.url(for: take)
            let loc = try store.all(LocationRecord.self, projectID: take.projectID).first { $0.sceneNumbers.contains(shot.sceneNumber) }
            let set = try loc?.virtualSetID.flatMap { try store.fetch(VirtualSet.self, id: $0) }
            let plate = try set?.backgroundAssetIDs.first.flatMap { try store.fetch(MediaAsset.self, id: $0) }.map { try store.url(for: $0) }
            let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("comp-\(shot.id).mp4")
            return try FFmpeg.composite(take: takeURL, plate: plate, coStar: layer, marker: shot.coStarMarkers.first, out: outURL)
        }
        services.export = { pkg, url in try FFmpeg.render(pkg, to: url) }
    }
    let pipeline = ProductionPipeline(store: store, queue: queue, services: services, ownerCharacters: Set(owners))
    try BuiltinTools.register(in: forge)
    try BuiltinTools.registerServices(in: forge, store: store, pipeline: pipeline)
    if ffmpegAvailable {
        let exportTool = NativeTool(id: "desktop.export.ffmpeg", summary: "Render timeline with local ffmpeg", inputs: ["projectID": "projectID"], outputs: ["file": "videoFile"]) { _ in
            throw SkillForgeError.notExecutable("use `jarvis-cli export`") }
        try forge.registerNative(exportTool, provides: ["export.video", "audio.mix", "composite.layer", "composite.matchLighting", "vision.segmentation"])
    }
    queue.register(kind: "crash-demo") { _ in
        (1...6).map { i in JobStep("render chunk \(i)/6") { ctx in
            Thread.sleep(forTimeInterval: 1.0)
            ctx.checkpoint["chunk\(i)"] = "done pid \(ProcessInfo.processInfo.processIdentifier)"
            return .done
        } }
    }
    queue.staleAfter = 2

    func projectID() -> String {
        if let p = option("--project") { return p }
        if let only = try? store.projects().first { return only.id }
        fail("--project required")
    }
    func firstCut(_ p: String) throws -> Timeline {
        guard let t = try store.all(Timeline.self, projectID: p).first(where: { $0.name == "First Cut" }) else { fail("no First Cut yet") }
        return t
    }

    switch command {
    case "init":
        out("Studio database ready at \(store.db.path) (schema v\(ProjectStore.schemaVersion))")
    case "template":
        guard let content = option("--content") else { fail("--content DIR required") }
        let r = try SynchronisedMotionTemplate.install(into: store, contentDirectory: URL(fileURLWithPath: content), ownerCharacters: owners)
        out("Created production \(r.project.id): \(r.project.title)")
        out("Parent (original TV adaptation, unchanged): \(r.parent.id): \(r.parent.title)")
        out("Canon check: \(r.canonReport.passed ? "PASS" : "FAIL") (\(r.canonReport.checked) locked elements, \(r.canonReport.unverifiedElements.count) not yet verified against an imported original source)")
    case "projects":
        for p in try store.projects() { out("\(p.id)  \(p.title)  [\(p.format.rawValue)]\(p.parentProjectID.map { "  derived from \($0)" } ?? "")") }
    case "import":
        let p = projectID()
        let primary = flag("--primary")
        guard let file = positionals().first else { fail("file required") }
        let url = URL(fileURLWithPath: file)
        let data = try Data(contentsOf: url)
        let doc = try DocumentImporter().importDocument(filename: url.lastPathComponent, data: data)
        let src = try store.importSource(projectID: p, filename: url.lastPathComponent, format: doc.format.rawValue, content: data, extractedText: doc.text)
        out("Imported \(url.lastPathComponent) as immutable source \(src.id) (sha256 \(src.sha256.prefix(12))…)")
        if primary, doc.kind == .screenplay, var proj = try store.fetch(Project.self, id: p) {
            proj.primaryScriptSourceID = src.id; try store.save(proj); out("Set as the production's primary screenplay.")
        }
        out("Kind: \(doc.kind.rawValue), words: \(doc.wordCount)\(doc.screenplay.map { ", scenes: \($0.sceneCount)" } ?? ""), chapters: \(doc.chapters.count)")
        if doc.kind == .prose {
            let names = try store.all(CharacterProfile.self, projectID: p).map { $0.name.capitalized }
            for s in AdaptationPlanner().plan(chapters: doc.chapters, mode: .christmasHoliday, runtimeMinutes: 96) {
                out("  \(s.act): \(s.sourceChapters.isEmpty ? "(new material)" : s.sourceChapters.joined(separator: ", ")) → \(String(format: "%.0f", s.targetMinutes)) min")
            }
            out("Summary: " + AdaptationPlanner().summarise(doc.chapters.map { $0.text }.joined(separator: "\n"), characterNames: names.isEmpty ? ["Beau", "Oliver"] : names, maxSentences: 3))
            let lock = CanonLock(elements: try store.all(CanonElement.self, projectID: p))
            let verified = lock.verified(against: doc.text)
            for e in verified { try store.save(e) }
            out("Canon verified against this source: \(verified.filter { $0.verifiedAgainstSource }.count)/\(verified.count)")
        }
    case "breakdown":
        let p = projectID()
        guard let src = try store.primaryScreenplay(projectID: p) else { fail("no screenplay imported") }
        let r = SceneBreakdownEngine(ownerCharacters: Set(owners)).breakdown(FountainParser.parse(src.extractedText), projectID: p)
        for s in r.scenes {
            out("\(s.number). \(s.heading) — \(s.pageEighths)/8 pg, ~\(s.estimatedSeconds)s | cast: \(s.characters.joined(separator: ", ")) | live: \(s.requiresLiveAction ? "yes" : "no"), digital co-star: \(s.requiresDigitalCoStar ? "yes" : "no")\(s.emotionalBeat.map { " | beat: \($0)" } ?? "")\(s.vfxNotes.isEmpty ? "" : " | vfx: " + s.vfxNotes.joined(separator: "; "))")
        }
        out("Characters: " + r.characters.map { "\($0.name) (\($0.sceneCount) sc, \($0.dialogueLineCount) lines, \($0.performer.rawValue))" }.joined(separator: ", "))
        out("Locations: \(r.locations.count); estimated runtime \(r.totalEstimatedSeconds / 60) min \(r.totalEstimatedSeconds % 60) s")
    case "ask":
        let p = projectID()
        let companion = option("--companion-llm") ?? ProcessInfo.processInfo.environment["JARVIS_COMPANION_LLM"]
        let text = positionals().joined(separator: " ")
        var llm: LocalLanguageModel?
        if let host = companion {
            let parts = host.split(separator: ":")
            try gate.pairCompanion(host: String(parts[0]))
            llm = CompanionLLM(host: String(parts[0]), port: parts.count > 1 ? Int(parts[1]) ?? 8080 : 8080, gate: gate)
        }
        let jarvis = JarvisAssistant(store: store, forge: forge, queue: queue, llm: llm)
        let sem = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable { var r: Result<AssistantResponse, Error>? }
        let box = Box()
        Task { do { box.r = .success(try await jarvis.handle(text, projectID: p)) } catch { box.r = .failure(error) }; sem.signal() }
        sem.wait()
        let r = try box.r!.get()
        out("JARVIS [\(r.usedModel ?? "rules")] → intent: \(r.intent)")
        out(r.message)
        for id in r.startedJobIDs { _ = try queue.run(id); if let j = try queue.job(id) { out("job \(id): \(j.state.rawValue) \(j.completedSteps)/\(j.stepCount)\(j.needsUser.map { " — needs you: \($0)" } ?? "")") } }
    case "status":
        out(try ProductionDashboard.compute(store: store, queue: queue, projectID: projectID()).summary)
    case "begin":
        let j = try pipeline.begin(projectID: projectID())
        let r = try queue.run(j.id)
        out("JARVIS — BEGIN PRODUCTION: job \(r.id) \(r.state.rawValue) \(r.completedSteps)/\(r.stepCount)\(r.needsUser.map { "\nNeeds you: \($0)" } ?? "")\(r.error.map { "\nError: \($0)" } ?? "")")
    case "run-jobs":
        for j in try queue.jobs() where j.state == .needsUser { try queue.resolveManualIntervention(j.id, note: "owner resumed from CLI") }
        for r in try queue.drain() {
            out("job \(r.id) [\(r.title)]: \(r.state.rawValue) \(r.completedSteps)/\(r.stepCount)\(r.needsUser.map { "\n  needs you: \($0)" } ?? "")\(r.error.map { "\n  error: \($0)" } ?? "")")
        }
    case "jobs":
        for j in try queue.jobs() {
            out("\(j.id) \(j.title): \(j.state.rawValue) \(j.completedSteps)/\(j.stepCount) attempts=\(j.attempts)")
            if flag("--events") { for e in try queue.events(j.id) { out("    · \(e)") } }
        }
    case "recover":
        let ids = try queue.recoverInterruptedJobs()
        out(ids.isEmpty ? "No interrupted jobs." : "Recovered interrupted jobs: \(ids.joined(separator: ", "))")
    case "take":
        let p = projectID()
        let circle = flag("--circle")
        guard let sceneStr = option("--scene"), let scene = Int(sceneStr), let file = positionals().first else { fail("--scene N FILE required") }
        let shot = try option("--shot") ?? (store.all(ShotPlan.self, projectID: p).first { $0.sceneNumber == scene && $0.framing == "WS MASTER" }?.shot ?? "A")
        var a = try store.ingestFile(projectID: p, at: URL(fileURLWithPath: file), kind: .video, tags: ["take"])
        if let probe = services.probe { let (d, w, h, f) = try probe(try store.url(for: a)); a.durationSeconds = d; a.width = w; a.height = h; a.frameRate = f; try store.save(a) }
        let n = (try store.all(Take.self, projectID: p).filter { $0.sceneNumber == scene && $0.shot == shot }.map { $0.takeNumber }.max() ?? 0) + 1
        let t = Take(projectID: p, sceneNumber: scene, shot: shot, takeNumber: n, assetID: a.id, isCircled: circle)
        try store.save(t)
        out("Logged take \(t.slate) (\(String(format: "%.2f", a.durationSeconds ?? 0)) s, \(a.width ?? 0)x\(a.height ?? 0))")
    case "shots":
        let p = projectID()
        let needsCoStar = flag("--needs-costar")
        let takes = try store.all(Take.self, projectID: p)
        for sh in try store.all(ShotPlan.self, projectID: p).sorted(by: { ($0.sceneNumber, $0.shot) < ($1.sceneNumber, $1.shot) }) {
            let recorded = takes.contains { $0.sceneNumber == sh.sceneNumber && $0.shot == sh.shot }
            if needsCoStar && (sh.digitalPerformers.isEmpty || !(recorded || sh.liveActionPerformers.isEmpty)) { continue }
            out("\(sh.id) \(sh.sceneNumber)\(sh.shot) \(sh.framing) live=\(sh.liveActionPerformers.joined(separator: "+")) digital=\(sh.digitalPerformers.joined(separator: "+"))")
        }
    case "costar":
        let p = projectID()
        guard let shotID = option("--shot"), let file = positionals().first else { fail("--shot SHOT_ID FILE required") }
        let a = try store.ingestFile(projectID: p, at: URL(fileURLWithPath: file), kind: .video, tags: ["costar", shotID])
        out("Co-star layer \(a.id) attached to shot \(shotID)")
    case "plate":
        let p = projectID()
        guard let name = option("--location"), let file = positionals().first else { fail("--location NAME FILE required") }
        guard let loc = try store.all(LocationRecord.self, projectID: p).first(where: { $0.name == name.uppercased() }),
              let setID = loc.virtualSetID, var set = try store.fetch(VirtualSet.self, id: setID) else { fail("location/set not found (run begin first)") }
        let a = try store.ingestFile(projectID: p, at: URL(fileURLWithPath: file), kind: .environment, tags: ["plate", set.name])
        set.backgroundAssetIDs.insert(a.id, at: 0); try store.save(set)
        out("Plate \(a.id) is now the background for virtual set \(set.name)")
    case "music":
        let p = projectID()
        guard let file = positionals().first else { fail("FILE required") }
        var a = try store.ingestFile(projectID: p, at: URL(fileURLWithPath: file), kind: .audio, tags: ["music"])
        if let probe = services.probe { a.durationSeconds = try probe(try store.url(for: a)).0; try store.save(a) }
        let ed = TimelineEditor(try firstCut(p))
        try ed.insert(Clip(assetID: a.id, sourceIn: 0, sourceOut: min(a.durationSeconds ?? 10, ed.timeline.duration), start: 0, volume: 1, label: "MUSIC"), to: "A2 Music")
        try store.save(ed.timeline)
        out("Music bed added to A2 (\(String(format: "%.1f", min(a.durationSeconds ?? 0, ed.timeline.duration))) s)")
    case "edit-split":
        let p = projectID()
        guard let at = option("--at").flatMap(Double.init) else { fail("--at SECONDS required") }
        let ed = TimelineEditor(try firstCut(p))
        guard let clip = ed.timeline.tracks[0].clips.first(where: { $0.start < at && $0.end > at }) else { fail("no clip at \(at)") }
        let right = try ed.split(clip.id, at: at)
        try ed.trim(right, newIn: (ed.timeline.tracks[0].clips.first { $0.id == right }!.sourceIn) + 0.5)
        try ed.closeGaps(track: "V1")
        try ed.setTransition(right, .init(kind: .crossDissolve, duration: 0.5))
        try ed.addSubtitle("You're in my lane.", start: 1, duration: 2)
        try store.save(ed.timeline)
        out("Split \(clip.label) at \(at)s, trimmed 0.5s, added cross-dissolve + subtitle. Clips on V1: \(ed.timeline.tracks[0].clips.count); duration \(String(format: "%.2f", ed.timeline.duration)) s; revision \(ed.timeline.revision)")
    case "approve":
        let p = projectID()
        try store.save(ProductionDocument(projectID: p, docType: "cut-approval", title: "Cut approval", body: "APPROVED by owner via CLI at \(Date())", generatedBy: "owner"))
        out("First Cut approved.")
    case "export":
        let p = projectID()
        guard ffmpegAvailable else { fail("ffmpeg/ffprobe not installed — export unavailable on this computer") }
        let tl = try firstCut(p)
        let res = ExportSettings.Resolution(rawValue: option("--resolution") ?? "1080p") ?? .p1080
        let codec = ExportSettings.Codec(rawValue: option("--codec") ?? "H.264") ?? .h264
        let settings = ExportSettings(resolution: res, codec: codec, frameRate: tl.frameRate)
        let assets = try store.all(MediaAsset.self, projectID: p)
        var media: [String: String] = [:]; for a in assets { media[a.id] = try store.url(for: a).path }
        let used = Set(tl.tracks[0].clips.compactMap { $0.assetID })
        var heights: [Int?] = []
        for var a in assets where used.contains(a.id) {
            if a.height == nil, let pr = try? FFmpeg.probe(try store.url(for: a)) { a.width = pr.width; a.height = pr.height; a.durationSeconds = a.durationSeconds ?? pr.duration; try store.save(a) }
            heights.append(a.height)
        }
        let native = settings.nativeness(sourceHeights: heights)
        let dir = try store.projectDirectory(p).appendingPathComponent("exports", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let outURL = dir.appendingPathComponent(option("--name") ?? "first-cut-\(res.rawValue).mp4")
        let start = Date()
        _ = try FFmpeg.render(RenderPackage(timeline: tl, settings: settings, media: media, outputName: outURL.lastPathComponent), to: outURL)
        let pr = try FFmpeg.probe(outURL)
        var a = try store.ingestFile(projectID: p, at: outURL, kind: .export, tags: ["export", native.label])
        a.durationSeconds = pr.duration; a.width = pr.width; a.height = pr.height; a.frameRate = pr.fps; try store.save(a)
        out("Exported \(outURL.path)")
        out("  \(pr.width)x\(pr.height) @ \(String(format: "%.3f", pr.fps)) fps, \(pr.videoCodec ?? "?"), audio: \(pr.hasAudio ? "yes" : "no"), duration \(String(format: "%.2f", pr.duration)) s (timeline \(String(format: "%.2f", tl.duration)) s), render \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
        out("  Label: \(native.label)")
    case "composite-frame":
        let snow = flag("--snow")
        args = positionals()
        guard args.count >= 3 else { fail("FG.ppm PLATE.ppm OUT.ppm") }
        let fg = try RGBAImage.fromPPM(try Data(contentsOf: URL(fileURLWithPath: args[0])))
        let plate = try RGBAImage.fromPPM(try Data(contentsOf: URL(fileURLWithPath: args[1])))
        let matte = Compositor.refine(Compositor.chromaKey(fg), shrink: 1, feather: 1)
        let matched = Compositor.matchLook(foreground: Compositor.despill(fg), foregroundMatte: matte, plate: plate, strength: 0.4)
        let scale = Double(plate.height) / Double(fg.height)
        var comp = Compositor.composite(foreground: matched, matte: matte, plate: plate, placement: .init(x: 0, y: 0, scale: scale), shadow: (8, 6, 0.35, 4))
        if snow { comp = Compositor.snow(comp, flakes: plate.width * plate.height / 900, seed: 2026) }
        try comp.ppm().write(to: URL(fileURLWithPath: args[2]))
        let b = matte.bounds()
        out("Segmented subject: coverage \(String(format: "%.1f", matte.coverage * 100))%, bounds \(b.map { "\($0.0),\($0.1) \($0.2)x\($0.3)" } ?? "none"); composited onto \(plate.width)x\(plate.height) plate\(snow ? " with snowfall" : "") → \(args[2])")
    case "forge-demo":
        out("Request: \"generate subtitles from the screenplay\" → capability subtitles.fromScript")
        let a = try forge.analyse(requiredCapabilities: ["subtitles.fromScript"])
        out("Installed? \(a.canProceed ? "yes" : "no — missing \(a.missing)")")
        if let active = try forge.active("forge.subtitles.fromScript") { out("Already active: \(active.skillID)@\(active.version)"); break }
        let p = try forge.propose(capability: "subtitles.fromScript", inputs: ["script": "fountainText"], output: (name: "srt", type: "srtText"))
        if case .workflow(let wf) = p.implementation { out("Designed workflow \(p.skillID)@\(p.version): " + wf.steps.map { $0.tool }.joined(separator: " → ")) }
        try forge.put(p)
        let report = try forge.test(p)
        for r in report.results { out("  test \(r.test): \(r.passed ? "PASS" : "FAIL") (\(String(format: "%.2f", r.durationMs)) ms) \(r.detail)") }
        guard report.passed else { out("Not activated (failed validation)."); break }
        if flag("--approve") {
            try forge.approve(skillID: p.skillID, version: p.version)
            out("Owner approved → \(p.skillID)@\(p.version) ACTIVE")
            let projectSource = try store.projects().compactMap { try store.sourceDocuments(projectID: $0.id).first { $0.format == "fountain" } }.first
            if let src = projectSource {
                let r = try forge.execute(capability: "subtitles.fromScript", inputs: ["script": .string(src.extractedText)])
                let srt = r["srt"]?.string ?? ""
                out("Resumed original task: \(srt.components(separatedBy: "\n\n").filter { !$0.isEmpty }.count) subtitle cues generated. First cue:\n" + (srt.components(separatedBy: "\n\n").first ?? ""))
            }
        } else { out("Validated; awaiting owner approval (re-run with --approve).") }
    case "crash-demo":
        let j = try queue.enqueue(projectID: "demo", kind: "crash-demo", title: "Crash-recovery demo render")
        out("job \(j.id) started (pid \(ProcessInfo.processInfo.processIdentifier))")
        fflush(stdout)
        let r = try queue.run(j.id)
        out("job \(r.id): \(r.state.rawValue) \(r.completedSteps)/\(r.stepCount)")
    case "privacy-audit":
        let rows = try store.db.query("SELECT host, purpose, allowed, reason FROM network_audit ORDER BY seq")
        let allowedExternal = rows.filter { $0["allowed"]?.intValue == 1 && !NetworkGate.isPrivateHost($0["host"]?.stringValue ?? "") }
        out("Network requests evaluated by the gate: \(rows.count); allowed to external hosts: \(allowedExternal.count)")
        for r in rows { out("  \(r["allowed"]?.intValue == 1 ? "ALLOW" : "DENY ") \(r["host"]?.stringValue ?? "") (\(r["purpose"]?.stringValue ?? "")): \(r["reason"]?.stringValue ?? "")") }
        let probe = gate.evaluate(host: "api.openai.com", purpose: .authorisedDownload)
        out("Probe: cloud AI host api.openai.com → \(probe)")
    default:
        if try !StudioCommands.handle(command, store: store, queue: queue, forge: forge, gate: gate, services: services) { fail("unknown command \(command)") }
    }
} catch {
    fail("\(error)")
}
