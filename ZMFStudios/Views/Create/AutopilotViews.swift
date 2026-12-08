import SwiftUI
import SwiftData

/// Upload a production development plan (and optionally a book to adapt); J.A.R.V.I.S. does the rest.
struct AutopilotStartView: View {
    var preloaded: URL? = nil
    @Environment(\.modelContext) private var context
    @Environment(JarvisDirector.self) private var jarvis
    @State private var picking = false
    @State private var pickingBook = false
    @State private var planText = ""
    @State private var planFile: String?
    @State private var book: SourceBook?
    @State private var rights = false
    @State private var status: String?
    @State private var reading = false
    @State private var created: Production?

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Production Autopilot", systemImage: "wand.and.stars.inverse").font(ZMF.title(22)).foregroundStyle(ZMF.gold)
                    Text("Upload your production development plan. J.A.R.V.I.S. reads all of it, then writes the screenplay, casts the characters, storyboards every shot with @character prompts, designs the VFX and SFX, films every scene with cloned voices, edits and exports the final cut. It stops for your approval after each big step.")
                        .font(ZMF.label(12)).foregroundStyle(ZMF.muted)
                }
                .listRowBackground(Color.clear)
            }
            Section {
                Button { picking = true } label: {
                    Label(planFile == nil ? "Upload development plan" : "Replace: \(planFile!)", systemImage: "doc.badge.plus")
                }
                if reading { ProgressView("Reading…") }
                if !planText.isEmpty {
                    LabeledValue(label: "Words", value: "\(TextUtils.wordCount(planText))")
                    Text(String(planText.prefix(600)) + (planText.count > 600 ? "…" : "")).font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                }
                DisclosureGroup("…or type / paste the plan") {
                    TextEditor(text: $planText).frame(minHeight: 160).font(ZMF.label(12))
                }
            } header: { Text("1 · Development plan") } footer: { Text("\(DocumentTypes.summary). Files from iCloud Drive, On My iPhone and other apps are copied into ZMF Studios.") }

            Section {
                Button { pickingBook = true } label: { Label(book == nil ? "Add a book to adapt (optional)" : "Book: \(book!.title)", systemImage: "book") }
                if book != nil { Toggle("I own or have the rights to adapt this book", isOn: $rights) }
            } header: { Text("2 · Source book (optional)") } footer: { Text("Adaptations follow the book's real storyline. Without recorded rights the production stays private.") }
            .documentPicker(isPresented: $pickingBook) { loadBook($0) }

            Section {
                Button(reading ? "Reading…" : "Start Autopilot") { start() }
                    .buttonStyle(GoldButtonStyle())
                    .disabled(reading || planText.trimmingCharacters(in: .whitespacesAndNewlines).count < 20 && book == nil || (book != nil && !rights && planText.isEmpty))
                LabeledValue(label: "Writer", value: jarvis.languageEngine.name)
                if !jarvis.languageEngine.isGenerative {
                    Text("No language model is available in this build, so text is assembled by the rule-based engine (not AI).").font(ZMF.label(11)).foregroundStyle(ZMF.warning)
                }
                if let status { Text(status).font(ZMF.label(11)).foregroundStyle(ZMF.muted) }
            }
        }
        .zmfScreen()
        .navigationTitle("Autopilot")
        .documentPicker(isPresented: $picking) { loadPlan($0) }
        .navigationDestination(item: $created) { AutopilotView(production: $0) }
        .task { if let preloaded, planText.isEmpty { loadPlan(preloaded); DocumentInbox.shared.pending = nil } }
    }

    private func loadPlan(_ url: URL) {
        reading = true
        status = "Reading \(url.lastPathComponent)…"
        Task {
            do {
                let doc = try await BookImporter.importBook(at: url)
                planText = doc.chapters.map { $0.title.hasPrefix("Section") || $0.title == "Full Text" ? $0.text : $0.title + "\n" + $0.text }.joined(separator: "\n\n")
                planFile = url.lastPathComponent
                status = "Loaded \(TextUtils.wordCount(planText)) words (\(doc.format))."
            } catch {
                status = error.localizedDescription
            }
            reading = false
        }
    }

    private func loadBook(_ url: URL) {
        reading = true
        status = "Reading the entire book…"
        Task {
            do {
                let rel = try MediaStore.importFile(from: url, into: MediaStore.books)
                let imported = try await BookImporter.importBook(at: MediaStore.root.appendingPathComponent(rel))
                let b = SourceBook(title: imported.title, fileName: rel, format: imported.format)
                b.author = imported.author
                b.pageCount = imported.pageCount
                context.insert(b)
                for (i, c) in imported.chapters.enumerated() {
                    let ch = Chapter(index: i, title: c.title, text: c.text)
                    ch.book = b
                    context.insert(ch)
                }
                b.wordCount = imported.chapters.reduce(0) { $0 + TextUtils.wordCount($1.text) }
                try? context.save()
                book = b
                status = "Book imported: \(imported.chapters.count) chapters, \(b.wordCount) words."
            } catch {
                status = error.localizedDescription
            }
            reading = false
        }
    }

    private func start() {
        let autopilot = ProductionAutopilot.shared
        let p = autopilot.createProduction(planText: planText, fileName: planFile, book: book, rightsConfirmed: rights, context: context)
        autopilot.start(p, context: context)
        created = p
    }
}

/// One production on autopilot: each stage, its result, and the approval buttons.
struct AutopilotView: View {
    @Bindable var production: Production
    @Environment(\.modelContext) private var context
    @Environment(JarvisDirector.self) private var jarvis
    @State private var notes = ""
    @State private var playing: PlayableURL?
    private var autopilot: ProductionAutopilot { ProductionAutopilot.shared }

    private var stage: AutopilotStage? { AutopilotStage(rawValue: production.autopilotStage) }
    private var running: Bool { autopilot.runningID == production.uid }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(production.title).font(ZMF.title(24)).foregroundStyle(ZMF.ivory)
                    Text("\(production.productionFormat.rawValue) · \(production.genres.joined(separator: ", "))").font(ZMF.label(12)).foregroundStyle(ZMF.muted)
                    if !production.logline.isEmpty { Text(production.logline).font(ZMF.label(13)).foregroundStyle(.white.opacity(0.85)) }
                }
                .listRowBackground(Color.clear)
                if running {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack { ProgressView(); Text(autopilot.status).font(ZMF.label(12)).foregroundStyle(.white).lineLimit(2) }
                        ProgressView(value: min(1, max(0, autopilot.progress)))
                        Button("Pause") { autopilot.cancel() }.foregroundStyle(ZMF.gold)
                    }
                } else if let e = autopilot.lastError, production.autopilotStage >= 0, !production.autopilotAwaitingApproval {
                    Text(e).font(ZMF.label(12)).foregroundStyle(ZMF.warning)
                }
            }

            Section("Stages") {
                ForEach(AutopilotStage.allCases) { s in
                    HStack(spacing: 10) {
                        Image(systemName: icon(for: s)).foregroundStyle(color(for: s)).frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.title).font(ZMF.label(14)).foregroundStyle(.white)
                            if s == stage, production.autopilotAwaitingApproval, let a = s.approval {
                                Text("Waiting for you: \(a)").font(ZMF.label(11)).foregroundStyle(ZMF.gold)
                            } else if s == stage && running {
                                Text("Working…").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                            }
                        }
                    }
                }
            }

            if let stage, production.autopilotAwaitingApproval, !running {
                Section {
                    review(stage)
                    Button(stage.approval ?? "Approve") { autopilot.approve(production, context: context) }
                        .buttonStyle(GoldButtonStyle())
                    TextField("Notes for a redo (optional): e.g. “make the ending happier”", text: $notes, axis: .vertical)
                    Button("Redo this step") { autopilot.redo(production, notes: notes, context: context); notes = "" }
                        .foregroundStyle(ZMF.warning)
                } header: { Text("Review") }
            } else if let stage, stage != .released, !running {
                Section {
                    Button(production.autopilotLog.isEmpty ? "Start" : "Continue: \(stage.title)") { autopilot.start(production, context: context) }
                        .buttonStyle(GoldButtonStyle())
                        .disabled(autopilot.isRunning || jarvis.isBusy)
                    if autopilot.isRunning { Text("Autopilot is busy with another production.").font(ZMF.label(11)).foregroundStyle(ZMF.muted) }
                }
            } else if stage == .released {
                Section("Released") {
                    finalCutRow
                    Text(production.productionStatus == .released ? "Premiered on ZMF+." : "Approved and kept private (rights).").font(ZMF.label(12)).foregroundStyle(ZMF.success)
                }
            }

            Section("Open departments") {
                NavigationLink("Production overview") { ProductionDetailView(production: production) }
                NavigationLink("Screenplay") { ScreenplayView(production: production) }
                NavigationLink("Casting") { CastingView(production: production) }
                NavigationLink("Scenes, shots & takes") { SceneBoardView(production: production) }
            }

            if !production.autopilotLog.isEmpty {
                Section("Autopilot log") {
                    Text(production.autopilotLog).font(.system(size: 11, design: .monospaced)).foregroundStyle(ZMF.muted).textSelection(.enabled)
                }
            }
        }
        .zmfScreen()
        .navigationTitle("Autopilot")
        .fullScreenCover(item: $playing) { p in
            FullScreenPlayer(url: p.url).overlay(alignment: .topTrailing) { Button { playing = nil } label: { Image(systemName: "xmark.circle.fill").font(.title) }.padding() }
        }
    }

    private func icon(for s: AutopilotStage) -> String {
        guard let cur = stage else { return "circle" }
        if s.rawValue < cur.rawValue || cur == .released { return "checkmark.circle.fill" }
        if s == cur { return production.autopilotAwaitingApproval ? "hand.raised.circle.fill" : s.symbol }
        return "circle"
    }

    private func color(for s: AutopilotStage) -> Color {
        guard let cur = stage else { return ZMF.muted }
        if s.rawValue < cur.rawValue || cur == .released { return ZMF.success }
        return s == cur ? ZMF.gold : ZMF.muted
    }

    @ViewBuilder private var finalCutRow: some View {
        if let f = production.finalCutFile, let u = MediaStore.url(f) {
            Button { playing = PlayableURL(url: u) } label: { Label("Play the final cut", systemImage: "play.rectangle.fill") }
            if !production.finalCutReport.isEmpty { Text(production.finalCutReport).font(ZMF.label(11)).foregroundStyle(ZMF.muted) }
        }
    }

    @ViewBuilder private func review(_ s: AutopilotStage) -> some View {
        switch s {
        case .development:
            LabeledValue(label: "Title", value: production.title)
            LabeledValue(label: "Format", value: production.productionFormat == .series ? "\(production.episodeCount) × \(production.targetMinutes) min series" : "\(production.productionFormat.rawValue), \(production.targetMinutes) min")
            if !production.synopsis.isEmpty { Text(production.synopsis).font(ZMF.label(12)).foregroundStyle(.white.opacity(0.85)) }
            if !production.visualStyle.isEmpty { LabeledValue(label: "Look", value: production.visualStyle) }
            ForEach(production.characters.sorted { $0.name < $1.name }) { c in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(c.name) · \(c.role.rawValue)\(c.ageRange.isEmpty ? "" : " · \(c.ageRange)")").font(ZMF.label(13)).foregroundStyle(.white)
                    if !c.summary.isEmpty { Text(c.summary).font(ZMF.label(11)).foregroundStyle(ZMF.muted) }
                }
            }
        case .screenplay:
            let scenes = production.sortedEpisodes.flatMap(\.sortedScenes)
            LabeledValue(label: "Scenes", value: "\(scenes.count)")
            LabeledValue(label: "Estimated runtime", value: RuntimeEstimator.format(ScreenplayAssembler.runtimeSummary(production).actual))
            if let rev = production.revisions.sorted(by: { $0.createdAt > $1.createdAt }).first {
                LabeledValue(label: "Written by", value: rev.engine)
                Text(String(rev.fountainText.prefix(1800))).font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.85))
            }
            NavigationLink("Read & edit the full screenplay") { ScreenplayView(production: production) }
        case .casting:
            ForEach(production.characters.sorted { $0.name < $1.name }) { c in
                HStack {
                    StoredImage(file: c.actor?.headshotFile).frame(width: 44, height: 44).clipShape(Circle())
                    VStack(alignment: .leading) {
                        Text(c.name).font(ZMF.label(13)).foregroundStyle(.white)
                        Text(c.actor.map { "played by \($0.displayName)" } ?? "not cast").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                    }
                }
            }
            NavigationLink("Change the cast") { CastingView(production: production) }
        case .storyboards, .design:
            let shots = production.allShots
            LabeledValue(label: "Storyboarded", value: "\(shots.filter { $0.storyboardFile != nil }.count)/\(shots.count)")
            ScrollView(.horizontal) {
                LazyHStack {
                    ForEach(shots.filter { $0.storyboardFile != nil }.prefix(40)) { s in
                        VStack(alignment: .leading, spacing: 4) {
                            StoredImage(file: s.storyboardFile).frame(width: 160, height: 90).clipShape(RoundedRectangle(cornerRadius: 6))
                            Text(StoryboardArtist.atPrompt(for: s)).font(ZMF.label(9)).foregroundStyle(ZMF.muted).lineLimit(2).frame(width: 160, alignment: .leading)
                            if let d = ShotDesign.decode(s.aiDesign), !d.summary.isEmpty {
                                Text(d.summary).font(ZMF.label(9)).foregroundStyle(ZMF.gold).lineLimit(3).frame(width: 160, alignment: .leading)
                            }
                        }
                    }
                }
            }
            .frame(height: 170)
        case .filming:
            finalCutRow
            Text("Approving publishes it on ZMF+ (unless the rights are unrecorded, in which case it stays private).").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
        case .released:
            EmptyView()
        }
    }
}
