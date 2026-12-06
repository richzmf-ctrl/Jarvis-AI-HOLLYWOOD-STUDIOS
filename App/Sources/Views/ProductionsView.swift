import SwiftUI
import JarvisCore

struct ProductionsView: View {
    @EnvironmentObject var model: AppModel
    @State private var showNew = false

    var body: some View {
        ScreenScaffold(title: "Productions") {
            Card(title: "Productions") {
                ForEach(model.projects) { p in
                    Button { model.selectedProjectID = p.id; model.refresh() } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(p.title).font(.headline)
                                Text("\(p.format.rawValue) · \(p.genre)").font(.caption).foregroundStyle(.secondary)
                                if p.parentProjectID != nil { Text("Derived production — original kept unchanged").font(.caption2).foregroundStyle(Theme.glow) }
                            }
                            Spacer()
                            if p.id == model.selectedProjectID { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.electric) }
                        }
                    }.buttonStyle(.plain)
                    Divider()
                }
                Button("New production") { showNew = true }.jarvisButton(false)
            }
            if let d = model.dashboard {
                Card(title: "Production dashboard — measured") {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]) {
                        StatTile(label: "Scenes", value: "\(d.scenesTotal)")
                        StatTile(label: "Filmed", value: "\(d.scenesFilmed)")
                        StatTile(label: "Approved", value: "\(d.scenesApproved)")
                        StatTile(label: "Takes", value: "\(d.takes)")
                        StatTile(label: "Failed jobs", value: "\(d.jobsFailed)", tint: d.jobsFailed > 0 ? Theme.bad : Theme.electric)
                        StatTile(label: "Waiting on you", value: "\(d.jobsNeedingUser.count)", tint: d.jobsNeedingUser.isEmpty ? Theme.electric : Theme.warn)
                    }
                    ProgressView(value: d.shootingProgress) { Text("Live-action coverage \(d.liveActionScenesWithTakes)/\(d.liveActionScenes)").font(.caption) }
                    Text("Sets \(d.locationsWithSets)/\(d.locations) · Digital actors \(d.digitalActors) (\(d.digitalActorsMissingReferences) need references) · Exports \(d.exports)").font(.caption).foregroundStyle(.secondary)
                    if !d.requiredActions.isEmpty {
                        Text("Required actions").font(.subheadline.weight(.semibold)).padding(.top, 4)
                        ForEach(d.requiredActions, id: \.self) { Text("• " + $0).font(.caption) }
                    }
                    Button("JARVIS — BEGIN PRODUCTION") { model.beginProduction() }.jarvisButton()
                }
            }
            Card(title: "Jobs") {
                if model.jobs.isEmpty { Text("No jobs yet.").foregroundStyle(.secondary) }
                ForEach(model.jobs, id: \.id) { j in JobRow(job: j) }
            }
            if let p = model.selectedProjectID {
                Card(title: "Production documents") {
                    ForEach((try? model.store.all(ProductionDocument.self, projectID: p)) ?? []) { d in
                        NavigationLink(d.title) { DocumentView(doc: d) }
                    }
                }
            }
        }
        .refreshable { model.refresh() }
        .onAppear { model.refresh() }
        .sheet(isPresented: $showNew) { NewProductionSheet() }
    }
}

struct JobRow: View {
    @EnvironmentObject var model: AppModel
    let job: JobRecord
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(job.title).font(.subheadline.weight(.semibold))
                Spacer()
                Text(job.state.rawValue).font(.caption.monospaced()).foregroundStyle(job.state == .failed ? Theme.bad : (job.state == .needsUser ? Theme.warn : Theme.glow))
            }
            ProgressView(value: job.progress) { Text("\(job.completedSteps)/\(job.stepCount) steps · attempt \(job.attempts)").font(.caption2) }
            if let n = job.needsUser { Text(n).font(.caption).foregroundStyle(Theme.warn) }
            if let e = job.error { Text(e).font(.caption).foregroundStyle(Theme.bad) }
            HStack {
                if [.queued, .running].contains(job.state) { Button("Pause") { model.control(job, "pause") }.jarvisButton(false) }
                if [.paused, .interrupted, .needsUser].contains(job.state) { Button("Resume") { model.control(job, "resume") }.jarvisButton() }
                if job.state == .failed { Button("Retry") { model.control(job, "retry") }.jarvisButton() }
                if ![.completed, .cancelled].contains(job.state) { Button("Cancel") { model.control(job, "cancel") }.jarvisButton(false) }
                NavigationLink("Log") { JobLogView(job: job) }.font(.caption)
            }
        }.padding(.vertical, 4)
    }
}

struct JobLogView: View {
    @EnvironmentObject var model: AppModel
    let job: JobRecord
    var body: some View {
        List((try? model.queue.events(job.id)) ?? [], id: \.self) { Text($0).font(.caption.monospaced()) }.navigationTitle(job.title)
    }
}

struct DocumentView: View {
    let doc: ProductionDocument
    var body: some View {
        ScreenScaffold(title: doc.title) {
            Card(title: "v\(doc.version) · \(doc.generatedBy)") {
                Text((try? AttributedString(markdown: doc.body, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(doc.body))
                    .font(.callout).textSelection(.enabled)
            }
            ShareLink(item: doc.body, subject: Text(doc.title)) { Label("Share", systemImage: "square.and.arrow.up") }
        }
    }
}

struct NewProductionSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State private var title = ""
    @State private var format = ProductionFormat.featureFilm
    @State private var genre = ""
    @State private var logline = ""
    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $title)
                Picker("Format", selection: $format) { ForEach(ProductionFormat.allCases, id: \.self) { Text($0.rawValue) } }
                TextField("Genre", text: $genre)
                TextField("Logline", text: $logline, axis: .vertical)
            }
            .navigationTitle("New production")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        let p = Project(title: title, format: format, genre: genre, logline: logline, ownerName: "Zachary Froelicher", productionCompany: "ZMF Hollywood Studios")
                        try? model.store.save(p); model.selectedProjectID = p.id; model.refresh(); dismiss()
                    }.disabled(title.isEmpty)
                }
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}
