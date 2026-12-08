import SwiftUI
import UniformTypeIdentifiers
import JarvisCore

struct WritersRoomView: View {
    @EnvironmentObject var model: AppModel
    @State private var importing = false
    @State private var makePrimary = true
    @State private var status: String?
    @State private var scenes: [SceneRecord] = []
    @State private var canon: [CanonElement] = []
    @State private var decisions: [AdaptationDecision] = []

    static let types: [UTType] = [.plainText, .pdf, UTType(filenameExtension: "fountain") ?? .plainText, UTType(filenameExtension: "epub") ?? .data,
                                  UTType(filenameExtension: "docx") ?? .data]

    var body: some View {
        ScreenScaffold(title: "Writers' Room") {
            Card(title: "Import source material") {
                Text("EPUB, PDF, TXT, DOCX or Fountain. Originals are stored immutably and never overwritten.").font(.caption).foregroundStyle(.secondary)
                Toggle("Screenplays become the primary script", isOn: $makePrimary)
                Button("Import file…") { importing = true }.jarvisButton()
                if let status { Text(status).font(.caption) }
            }
            if let p = model.selectedProjectID {
                Card(title: "Sources") {
                    ForEach((try? model.store.sourceDocuments(projectID: p)) ?? [], id: \.id) { s in
                        Text("\(s.filename) · \(s.format) · \(s.extractedText.split { $0.isWhitespace }.count) words · sha \(s.sha256.prefix(8))").font(.caption)
                    }
                    Button("Analyse screenplay (breakdown)") { breakdown(p) }.jarvisButton(false)
                }
                Card(title: "Scene breakdown (\(scenes.count))") {
                    ForEach(scenes.sorted { $0.number < $1.number }) { s in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(s.number). \(s.heading)").font(.subheadline.weight(.semibold))
                            Text("\(s.characters.joined(separator: ", ")) · \(s.pageEighths)/8 pg · ~\(s.estimatedSeconds)s").font(.caption)
                            HStack {
                                if s.requiresLiveAction { Label("You film", systemImage: "video").font(.caption2).foregroundStyle(Theme.glow) }
                                if s.requiresDigitalCoStar { Label("Digital co-star", systemImage: "person.2").font(.caption2).foregroundStyle(Theme.warn) }
                                if let b = s.emotionalBeat { Text(b).font(.caption2).foregroundStyle(.secondary) }
                            }
                            if !s.vfxNotes.isEmpty { Text("VFX: " + s.vfxNotes.joined(separator: "; ")).font(.caption2).foregroundStyle(.secondary) }
                        }.padding(.vertical, 2)
                    }
                }
                Card(title: "Canon Lock") {
                    ForEach(canon) { e in
                        HStack {
                            Image(systemName: e.locked ? "lock.fill" : "lock.open").foregroundStyle(e.locked ? Theme.electric : .secondary)
                            VStack(alignment: .leading) {
                                Text(e.statement).font(.caption)
                                Text(e.verifiedAgainstSource ? "verified in imported source" : "owner-asserted · not yet verified").font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(e.locked ? "Unlock" : "Lock") { var x = e; x.locked.toggle(); try? model.store.save(x); reload(p) }.font(.caption)
                        }
                    }
                    Button("Run canon check") { runCanon(p) }.jarvisButton(false)
                }
                Card(title: "Adaptation decisions") {
                    ForEach(decisions) { d in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(d.summary).font(.caption.weight(.semibold))
                            Text("\(d.status.rawValue)\(d.isCreativeAddition ? " · creative addition" : "")").font(.caption2).foregroundStyle(.secondary)
                            if !d.canonConflicts.isEmpty { Text("Conflicts: " + d.canonConflicts.joined(separator: "; ")).font(.caption2).foregroundStyle(Theme.bad) }
                            if d.status == .proposed {
                                HStack {
                                    Button("Approve") { var x = d; x.status = .approved; try? model.store.save(x); reload(p) }.font(.caption)
                                    Button("Reject") { var x = d; x.status = .rejected; try? model.store.save(x); reload(p) }.font(.caption)
                                }
                            }
                        }
                    }
                }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: Self.types) { result in
            guard let p = model.selectedProjectID, case .success(let url) = result else { return }
            importFile(url, project: p)
        }
        .onAppear { if let p = model.selectedProjectID { reload(p) } }
    }

    private func reload(_ p: String) {
        scenes = (try? model.store.all(SceneRecord.self, projectID: p)) ?? []
        canon = (try? model.store.all(CanonElement.self, projectID: p)) ?? []
        decisions = (try? model.store.all(AdaptationDecision.self, projectID: p)) ?? []
    }

    private func importFile(_ url: URL, project p: String) {
        let ok = url.startAccessingSecurityScopedResource(); defer { if ok { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let doc = try DocumentImporter(pdfExtractor: PDFKitExtractor()).importDocument(filename: url.lastPathComponent, data: data)
            let src = try model.store.importSource(projectID: p, filename: url.lastPathComponent, format: doc.format.rawValue, content: data, extractedText: doc.text)
            if doc.kind == .screenplay && makePrimary, var proj = model.selectedProject { proj.primaryScriptSourceID = src.id; try model.store.save(proj) }
            let lock = CanonLock(elements: canon)
            for e in lock.verified(against: doc.text) { try model.store.save(e) }
            status = "Imported \(url.lastPathComponent): \(doc.kind.rawValue), \(doc.wordCount) words\(doc.screenplay.map { ", \($0.sceneCount) scenes" } ?? ""), \(doc.chapters.count) chapters."
            reload(p)
        } catch { status = "Import failed: \(error)" }
    }

    private func breakdown(_ p: String) {
        guard let src = try? model.store.primaryScreenplay(projectID: p) else { status = "Import a screenplay first."; return }
        let r = SceneBreakdownEngine(ownerCharacters: Set(model.ownerRoles)).breakdown(FountainParser.parse(src.extractedText), projectID: p, sourceDocumentID: src.id)
        let existing = (try? model.store.all(SceneRecord.self, projectID: p)) ?? []
        for var s in r.scenes {
            if let old = existing.first(where: { $0.number == s.number }) { s.id = old.id; s.status = old.status }
            try? model.store.save(s)
        }
        status = "\(r.scenes.count) scenes, \(r.characters.count) characters, \(r.locations.count) locations, ~\(r.totalEstimatedSeconds / 60) min."
        reload(p)
    }

    private func runCanon(_ p: String) {
        let script = (try? model.store.primaryScreenplay(projectID: p))?.extractedText ?? ""
        let treatment = ((try? model.store.all(ProductionDocument.self, projectID: p)) ?? []).filter { $0.docType == "treatment" }.map { $0.body }.joined()
        let r = CanonLock(elements: canon).check(adaptationText: script + "\n" + treatment)
        // Upsert: one canon report per project; earlier versions stay in record history.
        var doc = ((try? model.store.all(ProductionDocument.self, projectID: p)) ?? []).first { $0.docType == "canon-report" }
            ?? ProductionDocument(projectID: p, docType: "canon-report", title: "Canon Preservation Report", body: "", generatedBy: "jarvis-rules", version: 0)
        doc.body = r.markdown(title: model.selectedProject?.title ?? ""); doc.version += 1; doc.updatedAt = Date()
        try? model.store.save(doc)
        status = r.passed ? "Canon check PASS (\(r.checked) locked elements)." : "Canon check FAIL: \(r.violations.map { $0.statement }.joined(separator: "; "))"
    }
}
