import SwiftUI
import SwiftData

struct ProductionLibraryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Production.createdAt, order: .reverse) private var productions: [Production]
    var body: some View {
        List {
            if productions.isEmpty { Text("No productions yet. Create one in the Create tab.").foregroundStyle(ZMF.muted) }
            ForEach(productions) { p in
                NavigationLink { ProductionDetailView(production: p) } label: {
                    HStack(spacing: 12) {
                        StoredImage(file: p.posterFile, placeholder: p.productionFormat.symbol).frame(width: 54, height: 80).clipShape(RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(p.title).font(ZMF.title(17)).foregroundStyle(.white)
                            Text("\(p.productionFormat.rawValue) · \(p.genres.joined(separator: ", "))").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                            StatusPill(text: p.productionStatus.rawValue)
                        }
                    }
                }
            }
            .onDelete { idx in idx.map { productions[$0] }.forEach { context.delete($0) } }
        }
        .zmfScreen()
        .navigationTitle("Production Library")
    }
}

struct ProductionDetailView: View {
    @Bindable var production: Production
    @Environment(\.modelContext) private var context
    @Environment(JarvisDirector.self) private var jarvis
    @Query private var studios: [Studio]

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(production.title).font(ZMF.title(26)).foregroundStyle(ZMF.ivory)
                    Text("\(production.productionFormat.rawValue) · \(production.aspectRatio) · \(production.adaptation.rawValue)").font(ZMF.label(12)).foregroundStyle(ZMF.muted)
                    if !production.logline.isEmpty { Text(production.logline).font(ZMF.label(13)).foregroundStyle(.white.opacity(0.85)) }
                    StatusPill(text: production.productionStatus.rawValue)
                }
                .listRowBackground(Color.clear)
                JobBanner().listRowBackground(Color.clear)
            }
            Section("Autopilot") {
                if production.autopilotStage >= 0 {
                    NavigationLink { AutopilotView(production: production) } label: {
                        Label(production.autopilotAwaitingApproval ? "Autopilot — waiting for your approval" : "Autopilot — \(AutopilotStage(rawValue: production.autopilotStage)?.title ?? "")", systemImage: "wand.and.stars.inverse")
                            .foregroundStyle(ZMF.gold)
                    }
                } else {
                    NavigationLink {
                        AutopilotView(production: production)
                            .onAppear {
                                if production.autopilotStage < 0 {
                                    let uncast = production.characters.contains(where: { $0.actor == nil })
                                    let start: AutopilotStage = production.revisions.isEmpty ? .screenplay : (uncast ? .casting : .storyboards)
                                    production.autopilotStage = start.rawValue
                                }
                            }
                    } label: { Label("Hand over to Autopilot (J.A.R.V.I.S. finishes it; you approve)", systemImage: "wand.and.stars.inverse").foregroundStyle(ZMF.gold) }
                }
            }
            Section("Pipeline") {
                step(1, "Story & source", done: production.sourceBook?.analysis != nil || !production.storyPrompt.isEmpty) {
                    if let b = production.sourceBook { BookAnalysisView(book: b) } else { StoryEditView(production: production) }
                }
                Button {
                    jarvis.runScreenplay(for: production, context: context)
                } label: {
                    Label(production.revisions.isEmpty ? "Generate screenplay with J.A.R.V.I.S." : "Continue / regenerate missing parts", systemImage: "wand.and.stars")
                }
                .disabled(jarvis.isBusy)
                step(2, "Screenplay", done: production.revisions.contains(where: \.approved)) { ScreenplayView(production: production) }
                step(3, "Casting & auditions", done: !production.characters.isEmpty && production.characters.allSatisfy { $0.actor != nil || $0.role == .background }) { CastingView(production: production) }
                step(4, "Scenes, shots & takes", done: !production.allShots.isEmpty && production.allShots.allSatisfy { $0.approvedTake != nil }) { SceneBoardView(production: production) }
                step(5, "Continuity supervisor", done: false) { ContinuityView(production: production) }
                step(6, "Edit, grade & mix", done: production.finalCutFile != nil) { EditorView(production: production) }
                step(7, "Trailer, poster & release", done: production.productionStatus == .released) { ReleaseView(production: production) }
            }
            OmniRegistrationSection(production: production)
            Section("Runtime") {
                let r = ScreenplayAssembler.runtimeSummary(production)
                LabeledValue(label: "Estimated from screenplay", value: RuntimeEstimator.format(r.actual))
                LabeledValue(label: "Target", value: RuntimeEstimator.format(r.target))
                if r.actual > 0 && r.actual < r.target * 0.9 { Text("Below target — not labelled as a complete \(production.targetMinutes)-minute production.").font(ZMF.label(11)).foregroundStyle(ZMF.warning) }
            }
            Section("Details") {
                TextField("Logline", text: $production.logline, axis: .vertical)
                TextField("World", text: $production.worldName)
                TextField("Cinematic universe", text: $production.universeName)
                if production.productionFormat == .series { Stepper("Episodes: \(production.episodeCount)", value: $production.episodeCount, in: 1...24) }
            }
        }
        .zmfScreen()
        .navigationTitle(production.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step<D: View>(_ n: Int, _ title: String, done: Bool, @ViewBuilder destination: @escaping () -> D) -> some View {
        NavigationLink { destination() } label: {
            HStack {
                Text("\(n)").font(ZMF.caps(12)).frame(width: 24, height: 24).background(done ? ZMF.success.opacity(0.25) : ZMF.panel, in: Circle()).foregroundStyle(done ? ZMF.success : ZMF.gold)
                Text(title).foregroundStyle(.white)
                Spacer()
                if done { Image(systemName: "checkmark").foregroundStyle(ZMF.success) }
            }
        }
    }
}

struct StoryEditView: View {
    @Bindable var production: Production
    var body: some View {
        Form {
            Section("Premise") { TextField("Story", text: $production.storyPrompt, axis: .vertical).lineLimit(5...20) }
            Section("Synopsis") { TextField("Synopsis", text: $production.synopsis, axis: .vertical) }
            Section("Outline (editable)") { TextField("Outline", text: $production.outline, axis: .vertical).font(.system(size: 13, design: .monospaced)) }
            Section("Custom changes (kept separate from source)") { TextField("Changes", text: $production.customChanges, axis: .vertical) }
        }
        .scrollContentBackground(.hidden).background(CinematicBackground()).navigationTitle("Story")
    }
}

struct BookAnalysisView: View {
    @Bindable var book: SourceBook
    var body: some View {
        List {
            Section("Book") {
                LabeledValue(label: "Title", value: book.title)
                LabeledValue(label: "Author", value: book.author)
                LabeledValue(label: "Format", value: book.format)
                LabeledValue(label: "Chapters", value: "\(book.chapters.count)")
                LabeledValue(label: "Words", value: "\(book.wordCount)")
                LabeledValue(label: "Adaptation rights confirmed", value: book.rightsConfirmed ? "Yes" : "No")
            }
            if let a = book.analysis {
                Section("Summary (\(a.engine))") { Text(a.bookSummary).font(ZMF.label(13)) }
                Section("Characters & relationships") {
                    ForEach(a.characters, id: \.name) { c in
                        VStack(alignment: .leading) {
                            Text("\(c.name) — \(c.mentions) mentions, from ch. \(c.firstChapter + 1)").foregroundStyle(.white)
                            if !c.coOccurs.isEmpty { Text("Often with: \(c.coOccurs.joined(separator: ", "))").font(ZMF.label(11)).foregroundStyle(ZMF.muted) }
                        }
                    }
                }
                Section("Locations") { Text(a.locations.joined(separator: " · ")) }
                Section("Themes") { Text(a.themes.joined(separator: " · ")) }
                Section("Timeline") { ForEach(a.timeline, id: \.self) { e in Text("Ch. \(e.chapter + 1): \(e.text)").font(ZMF.label(12)) } }
                Section("Dialogue references") { ForEach(a.dialogueSamples, id: \.self) { e in Text("Ch. \(e.chapter + 1): “\(e.text)”").font(ZMF.label(12)) } }
            } else {
                Section { Text("Not analysed yet. Analysis runs as stage 1 of screenplay generation and covers every chapter.").foregroundStyle(ZMF.muted) }
            }
            Section("Chapters") {
                ForEach(book.sortedChapters) { c in
                    DisclosureGroup("\(c.index + 1). \(c.title) (\(c.wordCount) words)") {
                        if !c.summary.isEmpty { Text(c.summary).font(ZMF.label(12)) }
                        Text(c.characterMentions.joined(separator: ", ")).font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                    }
                }
            }
        }
        .zmfScreen().navigationTitle("Book Analysis")
    }
}
