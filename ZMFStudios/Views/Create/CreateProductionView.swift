import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct CreateProductionView: View {
    @Environment(\.modelContext) private var context
    @Environment(JarvisDirector.self) private var jarvis
    @State private var title = ""
    @State private var format: ProductionFormat = .series
    @State private var genres: Set<String> = ["Drama"]
    @State private var aspect: AspectRatioOption = .widescreen
    @State private var episodeMinutes = 45
    @State private var episodeCount = 6
    @State private var shortMinutes = 12
    @State private var trailerSeconds = 60
    @State private var adaptation: AdaptationMode = .original
    @State private var prompt = ""
    @State private var customChanges = ""
    @State private var logline = ""
    @State private var importingBook = false
    @State private var book: SourceBook?
    @State private var rightsConfirmed = false
    @State private var importStatus: String?
    @State private var importProgress: Double = 0
    @State private var created: Production?

    var body: some View {
        Form {
            if let incoming = DocumentInbox.shared.pending {
                Section("Received file") {
                    NavigationLink { AutopilotStartView(preloaded: incoming) } label: {
                        Label("Start Autopilot with \(incoming.lastPathComponent.split(separator: "-").dropFirst(5).joined(separator: "-"))", systemImage: "tray.and.arrow.down.fill")
                    }
                    Button("Dismiss", role: .destructive) { DocumentInbox.shared.pending = nil }
                }
            }
            Section {
                NavigationLink { AutopilotStartView() } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Autopilot — upload a development plan", systemImage: "wand.and.stars.inverse").font(ZMF.label(15)).foregroundStyle(ZMF.gold)
                        Text("J.A.R.V.I.S. reads it and makes the whole production: screenplay, casting, storyboards, VFX, SFX, voices, filming and the final cut. You approve each stage.")
                            .font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                    }
                }
                NavigationLink { ProductionLibraryView() } label: { Label("Production Library", systemImage: "books.vertical") }
                Button { created = DemoContent.installSynchronisedMotion(context: context) } label: {
                    Label("Open demo: Synchronised Motion — Season 1", systemImage: "figure.pool.swim")
                }
                .foregroundStyle(ZMF.gold)
            }
            Section("Production") {
                TextField("Title", text: $title)
                TextField("Logline", text: $logline, axis: .vertical)
                Picker("Format", selection: $format) { ForEach(ProductionFormat.allCases) { Label($0.rawValue, systemImage: $0.symbol).tag($0) } }
                Picker("Aspect ratio", selection: $aspect) { ForEach(AspectRatioOption.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                switch format {
                case .series:
                    Picker("Episode length", selection: $episodeMinutes) { ForEach([25, 30, 35, 40, 45], id: \.self) { Text("\($0) min").tag($0) } }
                    Stepper("Episodes: \(episodeCount)", value: $episodeCount, in: 1...24)
                case .feature:
                    LabeledValue(label: "Target runtime", value: "60 min, complete three-act story")
                case .short:
                    Stepper("Runtime: \(shortMinutes) min", value: $shortMinutes, in: 1...24)
                case .trailer:
                    Picker("Trailer", selection: $trailerSeconds) {
                        Text("15 s teaser").tag(15); Text("30 s teaser").tag(30); Text("60 s trailer").tag(60); Text("90 s trailer").tag(90); Text("120 s theatrical").tag(120)
                    }
                }
                Text("V0.2.0: live-action productions, filmed with your cast as labelled virtual-production renders or real footage.").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
            }
            Section("Genres") { FlowChips(options: OnboardingView.allGenres, selection: $genres) }
            Section("Story source") {
                Picker("Mode", selection: $adaptation) { ForEach(AdaptationMode.allCases) { Text($0.rawValue).tag($0) } }
                Text(adaptation.guidance).font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                if adaptation == .original {
                    TextField("Write your story idea, characters and world…", text: $prompt, axis: .vertical).lineLimit(4...12)
                    Button { importingBook = true } label: { Label("Fill from a document (treatment, pitch, notes)", systemImage: "doc.text") }
                } else {
                    Button { importingBook = true } label: { Label(book == nil ? "Import book (PDF, EPUB, Word, RTF, TXT, Fountain)" : "Replace book", systemImage: "book") }
                    if importProgress > 0 && importProgress < 1 { ProgressView(value: importProgress) }
                    if let book {
                        LabeledValue(label: "Book", value: book.title)
                        LabeledValue(label: "Chapters", value: "\(book.chapters.count)")
                        LabeledValue(label: "Words", value: "\(book.wordCount)")
                    }
                    Toggle("I own or have the rights to adapt this work for my intended use", isOn: $rightsConfirmed)
                    if adaptation == .custom {
                        TextField("Changes (time period, season, holiday, names, ending, extra scenes…). Stored separately from the source.", text: $customChanges, axis: .vertical).lineLimit(3...8)
                    }
                }
                if let importStatus { Text(importStatus).font(ZMF.label(11)).foregroundStyle(ZMF.muted) }
            }
            Section {
                Button("Greenlight Production") { create() }.disabled(!canCreate)
            }
        }
        .scrollContentBackground(.hidden)
        .background(CinematicBackground())
        .navigationTitle("Create Production")
        .navigationDestination(item: $created) { ProductionDetailView(production: $0) }
        .documentPicker(isPresented: $importingBook) { url in
            if adaptation == .original { fillPrompt(from: url) } else { importBook(url) }
        }
    }

    private var canCreate: Bool {
        let hasTitle = !title.trimmingCharacters(in: .whitespaces).isEmpty
        if adaptation == .original { return hasTitle && !prompt.isEmpty }
        return hasTitle && book != nil && rightsConfirmed
    }

    /// Original stories: a treatment/pitch document becomes the story prompt (the full text, not a summary).
    private func fillPrompt(from url: URL) {
        importStatus = "Reading \(url.lastPathComponent)…"
        Task {
            do {
                let doc = try await BookImporter.importBook(at: url)
                let text = doc.chapters.map { $0.title.hasPrefix("Section") ? $0.text : $0.title + "\n" + $0.text }.joined(separator: "\n\n")
                prompt = String(text.prefix(40_000))
                if title.isEmpty { title = doc.title }
                importStatus = "Loaded \(TextUtils.wordCount(text)) words from \(doc.format)."
            } catch { importStatus = error.localizedDescription }
        }
    }

    private func importBook(_ url: URL) {
        importStatus = "Reading the entire book…"
        importProgress = 0.01
        Task {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let rel = try MediaStore.importFile(from: url, into: MediaStore.books)
                let imported = try await BookImporter.importBook(at: MediaStore.root.appendingPathComponent(rel)) { p in
                    Task { @MainActor in importProgress = p }
                }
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
                if title.isEmpty { title = imported.title }
                importStatus = "Imported \(imported.chapters.count) chapters, \(b.wordCount) words. Full analysis runs when you generate the screenplay."
                importProgress = 1
            } catch {
                importStatus = error.localizedDescription
                importProgress = 0
            }
        }
    }

    private func create() {
        let p = Production(title: title, format: format)
        p.logline = logline
        p.genres = Array(genres).sorted()
        p.aspectRatio = aspect.rawValue
        p.adaptationMode = adaptation.rawValue
        p.storyPrompt = prompt
        p.customChanges = customChanges
        switch format {
        case .series: p.targetMinutes = episodeMinutes; p.episodeCount = episodeCount
        case .feature: p.targetMinutes = 60
        case .short: p.targetMinutes = shortMinutes
        case .trailer: p.trailerSeconds = trailerSeconds; p.targetMinutes = max(1, trailerSeconds / 60)
        }
        context.insert(p)
        if let book {
            p.sourceBook = book; book.rightsConfirmed = rightsConfirmed
            if !rightsConfirmed { p.rights = RightsStatus.userSource.rawValue }
        }
        // Master canon law: every production is registered in the Omniverse immediately.
        OmniverseSeeder.ensureFounded(context)
        let plan = UniverseRegistrar.register(p, context)
        try? context.save()
        jarvis.say("Greenlit \(p.title) as \(p.omniCode) — \(plan.registrationClass.rawValue) (\(p.universeCode)). Next: generate the screenplay.")
        Haptics.success()
        created = p
        title = ""; prompt = ""; logline = ""; book = nil; rightsConfirmed = false
    }
}
