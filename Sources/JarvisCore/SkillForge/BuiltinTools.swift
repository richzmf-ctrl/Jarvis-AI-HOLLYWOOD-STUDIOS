import Foundation

/// Native tools compiled into every build (platform independent). Platform layers add media tools.
public enum BuiltinTools {
    static let sampleFountain = """
    Title: Fixture

    INT. AQUATIC CENTER - NIGHT

    BEAU swims alone. OLIVER watches from the bleachers.

    OLIVER
    You're early.

    BEAU
    You're in my lane.

    EXT. CAMPUS QUAD - DAY

    Snow falls. Oliver catches up to Beau.

    OLIVER
    Coffee?
    """

    public static func sceneValue(_ s: SceneRecord) -> SkillValue {
        .object(["number": .number(Double(s.number)), "heading": .string(s.heading), "location": .string(s.location),
                 "timeOfDay": .string(s.timeOfDay), "intExt": .string(s.intExt.rawValue),
                 "characters": .list(s.characters.map { .string($0) }), "speaking": .list(s.speakingCharacters.map { .string($0) }),
                 "dialogueLines": .number(Double(s.dialogueLineCount)), "eighths": .number(Double(s.pageEighths)),
                 "seconds": .number(Double(s.estimatedSeconds)), "vfx": .list(s.vfxNotes.map { .string($0) }),
                 "props": .list(s.props.map { .string($0) }), "beat": s.emotionalBeat.map { .string($0) } ?? .null,
                 "live": .bool(s.requiresLiveAction), "digital": .bool(s.requiresDigitalCoStar)])
    }

    static func scene(from v: SkillValue) -> SceneRecord? {
        guard let o = v.object, let n = o["number"]?.number else { return nil }
        let (ie, _, _) = SceneBreakdownEngine.parseHeading(o["heading"]?.string ?? "")
        return SceneRecord(projectID: "tool", number: Int(n), heading: o["heading"]?.string ?? "", intExt: ie,
                           location: o["location"]?.string ?? "", timeOfDay: o["timeOfDay"]?.string ?? "",
                           characters: o["characters"]?.list?.compactMap { $0.string } ?? [],
                           speakingCharacters: o["speaking"]?.list?.compactMap { $0.string } ?? [],
                           dialogueLineCount: Int(o["dialogueLines"]?.number ?? 0), props: o["props"]?.list?.compactMap { $0.string } ?? [],
                           vfxNotes: o["vfx"]?.list?.compactMap { $0.string } ?? [], emotionalBeat: o["beat"]?.string,
                           pageEighths: Int(o["eighths"]?.number ?? 1), estimatedSeconds: Int(o["seconds"]?.number ?? 0),
                           requiresLiveAction: { if case .bool(let b) = o["live"] { return b }; return false }(),
                           requiresDigitalCoStar: { if case .bool(let b) = o["digital"] { return b }; return false }())
    }

    static func owners(_ v: SkillValue?) -> Set<String> {
        Set((v?.list?.compactMap { $0.string } ?? v?.string?.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) } ?? []).map { $0.uppercased() })
    }

    /// Registers core tools. Returns the registered tool ids.
    @discardableResult
    public static func register(in forge: SkillForge) throws -> [String] {
        forge.fixtures["fountainText"] = .string(sampleFountain)
        forge.fixtures["ownerList"] = .list([.string("BEAU")])

        let parse = NativeTool(id: "script.parse", summary: "Parse Fountain screenplay text", inputs: ["text": "fountainText"],
                               outputs: ["screenplay": "screenplay"]) { a in
            guard let t = a["text"]?.string else { throw SkillForgeError.missingInput("text") }
            let sp = FountainParser.parse(t)
            return ["screenplay": .object(["fountain": .string(FountainParser.write(sp)), "scenes": .number(Double(sp.sceneCount)),
                                           "title": .string(sp.titlePage["title"] ?? "")])]
        }
        try forge.registerNative(parse, provides: ["script.import", "script.parse"], tests: [
            ValidationTest(name: "parses fixture", inputs: ["text": .string(sampleFountain)], assertions: [.exists("screenplay")])])

        let breakdown = NativeTool(id: "script.breakdown", summary: "Scene breakdown from a parsed screenplay",
                                   inputs: ["screenplay": "screenplay"], outputs: ["scenes": "sceneList", "characters": "characterList"]) { a in
            guard let f = a["screenplay"]?.object?["fountain"]?.string else { throw SkillForgeError.missingInput("screenplay") }
            let r = SceneBreakdownEngine(ownerCharacters: owners(a["owners"])).breakdown(FountainParser.parse(f), projectID: "tool")
            return ["scenes": .list(r.scenes.map(sceneValue)),
                    "characters": .list(r.characters.map { .object(["name": .string($0.name), "scenes": .number(Double($0.sceneCount)), "lines": .number(Double($0.dialogueLineCount))]) })]
        }
        try forge.registerNative(breakdown, provides: ["script.breakdown"], tests: [
            ValidationTest(name: "two scenes in fixture",
                           inputs: ["screenplay": .object(["fountain": .string(sampleFountain)])],
                           assertions: [.minCount("scenes", 2), .minCount("characters", 2)])])

        let shotlist = NativeTool(id: "plan.shotlist", summary: "Coverage plan with co-star markers and eyelines",
                                  inputs: ["scenes": "sceneList"], outputs: ["shots": "shotList"]) { a in
            let scenes = (a["scenes"]?.list ?? []).compactMap(scene(from:))
            let shots = ShotListGenerator(ownerCharacters: owners(a["owners"])).shotList(scenes)
            return ["shots": .list(shots.map { .object(["slate": .string("\($0.sceneNumber)\($0.shot)"), "framing": .string($0.framing),
                                                         "description": .string($0.description), "eyeline": .string($0.eyelineNote)]) })]
        }
        try forge.registerNative(shotlist, provides: ["plan.shotlist"], tests: [
            ValidationTest(name: "shots for one scene",
                           inputs: ["scenes": .list([.object(["number": 1, "heading": .string("INT. POOL - NIGHT"), "location": .string("POOL"),
                                                               "characters": .list([.string("BEAU"), .string("OLIVER")]), "speaking": .list([.string("BEAU")])])])],
                           assertions: [.minCount("shots", 2)])])

        let schedule = NativeTool(id: "plan.schedule", summary: "Stripboard schedule for live-action scenes",
                                  inputs: ["scenes": "sceneList"], outputs: ["days": "schedule"]) { a in
            let scenes = (a["scenes"]?.list ?? []).compactMap(scene(from:))
            let days = ProductionScheduler().schedule(scenes: scenes, shots: ShotListGenerator(ownerCharacters: owners(a["owners"])).shotList(scenes))
            return ["days": .list(days.map { .object(["day": .number(Double($0.day)), "location": .string($0.location),
                                                       "scenes": .list($0.sceneNumbers.map { .number(Double($0)) })]) })]
        }
        try forge.registerNative(schedule, provides: ["plan.schedule"], tests: [
            ValidationTest(name: "schedules live scenes",
                           inputs: ["scenes": .list([.object(["number": 1, "location": .string("POOL"), "timeOfDay": .string("NIGHT"), "live": .bool(true), "eighths": 8])])],
                           assertions: [.minCount("days", 1)])])

        let dialogue = NativeTool(id: "text.extractDialogue", summary: "Extract dialogue lines with speakers",
                                  inputs: ["screenplay": "screenplay"], outputs: ["lines": "dialogueLines"]) { a in
            guard let f = a["screenplay"]?.object?["fountain"]?.string else { throw SkillForgeError.missingInput("screenplay") }
            var out: [SkillValue] = [], speaker = ""
            for el in FountainParser.parse(f).elements {
                if case .character(let n, _, _) = el { speaker = n }
                if case .dialogue(let d) = el { out.append(.object(["speaker": .string(speaker), "text": .string(d)])) }
            }
            return ["lines": .list(out)]
        }
        try forge.registerNative(dialogue, provides: ["script.dialogue"], tests: [
            ValidationTest(name: "dialogue fixture", inputs: ["screenplay": .object(["fountain": .string(sampleFountain)])], assertions: [.minCount("lines", 3)])])

        let srt = NativeTool(id: "subtitle.srtFromDialogue", summary: "SRT subtitles from dialogue (reading-speed timing)",
                             inputs: ["lines": "dialogueLines"], outputs: ["srt": "srtText"]) { a in
            var t = 0.0, n = 1, s = ""
            func ts(_ x: Double) -> String {
                let ms = Int((x * 1000).rounded())
                return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, (ms / 60_000) % 60, (ms / 1000) % 60, ms % 1000)
            }
            for l in a["lines"]?.list ?? [] {
                guard let text = l.object?["text"]?.string else { continue }
                let dur = max(1.2, Double(text.count) / 15.0)   // ~15 characters per second reading speed
                s += "\(n)\n\(ts(t)) --> \(ts(t + dur))\n\(text)\n\n"; t += dur + 0.2; n += 1
            }
            return ["srt": .string(s)]
        }
        try forge.registerNative(srt, provides: ["subtitle.srt"], tests: [
            ValidationTest(name: "one cue", inputs: ["lines": .list([.object(["speaker": .string("A"), "text": .string("Hello there")])])],
                           assertions: [.contains("srt", "00:00:00,000 --> ")])])

        let canon = NativeTool(id: "canon.check", summary: "Check adaptation text against locked canon",
                               inputs: ["text": "adaptationText", "canon": "canonList"], outputs: ["passed": "bool", "violations": "violationList"]) { a in
            let elements = (a["canon"]?.list ?? []).compactMap { v -> CanonElement? in
                guard let o = v.object, let st = o["statement"]?.string else { return nil }
                return CanonElement(projectID: "tool", category: .storyline, statement: st,
                                    requiredTerms: o["required"]?.list?.compactMap { $0.string } ?? [],
                                    forbiddenTerms: o["forbidden"]?.list?.compactMap { $0.string } ?? [])
            }
            let r = CanonLock(elements: elements).check(adaptationText: a["text"]?.string ?? "")
            return ["passed": .bool(r.passed), "violations": .list(r.violations.map { .string($0.statement) })]
        }
        try forge.registerNative(canon, provides: ["canon.check"], tests: [
            ValidationTest(name: "detects missing canon", inputs: ["text": .string("Oliver swims."),
                           "canon": .list([.object(["statement": .string("Beau exists"), "required": .list([.string("Beau")])])])],
                           assertions: [.equals("passed", .bool(false))])])
        return forge.tools.keys.sorted()
    }

    /// Store-backed service skills (operate on a project database).
    public static func registerServices(in forge: SkillForge, store: ProjectStore, pipeline: ProductionPipeline?) throws {
        let assemble = NativeTool(id: "timeline.assemble", summary: "Assemble a first cut from best takes in script order",
                                  inputs: ["projectID": "projectID"], outputs: ["timelineID": "timelineID", "missingScenes": "intList"]) { a in
            guard let p = a["projectID"]?.string else { throw SkillForgeError.missingInput("projectID") }
            let (tl, rep) = try FirstCutAssembler().assemble(projectID: p, name: a["name"]?.string ?? "First Cut",
                                                             scenes: try store.all(SceneRecord.self, projectID: p), takes: try store.all(Take.self, projectID: p),
                                                             assets: try store.all(MediaAsset.self, projectID: p), title: try store.fetch(Project.self, id: p)?.title)
            try store.save(tl)
            return ["timelineID": .string(tl.id), "missingScenes": .list(rep.missingScenes.map { .number(Double($0)) })]
        }
        try forge.registerNative(assemble, provides: ["timeline.assemble"])
        let actor = NativeTool(id: "actor.profile", summary: "Create a persistent fictional digital actor profile",
                               inputs: ["projectID": "projectID", "name": "string"], outputs: ["actorID": "actorID"]) { a in
            guard let p = a["projectID"]?.string, let n = a["name"]?.string else { throw SkillForgeError.missingInput("projectID/name") }
            let act = DigitalActor(projectID: p, actorName: n, characterName: a["character"]?.string, consent: ConsentRecord(subject: .fictional))
            try store.save(act)
            return ["actorID": .string(act.id)]
        }
        try forge.registerNative(actor, provides: ["actor.profile"])
        let adapt = NativeTool(id: "script.adaptPlan", summary: "Structural adaptation plan from imported source (acts ← chapters, runtime, canon verification)",
                               inputs: ["projectID": "projectID"], outputs: ["documentID": "documentID", "acts": "actList"]) { a in
            guard let p = a["projectID"]?.string, let project = try store.fetch(Project.self, id: p) else { throw SkillForgeError.missingInput("projectID") }
            let mode = AdaptationMode(rawValue: a["mode"]?.string ?? "") ?? (project.format == .holidayFeature ? .christmasHoliday : .featureFilm)
            guard let src = try store.sourceDocuments(projectID: p).last(where: { FountainParser.parse($0.extractedText).sceneCount == 0 }) else {
                throw SkillForgeError.missingInput("an imported book or prose source (EPUB/PDF/DOCX/TXT)") }
            let doc = try DocumentImporter().importDocument(filename: src.filename, data: src.content)
            let runtime = Double(project.targetRuntimeMinutes.map { ($0.lowerBound + $0.upperBound) / 2 } ?? 100)
            let planner = AdaptationPlanner()
            let acts = planner.plan(chapters: doc.chapters, mode: mode, runtimeMinutes: runtime)
            let names = try store.all(CharacterProfile.self, projectID: p).map { $0.name.capitalized }
            let lock = CanonLock(elements: try store.all(CanonElement.self, projectID: p))
            let verified = lock.verified(against: doc.text)
            for e in verified { try store.save(e) }
            var md = "# Adaptation Plan — \(mode.displayName)\n\nSource: \(src.filename) (immutable, sha256 \(src.sha256.prefix(12))…), \(doc.wordCount) words, \(doc.chapters.count) chapters. Target runtime \(Int(runtime)) min.\n\n"
            for act in acts {
                md += "## \(act.act) — \(String(format: "%.0f", act.targetMinutes)) min\n\n"
                md += act.sourceChapters.isEmpty ? "_No source chapters map here: new material for this adaptation (creative addition)._\n\n" : "Source chapters: \(act.sourceChapters.joined(separator: ", "))\n\n"
                let text = doc.chapters.filter { act.sourceChapters.contains($0.title) }.map { $0.text }.joined(separator: "\n")
                if !text.isEmpty { md += "Extractive summary: " + planner.summarise(text, characterNames: names, maxSentences: 3) + "\n\n" }
            }
            md += "## Canon verification\n\n\(verified.filter { $0.verifiedAgainstSource }.count)/\(verified.count) locked canon elements found in this source.\n\n"
            md += "_Screen-ready scene drafting from this plan uses the local language model when one is installed; this plan itself is deterministic._\n"
            let d = ProductionDocument(projectID: p, docType: "adaptation-plan", title: "Adaptation Plan", body: md, generatedBy: "jarvis-rules")
            try store.save(d)
            return ["documentID": .string(d.id), "acts": .list(acts.map { .object(["act": .string($0.act), "chapters": .list($0.sourceChapters.map { .string($0) }), "minutes": .number($0.targetMinutes)]) })]
        }
        try forge.registerNative(adapt, provides: ["script.adaptPlan"])
        if let pipeline {
            let begin = NativeTool(id: "pipeline.beginProduction", summary: "JARVIS — BEGIN PRODUCTION (18-step job)",
                                   inputs: ["projectID": "projectID"], outputs: ["jobID": "jobID"]) { a in
                guard let p = a["projectID"]?.string else { throw SkillForgeError.missingInput("projectID") }
                return ["jobID": .string(try pipeline.begin(projectID: p).id)]
            }
            try forge.registerNative(begin, provides: ["pipeline.beginProduction"])
        }
        let qc = NativeTool(id: "qc.run", summary: "Continuity and technical QC", inputs: ["projectID": "projectID"], outputs: ["issues": "issueList"]) { a in
            guard let p = a["projectID"]?.string else { throw SkillForgeError.missingInput("projectID") }
            let issues = QualityControl().run(scenes: try store.all(SceneRecord.self, projectID: p), takes: try store.all(Take.self, projectID: p),
                                              assets: try store.all(MediaAsset.self, projectID: p), timeline: try store.all(Timeline.self, projectID: p).last,
                                              actors: try store.all(DigitalActor.self), characters: try store.all(CharacterProfile.self, projectID: p), projectID: p)
            return ["issues": .list(issues.map { .string("[\($0.severity.rawValue)] \($0.message)") })]
        }
        try forge.registerNative(qc, provides: ["qc.continuity", "qc.technical"])
    }
}
