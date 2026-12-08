import SwiftUI
import SwiftData

struct TalentAgencyView: View {
    @Query(sort: \DigitalActor.createdAt) private var actors: [DigitalActor]
    @State private var creating = false
    @State private var search = ""

    var filtered: [DigitalActor] {
        search.isEmpty ? actors : actors.filter { $0.displayName.localizedCaseInsensitiveContains(search) || $0.specialtyGenres.joined().localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Button { creating = true } label: { Label("Create Digital Actor", systemImage: "person.badge.plus") }
                    .buttonStyle(GoldButtonStyle())
                if actors.isEmpty {
                    GlassCard { Text("Your roster is empty. Create an original actor, build one from authorised photos, or draw one.").foregroundStyle(ZMF.muted) }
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
