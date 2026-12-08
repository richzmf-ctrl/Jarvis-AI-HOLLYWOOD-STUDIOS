import Foundation

/// JARVIS — BEGIN PRODUCTION. An 18-step persistent job; each step is checkpointed in SQLite.
public final class ProductionPipeline {
    public static let jobKind = "begin-production"
    public let store: ProjectStore
    public let queue: JobQueue
    public var services: MediaServices
    public var ownerCharacters: Set<String>

    public init(store: ProjectStore, queue: JobQueue, services: MediaServices = MediaServices(), ownerCharacters: Set<String>) {
        self.store = store; self.queue = queue; self.services = services
        self.ownerCharacters = Set(ownerCharacters.map { $0.uppercased() })
        queue.register(kind: Self.jobKind) { [unowned self] params in self.steps(projectID: params["projectID"] ?? "") }
    }

    @discardableResult
    public func begin(projectID: String) throws -> JobRecord {
        try queue.enqueue(projectID: projectID, kind: Self.jobKind, title: "JARVIS — BEGIN PRODUCTION", params: ["projectID": projectID])
    }

    func doc(_ p: String, _ type: String, _ title: String, _ body: String) throws {
        var d = try store.all(ProductionDocument.self, projectID: p).first { $0.docType == type }
            ?? ProductionDocument(projectID: p, docType: type, title: title, body: body, generatedBy: "jarvis-rules", version: 0)
        if d.body != body || d.version == 0 { d.body = body; d.version += 1; d.updatedAt = Date() }
        try store.save(d)
    }

    func steps(projectID p: String) -> [JobStep] {
        [
            JobStep("Import and analyse the selected script") { ctx in
                guard let src = try self.store.primaryScreenplay(projectID: p) else {
                    return .needsUser("Import a screenplay (Fountain/TXT/DOCX/PDF) into the Writers' Room, then resume.")
                }
                let sp = FountainParser.parse(src.extractedText)
                ctx.checkpoint["sourceID"] = src.id
                ctx.checkpoint["sceneCount"] = String(sp.sceneCount)
                ctx.log("parsed \(sp.sceneCount) scenes from \(src.filename)")
                return .done
            },
            JobStep("Create the production project") { ctx in
                guard try self.store.fetch(Project.self, id: p) != nil else { throw JobError.notFound(p) }
                _ = try self.store.projectDirectory(p)
                return .done
            },
            JobStep("Identify all characters and locations") { ctx in
                guard let srcID = ctx.checkpoint["sourceID"], let src = try self.store.sourceDocuments(projectID: p).first(where: { $0.id == srcID }) else { throw JobError.notFound("source") }
                let result = SceneBreakdownEngine(ownerCharacters: self.ownerCharacters).breakdown(FountainParser.parse(src.extractedText), projectID: p, sourceDocumentID: src.id)
                try self.store.db.transaction {
                    let existingScenes = Dictionary(try self.store.all(SceneRecord.self, projectID: p).map { ($0.number, $0) }, uniquingKeysWith: { a, _ in a })
                    for var s in result.scenes {
                        if let old = existingScenes[s.number] { s.id = old.id; s.status = old.status }
                        try self.store.save(s)
                    }
                    let existingChars = try self.store.all(CharacterProfile.self, projectID: p)
                    for var c in result.characters {
                        if let old = existingChars.first(where: { $0.name == c.name }) {
                            c.id = old.id; c.biography = old.biography; c.personality = old.personality; c.digitalActorID = old.digitalActorID
                            c.canonLocked = old.canonLocked; c.age = old.age; c.speakingStyle = old.speakingStyle
                        }
                        try self.store.save(c)
                    }
                    let existingLocs = try self.store.all(LocationRecord.self, projectID: p)
                    for var l in result.locations {
                        if let old = existingLocs.first(where: { $0.name == l.name }) { l.id = old.id; l.virtualSetID = old.virtualSetID; l.description = old.description; l.seasonalVariant = old.seasonalVariant }
                        try self.store.save(l)
                    }
                }
                ctx.log("\(result.scenes.count) scenes, \(result.characters.count) characters, \(result.locations.count) locations")
                return .done
            },
            JobStep("Create the production budget and resource estimate") { ctx in
                let scenes = try self.store.all(SceneRecord.self, projectID: p)
                let shots = ShotListGenerator(ownerCharacters: self.ownerCharacters).shotList(scenes)
                let days = ProductionScheduler().schedule(scenes: scenes, shots: shots)
                let mode = try self.store.fetch(Project.self, id: p)?.mode ?? .studio
                try self.doc(p, "budget", "Budget & Resource Estimate", ResourceEstimate.estimate(scenes: scenes, shots: shots, days: days, mode: mode).markdown)
                return .done
            },
            JobStep("Separate live-action scenes from digital production tasks") { ctx in
                let scenes = try self.store.all(SceneRecord.self, projectID: p).sorted { $0.number < $1.number }
                var md = "# Live-Action vs Digital Production Split\n\n| Scene | Heading | Owner films | Digital co-stars |\n|---|---|---|---|\n"
                for s in scenes {
                    let live = s.characters.filter { self.ownerCharacters.contains($0) }
                    let dig = s.characters.filter { !self.ownerCharacters.contains($0) }
                    md += "| \(s.number) | \(s.heading) | \(live.isEmpty ? "—" : live.joined(separator: ", ")) | \(dig.isEmpty ? "—" : dig.joined(separator: ", ")) |\n"
                }
                try self.doc(p, "live-digital-split", "Live-Action vs Digital Split", md)
                return .done
            },
            JobStep("Prepare digital actor profiles") { ctx in
                var chars = try self.store.all(CharacterProfile.self, projectID: p)
                let actors = try self.store.all(DigitalActor.self)
                var created = 0
                for i in chars.indices where chars[i].performer == .digitalActor && chars[i].digitalActorID == nil {
                    if let existing = actors.first(where: { $0.characterName?.uppercased() == chars[i].name }) {
                        chars[i].digitalActorID = existing.id
                    } else {
                        let a = DigitalActor(projectID: p, actorName: "\(chars[i].name.capitalized) (digital)", characterName: chars[i].name,
                                             personality: chars[i].personality.joined(separator: ", "), speakingStyle: chars[i].speakingStyle,
                                             consent: ConsentRecord(subject: .fictional, notes: "Fictional digital actor created by JARVIS from the script breakdown."))
                        try self.store.save(a); chars[i].digitalActorID = a.id; created += 1
                    }
                    try self.store.save(chars[i])
                }
                ctx.log("created \(created) draft digital actor profiles")
                return .done
            },
            JobStep("Prepare environments and assets") { ctx in
                var locs = try self.store.all(LocationRecord.self, projectID: p)
                let sets = try self.store.all(VirtualSet.self)
                for i in locs.indices where locs[i].virtualSetID == nil {
                    if let s = sets.first(where: { $0.name.uppercased() == locs[i].name.uppercased() }) { locs[i].virtualSetID = s.id }
                    else {
                        let vs = VirtualSet(projectID: p, name: locs[i].name, category: locs[i].intExt == .exterior ? "exterior" : "interior",
                                            description: "Set plan generated from scenes \(locs[i].sceneNumbers.map(String.init).joined(separator: ", "))",
                                            geographyNotes: "Times of day used: \(locs[i].timesOfDay.joined(separator: ", "))")
                        try self.store.save(vs); locs[i].virtualSetID = vs.id
                    }
                    try self.store.save(locs[i])
                }
                return .done
            },
            JobStep("Generate filming instructions") { ctx in
                let scenes = try self.store.all(SceneRecord.self, projectID: p)
                let shots = ShotListGenerator(ownerCharacters: self.ownerCharacters).shotList(scenes)
                for old in try self.store.all(ShotPlan.self, projectID: p) { try self.store.delete(ShotPlan.self, id: old.id) }
                for s in shots { try self.store.save(s) }
                let days = ProductionScheduler().schedule(scenes: scenes, shots: shots)
                var md = "# Live-Action Recording Instructions\n\n"
                md += "General: lock the iPhone on a tripod for every composite shot; record 3 s of clean plate (empty frame) after each setup; keep the key light direction consistent per set.\n\n"
                for d in days {
                    md += "## Day \(d.day) — \(d.location) (\(d.timeOfDay)) — \(d.pageEighths / 8) \(d.pageEighths % 8)/8 pages, \(d.setups) setups\n\n"
                    for n in d.sceneNumbers {
                        for sh in shots where sh.sceneNumber == n && !sh.liveActionPerformers.isEmpty {
                            md += "- **\(n)\(sh.shot)** \(sh.framing), \(sh.cameraMovement), \(sh.lens): \(sh.description)\n"
                            if !sh.eyelineNote.isEmpty { md += "  - Eyeline: \(sh.eyelineNote)\n" }
                            for m in sh.coStarMarkers { md += "  - Co-star marker: \(m.character) at x \(Int(m.x*100))%, y \(Int(m.y*100))%, height \(Int(m.heightFraction*100))% of frame\n" }
                            md += "  - Lighting: \(sh.lightingNote)\n"
                        }
                    }
                    md += "\n"
                }
                try self.doc(p, "recording-instructions", "Live-Action Recording Instructions", md)
                var sched = "# Production Schedule\n\n| Day | Location | Time | Scenes | Pages | Setups |\n|---|---|---|---|---|---|\n"
                for d in days { sched += "| \(d.day) | \(d.location) | \(d.timeOfDay) | \(d.sceneNumbers.map(String.init).joined(separator: ", ")) | \(String(format: "%.1f", Double(d.pageEighths) / 8)) | \(d.setups) |\n" }
                try self.doc(p, "schedule", "Production Schedule", sched)
                ctx.log("\(shots.count) shots over \(days.count) shooting days")
                return .done
            },
            JobStep("Guide the owner through recording live-action scenes") { ctx in
                let scenes = try self.store.all(SceneRecord.self, projectID: p).filter { $0.requiresLiveAction }
                let takes = try self.store.all(Take.self, projectID: p)
                let missing = scenes.filter { s in !takes.contains { $0.sceneNumber == s.number } }.map { $0.number }.sorted()
                ctx.checkpoint["scenesAwaitingTakes"] = missing.map(String.init).joined(separator: ",")
                if !missing.isEmpty {
                    return .needsUser("Record live-action takes in the Camera studio for scene(s): \(missing.prefix(20).map(String.init).joined(separator: ", "))\(missing.count > 20 ? " …(\(missing.count) total)" : ""). Resume when done.")
                }
                return .done
            },
            JobStep("Import and organise recorded takes") { ctx in
                let assets = Dictionary(uniqueKeysWithValues: try self.store.all(MediaAsset.self, projectID: p).map { ($0.id, $0) })
                for t in try self.store.all(Take.self, projectID: p) {
                    guard var a = assets[t.assetID] else { throw JobError.notFound("media for take \(t.slate)") }
                    if a.durationSeconds == nil, let probe = self.services.probe {
                        let (d, w, h, f) = try probe(try self.store.url(for: a))
                        a.durationSeconds = d; a.width = w; a.height = h; a.frameRate = f
                        try self.store.save(a)
                    }
                    if var s = try self.store.all(SceneRecord.self, projectID: p).first(where: { $0.number == t.sceneNumber }), s.status == .scripted || s.status == .scheduled {
                        s.status = .filmed; try self.store.save(s)
                    }
                }
                return .done
            },
            JobStep("Process digital performances") { ctx in
                let shots = try self.store.all(ShotPlan.self, projectID: p).filter { !$0.digitalPerformers.isEmpty }
                if shots.isEmpty { ctx.log("no digital performances required"); return .done }
                // Only shots that were actually recorded need a co-star layer now; fully digital shots are listed separately.
                let takes = try self.store.all(Take.self, projectID: p)
                let layers = try self.store.all(MediaAsset.self, projectID: p).filter { $0.tags.contains("costar") }
                let recorded = shots.filter { sh in sh.liveActionPerformers.isEmpty || takes.contains { $0.sceneNumber == sh.sceneNumber && $0.shot == sh.shot } }
                let needing = recorded.filter { sh in !layers.contains { $0.tags.contains(sh.id) } }
                ctx.checkpoint["shotsNeedingCoStarLayers"] = String(needing.count)
                if needing.isEmpty { ctx.log("all \(recorded.count) recorded shot(s) with co-stars have a co-star layer"); return .done }
                guard let render = self.services.renderDigitalActor else {
                    return .needsUser("\(needing.count) shot(s) need digital co-star performances, but no on-device digital-actor renderer is installed. Options: (1) record a practical stand-in and use it as the co-star plate, (2) import pre-rendered co-star clips per shot in the VFX studio, or (3) pair the companion computer with a supported renderer. Resume once each shot has a co-star layer.")
                }
                let actors = try self.store.all(DigitalActor.self)
                let chars = try self.store.all(CharacterProfile.self, projectID: p)
                var done = Set((ctx.checkpoint["renderedShots"] ?? "").split(separator: ",").map(String.init))
                for sh in needing where !done.contains(sh.id) {
                    if ctx.shouldStop { return .needsUser("Paused during digital performance rendering") }
                    for name in sh.digitalPerformers {
                        guard let actorID = chars.first(where: { $0.name == name })?.digitalActorID, let actor = actors.first(where: { $0.id == actorID }) else { continue }
                        guard actor.validate().isEmpty else { return .needsUser("\(actor.actorName): consent/reference validation failed — fix in Digital Actors.") }
                        let url = try render(sh, actor)
                        _ = try self.store.ingestFile(projectID: p, at: url, kind: .render, tags: ["costar", sh.id, name], moveInsteadOfCopy: true)
                    }
                    done.insert(sh.id); ctx.checkpoint["renderedShots"] = done.sorted().joined(separator: ","); try ctx.saveCheckpoint()
                }
                return .done
            },
            JobStep("Composite actors and environments") { ctx in
                let shots = try self.store.all(ShotPlan.self, projectID: p).filter { !$0.needsVFX.isEmpty && !$0.liveActionPerformers.isEmpty }
                let takes = try self.store.all(Take.self, projectID: p)
                let assets = try self.store.all(MediaAsset.self, projectID: p)
                let todo = shots.filter { sh in takes.contains { $0.sceneNumber == sh.sceneNumber && $0.shot == sh.shot } }
                if todo.isEmpty { ctx.log("no composites required for recorded shots"); return .done }
                guard let composite = self.services.composite else {
                    return .needsUser("\(todo.count) recorded shot(s) need compositing, which requires the iOS Vision/Core Image compositor or the companion computer. Open the VFX studio on iPhone to process them.")
                }
                var done = Set((ctx.checkpoint["compositedShots"] ?? "").split(separator: ",").map(String.init))
                for sh in todo where !done.contains(sh.id) {
                    if ctx.shouldStop { return .needsUser("Paused during compositing") }
                    guard let take = FirstCutAssembler.bestTake(takes.filter { $0.sceneNumber == sh.sceneNumber && $0.shot == sh.shot }),
                          let asset = assets.first(where: { $0.id == take.assetID }) else { continue }
                    let layer = assets.first { $0.tags.contains("costar") && $0.tags.contains(sh.id) }.flatMap { try? self.store.url(for: $0) }
                    let out = try composite(sh, asset, layer)
                    var comp = try self.store.ingestFile(projectID: p, at: out, kind: .render, tags: ["composite", sh.id], derivedFrom: asset.id, moveInsteadOfCopy: true)
                    if let probe = self.services.probe {
                        let (d, w, h, f) = try probe(try self.store.url(for: comp))
                        comp.durationSeconds = d; comp.width = w; comp.height = h; comp.frameRate = f; try self.store.save(comp)
                    }
                    var t = take; t.notes += (t.notes.isEmpty ? "" : "\n") + "composite: \(comp.id)"; try self.store.save(t)
                    done.insert(sh.id); ctx.checkpoint["compositedShots"] = done.sorted().joined(separator: ","); try ctx.saveCheckpoint()
                }
                return .done
            },
            JobStep("Complete available visual effects") { ctx in
                // Environmental effects are applied as timeline effects at assembly/export; record which scenes need them.
                let scenes = try self.store.all(SceneRecord.self, projectID: p).filter { !$0.vfxNotes.isEmpty }
                ctx.checkpoint["vfxScenes"] = scenes.map { String($0.number) }.joined(separator: ",")
                var md = "# VFX Breakdown\n\n"
                for s in scenes.sorted(by: { $0.number < $1.number }) { md += "- Scene \(s.number) (\(s.heading)): \(s.vfxNotes.joined(separator: "; "))\n" }
                try self.doc(p, "vfx-breakdown", "VFX Breakdown", md)
                return .done
            },
            JobStep("Assemble the film") { ctx in
                let project = try self.store.fetch(Project.self, id: p)
                var assets = try self.store.all(MediaAsset.self, projectID: p)
                var takes = try self.store.all(Take.self, projectID: p)
                // Prefer composited renders where they exist.
                for i in takes.indices {
                    if let compID = takes[i].notes.components(separatedBy: "composite: ").last?.split(separator: "\n").first.map(String.init),
                       takes[i].notes.contains("composite: "), var comp = assets.first(where: { $0.id == compID }) {
                        if comp.durationSeconds == nil, let src = assets.first(where: { $0.id == takes[i].assetID }) { comp.durationSeconds = src.durationSeconds; assets.removeAll { $0.id == comp.id }; assets.append(comp) }
                        takes[i].assetID = compID
                    }
                }
                let (tl, report) = try FirstCutAssembler().assemble(projectID: p, name: "First Cut", scenes: try self.store.all(SceneRecord.self, projectID: p),
                                                                    takes: takes, assets: assets, title: project?.title)
                if let old = try self.store.all(Timeline.self, projectID: p).first(where: { $0.name == "First Cut" }) {
                    var t = tl; t.id = old.id; t.revision = old.revision + 1; try self.store.save(t)
                } else { try self.store.save(tl) }
                ctx.checkpoint["cutScenes"] = report.includedScenes.map(String.init).joined(separator: ",")
                ctx.log("first cut: \(report.includedScenes.count) scenes, \(String(format: "%.1f", tl.duration)) s; missing \(report.missingScenes.count)")
                return .done
            },
            JobStep("Add music and sound") { ctx in
                guard var tl = try self.store.all(Timeline.self, projectID: p).first(where: { $0.name == "First Cut" }) else { throw JobError.notFound("First Cut") }
                if let mix = self.services.mixAudio { tl = try mix(tl); try self.store.save(tl) }
                else {
                    // Baseline mix: dialogue at unity, music bed ducked to -14 dB-ish, effects at -6 dB-ish.
                    for i in tl.tracks.indices where tl.tracks[i].kind == .audio {
                        if tl.tracks[i].name.contains("Music") { tl.tracks[i].volume = 0.2 } else if tl.tracks[i].name.contains("Effects") { tl.tracks[i].volume = 0.5 }
                    }
                    try self.store.save(tl)
                }
                let hasMusic = tl.tracks.contains { $0.name.contains("Music") && !$0.clips.isEmpty }
                if !hasMusic { ctx.log("no music clips on A2 — add owner-provided or locally generated music in the Sound studio (no on-device music model is bundled)") }
                return .done
            },
            JobStep("Perform quality-control checks") { ctx in
                let issues = QualityControl().run(scenes: try self.store.all(SceneRecord.self, projectID: p), takes: try self.store.all(Take.self, projectID: p),
                                                  assets: try self.store.all(MediaAsset.self, projectID: p),
                                                  timeline: try self.store.all(Timeline.self, projectID: p).first { $0.name == "First Cut" },
                                                  actors: try self.store.all(DigitalActor.self), characters: try self.store.all(CharacterProfile.self, projectID: p), projectID: p)
                var md = "# Quality Control Report\n\n"
                md += issues.isEmpty ? "No issues found.\n" : issues.map { "- [\($0.severity.rawValue.uppercased())]\($0.scene.map { " scene \($0)" } ?? "") \($0.message)" }.joined(separator: "\n")
                try self.doc(p, "qc-report", "Quality Control Report", md)
                ctx.checkpoint["qcBlockers"] = String(issues.filter { $0.severity == .blocker }.count)
                return .done
            },
            JobStep("Present the finished cut for approval") { ctx in
                let approved = try self.store.all(ProductionDocument.self, projectID: p).contains { $0.docType == "cut-approval" && $0.body.hasPrefix("APPROVED") }
                if !approved { return .needsUser("Review the First Cut in Editing and approve it (or make changes), then resume to export.") }
                return .done
            },
            JobStep("Export the production") { ctx in
                guard let tl = try self.store.all(Timeline.self, projectID: p).first(where: { $0.name == "First Cut" }) else { throw JobError.notFound("First Cut") }
                guard let export = self.services.export else {
                    return .needsUser("Export requires AVFoundation (iPhone) or the companion renderer. Open Exports on the iPhone or run `jarvis-cli export` on the companion computer.")
                }
                let assets = try self.store.all(MediaAsset.self, projectID: p)
                var media: [String: String] = [:]
                for a in assets { media[a.id] = try self.store.url(for: a).path }
                let pkg = RenderPackage(timeline: tl, settings: ExportSettings(), media: media, outputName: "first-cut")
                let dir = try self.store.projectDirectory(p).appendingPathComponent("exports", isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let out = try export(pkg, dir.appendingPathComponent("first-cut.mp4"))
                ctx.checkpoint["export"] = out.path
                return .done
            },
        ]
    }
}
