import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import JarvisCore

struct DigitalActorsView: View {
    @EnvironmentObject var model: AppModel
    @State private var actors: [DigitalActor] = []
    var body: some View {
        ScreenScaffold(title: "Digital Actors") {
            Card(title: "Digital actor factory") {
                Text("Persistent fictional actors or authorised likenesses. Real-person likeness or voice requires a consent record with evidence before JARVIS will render it.").font(.caption).foregroundStyle(.secondary)
                Button("New fictional actor") {
                    guard let p = model.selectedProjectID else { return }
                    try? model.store.save(DigitalActor(projectID: p, actorName: "New Actor", consent: ConsentRecord(subject: .fictional))); reload()
                }.jarvisButton()
            }
            ForEach(actors) { a in
                NavigationLink { ActorEditor(actor: a, onSave: reload) } label: {
                    Card(title: a.characterName ?? "Unassigned") {
                        Text(a.actorName).font(.headline)
                        Text("\(a.referenceImageAssetIDs.count)/5 reference images · \(a.voiceSampleAssetIDs.count) voice samples · consent: \(a.consent.subject.rawValue)").font(.caption)
                        let issues = a.validate()
                        if !issues.isEmpty { Text("Issues: " + issues.map { $0.rawValue }.joined(separator: ", ")).font(.caption).foregroundStyle(Theme.bad) }
                    }
                }.buttonStyle(.plain)
            }
        }.onAppear(perform: reload)
    }
    private func reload() { actors = (try? model.store.all(DigitalActor.self)) ?? [] }
}

struct ActorEditor: View {
    @EnvironmentObject var model: AppModel
    @State var actor: DigitalActor
    var onSave: () -> Void
    @State private var picks: [PhotosPickerItem] = []
    @State private var importingVoice = false
    @State private var message: String?

    var body: some View {
        Form {
            Section("Identity") {
                TextField("Actor name", text: $actor.actorName)
                TextField("Character", text: Binding(get: { actor.characterName ?? "" }, set: { actor.characterName = $0.isEmpty ? nil : $0.uppercased() }))
                Stepper("Age \(actor.age ?? 0)", value: Binding(get: { actor.age ?? 20 }, set: { actor.age = $0 }), in: 1...100)
                Stepper("Height \(actor.heightCm ?? 0) cm", value: Binding(get: { actor.heightCm ?? 175 }, set: { actor.heightCm = $0 }), in: 50...230)
            }
            Section("Appearance & performance") {
                TextField("Appearance", text: $actor.appearance, axis: .vertical)
                TextField("Facial characteristics", text: $actor.facialCharacteristics, axis: .vertical)
                TextField("Body proportions", text: $actor.bodyProportions)
                TextField("Hair", text: $actor.hair); TextField("Eye colour", text: $actor.eyeColor)
                TextField("Personality", text: $actor.personality, axis: .vertical)
                TextField("Speaking style", text: $actor.speakingStyle, axis: .vertical)
                TextField("Acting characteristics", text: $actor.actingCharacteristics, axis: .vertical)
                TextField("Wardrobe (comma separated)", text: Binding(get: { actor.wardrobe.joined(separator: ", ") }, set: { actor.wardrobe = $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }))
            }
            Section("References (1–5 images)") {
                PhotosPicker("Add reference images", selection: $picks, maxSelectionCount: max(0, 5 - actor.referenceImageAssetIDs.count), matching: .images)
                Text("\(actor.referenceImageAssetIDs.count) stored").font(.caption)
                Button("Add voice sample (≤ 30 s)") { importingVoice = true }
                Text("Voice match quality depends on the installed voice model and cannot be guaranteed from short samples.").font(.caption2).foregroundStyle(.secondary)
            }
            Section("Consent & licensing") {
                Picker("Subject", selection: $actor.consent.subject) {
                    Text("Fictional").tag(ConsentRecord.Subject.fictional)
                    Text("Me (owner)").tag(ConsentRecord.Subject.owner)
                    Text("Consenting person").tag(ConsentRecord.Subject.consentingPerson)
                }
                if actor.consent.subject == .consentingPerson {
                    TextField("Person's name", text: Binding(get: { actor.consent.personName ?? "" }, set: { actor.consent.personName = $0 }))
                    Toggle("Likeness authorised", isOn: $actor.consent.coversLikeness)
                    Toggle("Voice authorised", isOn: $actor.consent.coversVoice)
                    DatePicker("Granted on", selection: Binding(get: { actor.consent.grantedOn ?? Date() }, set: { actor.consent.grantedOn = $0 }), displayedComponents: .date)
                    Text(actor.consent.evidenceAssetID == nil ? "Attach a signed release or recorded statement as evidence (Files)." : "Evidence attached").font(.caption)
                }
                TextField("Notes", text: $actor.consent.notes, axis: .vertical)
            }
            if let message { Text(message).font(.caption) }
            Button("Save") { save() }
        }
        .navigationTitle(actor.actorName)
        .onChange(of: picks) { _, items in Task { await addRefs(items) } }
        .fileImporter(isPresented: $importingVoice, allowedContentTypes: [.audio]) { r in
            guard case .success(let url) = r else { return }
            Task {
                let ok = url.startAccessingSecurityScopedResource(); defer { if ok { url.stopAccessingSecurityScopedResource() } }
                do {
                    let a = try await AssetImport.file(url, project: actor.projectID, store: model.store, kind: .voiceSample, tags: ["voice", actor.id])
                    if (a.durationSeconds ?? 0) > 30 { message = "Voice sample is \(Int(a.durationSeconds ?? 0)) s; trimmed use limited to 30 s by the voice model." }
                    actor.voiceSampleAssetIDs.append(a.id)
                } catch { message = "\(error)" }
            }
        }
    }

    private func addRefs(_ items: [PhotosPickerItem]) async {
        for item in items where actor.referenceImageAssetIDs.count < 5 {
            if let a = try? await AssetImport.image(item, project: actor.projectID, store: model.store, kind: .image, tags: ["reference", actor.id]) {
                actor.referenceImageAssetIDs.append(a.id)
            }
        }
        picks = []
    }

    private func save() {
        let issues = actor.validate()
        do { try model.store.save(actor); message = issues.isEmpty ? "Saved." : "Saved with issues: \(issues.map { $0.rawValue }.joined(separator: ", "))"; onSave() }
        catch { message = "\(error)" }
    }
}
