import SwiftUI
import SwiftData

struct TalentAgencyView: View {
    @Query(sort: \DigitalActor.createdAt) private var actors: [DigitalActor]
    @State private var creating = false
    @State private var search = ""
    @State private var roster = 0
    @State private var headshotStatus: String?
    @Environment(\.modelContext) private var context
    @Environment(JarvisDirector.self) private var jarvis

    var filtered: [DigitalActor] {
        let base = actors.filter { roster == 0 ? !$0.isDemoActor : $0.isDemoActor }
        return search.isEmpty ? base : base.filter { $0.displayName.localizedCaseInsensitiveContains(search) || $0.specialtyGenres.joined().localizedCaseInsensitiveContains(search) }
    }
    var demoActors: [DigitalActor] { actors.filter(\.isDemoActor) }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Button { creating = true } label: { Label("Create Digital Actor", systemImage: "person.badge.plus") }
                    .buttonStyle(GoldButtonStyle())
                Picker("Roster", selection: $roster) {
                    Text("My Actors").tag(0)
                    Text("Demo Actors (\(demoActors.count))").tag(1)
                }
                .pickerStyle(.segmented)
                if roster == 0 && filtered.isEmpty {
                    GlassCard { Text("Your roster is empty. Create an original actor, build one from authorised photos, or draw one.").foregroundStyle(ZMF.muted) }
                }
                if roster == 1 {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Ten original fictional actors. Each has a fixed visual seed, prompt DNA and a bundled synthetic reference voice, so they stay consistent in every production. In a production they are only ever called by their CHARACTER's name.")
                                .font(ZMF.label(12)).foregroundStyle(ZMF.muted)
                            if demoActors.count < DemoCast.specs.count {
                                Button("Add the 10 demo actors") { DemoCast.install(context: context) }.buttonStyle(GhostButtonStyle())
                            }
                            let missing = demoActors.filter { $0.headshotFile == nil }
                            if !missing.isEmpty {
                                Button(jarvis.activeJobTitle == nil ? "Generate \(missing.count) demo headshots on-device" : "Working…") {
                                    Task { headshotStatus = await jarvis.generateHeadshots(for: missing, context: context) }
                                }
                                .buttonStyle(GhostButtonStyle())
                                .disabled(jarvis.activeJobTitle != nil || jarvis.models.diffusionModel == nil)
                                if jarvis.models.diffusionModel == nil { Text("Needs the bundled image model (not in this build).").font(ZMF.label(11)).foregroundStyle(ZMF.warning) }
                            }
                            if let headshotStatus { Text(headshotStatus).font(ZMF.label(11)).foregroundStyle(ZMF.muted) }
                        }
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 12) {
                    ForEach(filtered) { a in
                        NavigationLink { ActorDetailView(actor: a) } label: { ActorCard(actor: a) }
                    }
                }
            }
            .padding()
        }
        .searchable(text: $search, prompt: "Search the roster")
        .zmfScreen()
        .navigationTitle("Talent Agency")
        .sheet(isPresented: $creating) { NavigationStack { ActorEditorView(actor: nil) } }
    }
}

struct ActorCard: View {
    let actor: DigitalActor
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StoredImage(file: actor.headshotFile, placeholder: "person.crop.rectangle")
                .frame(height: 190).frame(maxWidth: .infinity).clipped()
                .overlay(alignment: .topTrailing) {
                    if let c = actor.consent, c.isRevoked { StatusPill(text: "Revoked", color: ZMF.danger).padding(6) }
                    else if actor.isDemoActor { StatusPill(text: "Demo · fictional", color: ZMF.gold).padding(6) }
                    else if actor.isRealPersonLikeness { StatusPill(text: "Consented likeness", color: ZMF.success).padding(6) }
                }
            VStack(alignment: .leading, spacing: 4) {
                Text(actor.displayName).font(ZMF.title(16)).foregroundStyle(.white).lineLimit(1)
                Text(actor.careerRank.rawValue.uppercased()).font(ZMF.caps(9)).tracking(1.2).foregroundStyle(ZMF.gold)
                HStack { Text("Lv \(actor.careerLevel)").font(ZMF.label(11)).foregroundStyle(ZMF.muted); XPBar(fraction: CareerMath.progressToNext(xp: actor.careerXP), height: 4) }
            }
            .padding(10)
        }
        .background(ZMF.panel, in: RoundedRectangle(cornerRadius: 16))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(ZMF.gold.opacity(0.15)))
    }
}
