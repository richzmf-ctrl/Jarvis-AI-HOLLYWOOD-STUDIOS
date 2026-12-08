import SwiftUI
import SwiftData

struct ScreenplayView: View {
    @Bindable var production: Production
    @Environment(\.modelContext) private var context
    @Environment(JarvisDirector.self) private var jarvis
    @Query private var studios: [Studio]
    @State private var performer = TableReadPerformer()
    @State private var clonedRead = ClonedTableRead()
    @State private var exportURL: URL?
    @State private var continuityReport: OmniContinuityReport?

    var body: some View {
        List {
            if let latest = production.latestScreenplay {
                Section("Latest revision") {
                    LabeledValue(label: "Stage", value: latest.stage)
                    LabeledValue(label: "Engine", value: latest.engine)
                    LabeledValue(label: "Estimated runtime", value: RuntimeEstimator.format(latest.estimatedMinutes * 60))
                    if !latest.note.isEmpty { DisclosureGroup("J.A.R.V.I.S. notes") { Text(latest.note).font(ZMF.label(11)).foregroundStyle(ZMF.muted) } }
                    HStack {
                        Button(latest.approved ? "Approved ✓" : "Check canon & approve") {
                            // Omniverse Continuity AI runs before every screenplay approval.
                            let report = OmniContinuity.check(production, context)
                            OmniContinuity.record(report, context)
                            continuityReport = report
                        }
                        .disabled(latest.approved)
                        Spacer()
                        Button("Save revision") {
                            let rev = ScreenplayRevision(stage: "Manual revision", fountainText: ScreenplayAssembler.fountain(for: production),
                                                         estimatedMinutes: ScreenplayAssembler.runtimeSummary(production).actual / 60, engine: "Edited by director")
                            rev.production = production
                            context.insert(rev)
                        }
                    }
                    .buttonStyle(.borderless).foregroundStyle(ZMF.gold)
                    Button { exportFountain(latest) } label: { Label("Export .fountain", systemImage: "square.and.arrow.up") }
                    if let exportURL { ShareLink(item: exportURL) { Label("Share screenplay file", systemImage: "doc") } }
                }
            } else {
                Section { Text("No screenplay yet. Run J.A.R.V.I.S. from the production hub.").foregroundStyle(ZMF.muted) }
            }
            Section("Digital table read (offline voices)") {
                if performer.isPlaying {
                    Text(performer.currentLine).font(ZMF.label(12)).foregroundStyle(.white)
                    Button("Stop") { performer.stop() }
                } else {
                    Button("Start table read (system voices)") {
                        let cast = Dictionary(production.characters.compactMap { c in c.actor.map { (c.name.uppercased(), $0) } }, uniquingKeysWith: { a, _ in a })
                        performer.perform(script: ScreenplayAssembler.fountain(for: production), cast: cast)
                        for c in production.characters { if let a = c.actor { CareerEngine.grant(to: a, activity: .tableRead, category: .conversation, approved: true, screenSeconds: 30, productionTitle: production.title, context: context, studio: nil) } }
                    }
                    .disabled(production.episodes.isEmpty)
                }
                if clonedRead.isRunning {
                    Text(clonedRead.currentLine).font(ZMF.label(12)).foregroundStyle(.white)
                    Text(clonedRead.status).font(ZMF.label(10)).foregroundStyle(ZMF.muted)
                    Button("Stop cloned read") { clonedRead.stop() }
                } else {
                    Button("Table read in cloned voices (on-device)") {
                        let cast = Dictionary(production.characters.compactMap { c in c.actor.map { (c.name.uppercased(), $0) } }, uniquingKeysWith: { a, _ in a })
                        clonedRead.perform(script: ScreenplayAssembler.fountain(for: production), cast: cast, registry: jarvis.models)
                    }
                    .disabled(production.episodes.isEmpty || jarvis.models.voiceCloneModel == nil)
                    if !clonedRead.status.isEmpty { Text(clonedRead.status).font(ZMF.label(10)).foregroundStyle(ZMF.muted) }
                }
                Text("Lines are spoken by CHARACTER, voiced by the cast actor. All voices are synthetic.").font(ZMF.label(10)).foregroundStyle(ZMF.muted)
            }
            ForEach(production.sortedEpisodes) { ep in
                Section("\(ep.code) · \(ep.title) · \(RuntimeEstimator.format(ep.estimatedSeconds))") {
                    if !ep.synopsis.isEmpty { Text(ep.synopsis).font(ZMF.label(12)).foregroundStyle(ZMF.muted) }
                    ForEach(ep.sortedScenes) { s in
                        NavigationLink { SceneTextEditor(scene: s) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(s.number). \(s.heading)").font(ZMF.label(13)).foregroundStyle(.white)
                                Text("\(RuntimeEstimator.format(s.estimatedSeconds)) · \(s.characterNames.joined(separator: ", "))").font(ZMF.label(10)).foregroundStyle(ZMF.muted)
                            }
                        }
                    }
                }
            }
            if !production.revisions.isEmpty {
                Section("Revision history") {
                    ForEach(production.revisions.sorted { $0.createdAt > $1.createdAt }) { r in
                        LabeledValue(label: r.createdAt.formatted(date: .abbreviated, time: .shortened), value: "\(r.stage)\(r.approved ? " ✓" : "")")
                    }
                }
            }
        }
        .sheet(item: $continuityReport) { report in
            NavigationStack {
                ContinuityApprovalSheet(production: production, report: report) {
                    guard let latest = production.latestScreenplay else { return }
                    latest.approved = true
                    production.status = ProductionStatus.preProduction.rawValue
                    OmniContinuity.commitCanon(production, context)
                    studios.first?.xp += 50
                    Haptics.success()
                }
            }
        }
        .zmfScreen().navigationTitle("Screenplay")
    }

    private func exportFountain(_ rev: ScreenplayRevision) {
        let safe = production.title.replacingOccurrences(of: "[^A-Za-z0-9]+", with: "_", options: .regularExpression)
        let url = MediaStore.exports.appendingPathComponent("\(safe).fountain")
        try? rev.fountainText.write(to: url, atomically: true, encoding: .utf8)
        exportURL = url
    }
}

struct SceneTextEditor: View {
    @Bindable var scene: SceneItem
    var body: some View {
        Form {
            Section("Heading") { TextField("Heading", text: $scene.heading) }
            Section("Summary") { TextField("Summary", text: $scene.summary, axis: .vertical) }
            Section("Screenplay (Fountain)") {
                TextEditor(text: $scene.screenplayText).font(.system(size: 13, design: .monospaced)).frame(minHeight: 380)
            }
            Section {
                LabeledValue(label: "Estimated", value: RuntimeEstimator.format(scene.estimatedSeconds))
                Stepper("Story day \(scene.storyDay)", value: $scene.storyDay, in: 1...999)
            }
        }
        .scrollContentBackground(.hidden).background(CinematicBackground())
        .navigationTitle("Scene \(scene.number)")
        .onChange(of: scene.screenplayText) { _, t in scene.estimatedSeconds = RuntimeEstimator.seconds(forFountain: t) }
    }
}

struct CastingView: View {
    @Bindable var production: Production
    @Environment(\.modelContext) private var context
    @Query private var actors: [DigitalActor]
    @State private var newRole = ""

    var body: some View {
        List {
            Section { Text("J.A.R.V.I.S. recommends actors from playing age, appearance, genre experience, relevant skills, voice samples, role continuity and permissions. You can always override.").font(ZMF.label(12)).foregroundStyle(ZMF.muted) }
            Section("Add role") {
                HStack { TextField("Character name", text: $newRole); Button("Add") { let c = StoryCharacter(name: newRole.uppercased(), role: .supporting); c.production = production; context.insert(c); newRole = "" }.disabled(newRole.isEmpty) }
            }
            ForEach(production.characters.sorted { $0.role.rawValue < $1.role.rawValue }) { role in
                Section("\(role.name) · \(role.role.rawValue)") {
                    if !role.summary.isEmpty { Text(role.summary).font(ZMF.label(12)).foregroundStyle(ZMF.muted) }
                    Picker("Role type", selection: Binding(get: { role.role }, set: { role.roleType = $0.rawValue })) { ForEach(RoleType.allCases) { Text($0.rawValue).tag($0) } }
                    TextField("Age range (e.g. 19-23)", text: Binding(get: { role.ageRange }, set: { role.ageRange = $0 }))
                    if let a = role.actor {
                        HStack {
                            StoredImage(file: a.headshotFile).frame(width: 40, height: 40).clipShape(Circle())
                            Text("Cast: \(a.displayName)").foregroundStyle(ZMF.success)
                            Spacer()
                            Button("Release") { role.actor = nil }.foregroundStyle(ZMF.danger).buttonStyle(.borderless)
                        }
                        NavigationLink("Audition room") { AuditionRoomView(role: role, production: production) }
                    }
                    let recs = CastingDirector.recommend(for: role, actors: actors, genres: production.genres)
                    ForEach(recs.prefix(4)) { r in
                        Button { role.actor = r.actor; Haptics.tap() } label: {
                            HStack {
                                StoredImage(file: r.actor.headshotFile).frame(width: 34, height: 34).clipShape(Circle())
                                VStack(alignment: .leading) {
                                    Text("\(r.actor.displayName) · score \(Int(r.score))").font(ZMF.label(13)).foregroundStyle(.white)
                                    Text(r.reasons.joined(separator: " · ")).font(ZMF.label(10)).foregroundStyle(ZMF.muted)
                                }
                                Spacer()
                                if role.actor === r.actor { Image(systemName: "checkmark.circle.fill").foregroundStyle(ZMF.gold) }
                            }
                        }
                    }
                    if recs.isEmpty { Text("No eligible actors (check permissions or create actors).").font(ZMF.label(11)).foregroundStyle(ZMF.warning) }
                }
            }
        }
        .zmfScreen().navigationTitle("Casting Director")
    }
}

/// Virtual auditions: several actors perform the same sides; the director compares measured takes and casts one.
struct AuditionRoomView: View {
    let role: StoryCharacter
    let production: Production
    @Environment(\.modelContext) private var context
    @Query private var actors: [DigitalActor]
    @Query private var studios: [Studio]
    @State private var candidate: DigitalActor?
    @State private var capturing = false
    @State private var results: [(actor: DigitalActor, url: URL, report: QualityReport)] = []
    @State private var analysing = false

    var body: some View {
        List {
            Section("Sides") {
                let line = production.allShots.first(where: { $0.actorNames.contains(role.name) && !$0.dialogue.isEmpty })?.dialogue ?? "Introduce yourself as \(role.name) in one line."
                Text(line).font(ZMF.label(13)).foregroundStyle(.white)
            }
            Section("Candidates") {
                ForEach(actors.filter { ConsentGuard.check($0, for: .likeness).allowed }) { a in
                    Button { candidate = a; capturing = true } label: { Label("Film audition: \(a.displayName)", systemImage: "video.badge.plus") }
                }
                if analysing { ProgressView() }
            }
            Section("Compare") {
                ForEach(results.indices, id: \.self) { i in
                    let r = results[i]
                    VStack(alignment: .leading) {
                        Text(r.actor.displayName).foregroundStyle(.white)
                        QualityReportView(report: r.report)
                        Button("Cast \(r.actor.displayName)") {
                            role.actor = r.actor
                            role.auditionTakeFile = MediaStore.relative(r.url)
                            CareerEngine.grant(to: r.actor, activity: .audition, category: .monologue, approved: true, screenSeconds: r.report.durationSeconds, productionTitle: production.title, context: context, studio: studios.first)
                            Haptics.success()
                        }
                        .foregroundStyle(ZMF.gold)
                    }
                }
            }
        }
        .zmfScreen().navigationTitle("Audition: \(role.name)")
        .fullScreenCover(isPresented: $capturing) {
            CameraCapture(mode: .video, onVideo: { url in
                guard let a = candidate else { return }
                analysing = true
                Task {
                    let rep = await QualityAnalyzer.analyze(videoURL: url, reference: QualityAnalyzer.referenceImage(for: a))
                    results.append((a, url, rep))
                    analysing = false
                }
            }).ignoresSafeArea()
        }
    }
}
