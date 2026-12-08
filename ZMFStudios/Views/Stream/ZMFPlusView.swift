import SwiftUI
import SwiftData

/// Private, offline streaming-style library for your completed productions.
struct ZMFPlusView: View {
    @Query(sort: \Production.createdAt, order: .reverse) private var productions: [Production]
    @State private var playing: Production?

    var released: [Production] { productions.filter { $0.finalCutFile != nil } }

    struct Shelf: Identifiable {
        let title: String
        let items: [Production]
        var id: String { title }
    }

    var shelves: [Shelf] {
        let recent = Date().addingTimeInterval(-30 * 86400)
        var out: [Shelf] = []
        func add(_ title: String, _ items: [Production]) { if !items.isEmpty { out.append(Shelf(title: title, items: items)) } }
        add("Continue Watching", released.filter { $0.watchProgress > 0.02 && $0.watchProgress < 0.95 })
        add("New Releases", released.filter { ($0.releaseDate ?? Date.distantPast) > recent })
        add("ZMF Originals", released.filter { $0.adaptation == .original })
        add("Television Series", released.filter { $0.productionFormat == .series })
        add("Feature Films", released.filter { $0.productionFormat == .feature })
        add("Short Films", released.filter { $0.productionFormat == .short })
        add("Holiday Collection", released.filter { Self.isHoliday($0) })
        add("Coming Soon", productions.filter { $0.finalCutFile == nil })
        add("My Watchlist", productions.filter { $0.onWatchlist })
        return out
    }

    static func isHoliday(_ p: Production) -> Bool {
        let text: String = p.genres.joined(separator: " ") + " " + p.customChanges
        return text.localizedCaseInsensitiveContains("holiday") || text.localizedCaseInsensitiveContains("christmas")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let hero = released.first ?? productions.first { heroView(hero) }
                if productions.isEmpty {
                    GlassCard { Text("Nothing on ZMF+ yet. Export a final cut and it premieres here.").foregroundStyle(ZMF.muted) }.padding()
                }
                ForEach(shelves) { shelf in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(shelf.title).font(ZMF.title(19)).foregroundStyle(.white).padding(.horizontal)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(shelf.items) { p in
                                    NavigationLink { StreamDetailView(production: p) } label: { PosterTile(production: p) }
                                }
                            }
                            .padding(.horizontal)
                        }
                    }
                }
            }
            .padding(.bottom, 30)
        }
        .background(ZMF.black.ignoresSafeArea())
        .navigationTitle("ZMF+")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(ZMF.black, for: .navigationBar)
    }

    private func heroView(_ p: Production) -> some View {
        ZStack(alignment: .bottomLeading) {
            StoredImage(file: p.backdropFile ?? p.posterFile, placeholder: "film").frame(height: 420).clipped()
            LinearGradient(colors: [.clear, ZMF.black], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 8) {
                Text("ZMF ORIGINAL").font(ZMF.caps(11)).tracking(3).foregroundStyle(ZMF.gold)
                Text(p.title).font(ZMF.title(34)).foregroundStyle(.white)
                Text(p.logline).font(ZMF.label(13)).foregroundStyle(.white.opacity(0.8)).lineLimit(2)
                NavigationLink { StreamDetailView(production: p) } label: { Label(p.finalCutFile == nil ? "Coming Soon" : "Play", systemImage: "play.fill") }
                    .buttonStyle(GoldButtonStyle()).frame(width: 180)
            }
            .padding()
        }
    }
}

struct PosterTile: View {
    let production: Production
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            StoredImage(file: production.posterFile ?? production.backdropFile, placeholder: production.productionFormat.symbol)
                .frame(width: 130, height: 195).clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(alignment: .bottom) {
                    if production.watchProgress > 0 { XPBar(fraction: production.watchProgress, height: 3).padding(6) }
                }
            Text(production.title).font(ZMF.label(12)).foregroundStyle(.white).lineLimit(1).frame(width: 130, alignment: .leading)
        }
    }
}

struct StreamDetailView: View {
    @Bindable var production: Production
    @State private var playURL: URL?
    @State private var startAt = 0.0
    @State private var playingTrailer = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                StoredImage(file: production.backdropFile ?? production.posterFile, placeholder: "film").frame(height: 260).clipped()
                VStack(alignment: .leading, spacing: 10) {
                    Text(production.title).font(ZMF.title(30)).foregroundStyle(.white)
                    Text("\(production.productionFormat.rawValue) · \(production.genres.joined(separator: " · ")) · \(runtime)").font(ZMF.label(12)).foregroundStyle(ZMF.muted)
                    if let d = production.releaseDate { Text("Released \(d.formatted(date: .long, time: .omitted))").font(ZMF.label(11)).foregroundStyle(ZMF.muted) }
                    if !production.finalCutIsComplete && production.finalCutFile != nil {
                        StatusPill(text: "Work-in-progress cut: contains previews or unfilmed slates", color: ZMF.warning)
                    }
                    if production.finalCutReport.contains("VIRTUAL PRODUCTION") {
                        StatusPill(text: "Virtual production: rendered performers & sets — not live-action footage", color: ZMF.gold)
                    }
                    HStack {
                        Button { play(production.finalCutFile, resume: true) } label: { Label(production.watchProgress > 0.02 ? "Resume" : "Play", systemImage: "play.fill") }
                            .buttonStyle(GoldButtonStyle()).disabled(production.finalCutFile == nil)
                        Button { play(production.trailerFile, resume: false) } label: { Label("Trailer", systemImage: "film") }
                            .buttonStyle(GhostButtonStyle()).disabled(production.trailerFile == nil)
                    }
                    Button { production.onWatchlist.toggle() } label: { Label(production.onWatchlist ? "On Watchlist" : "Add to Watchlist", systemImage: production.onWatchlist ? "checkmark" : "plus") }
                        .foregroundStyle(ZMF.gold)
                    Text(production.synopsis.isEmpty ? production.logline : production.synopsis).font(ZMF.label(14)).foregroundStyle(.white.opacity(0.85))
                    if production.productionFormat == .series {
                        SectionHeader(title: "Season \(production.seasonCount)")
                        ForEach(production.sortedEpisodes) { ep in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(ep.number). \(ep.title)").foregroundStyle(.white)
                                Text(ep.synopsis).font(ZMF.label(11)).foregroundStyle(ZMF.muted).lineLimit(2)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    SectionHeader(title: "Cast")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(production.characters.filter { $0.actor != nil }) { c in
                                VStack {
                                    StoredImage(file: c.actor?.headshotFile).frame(width: 70, height: 70).clipShape(Circle())
                                    Text(CharacterBilling.screenName(c)).font(ZMF.label(11)).foregroundStyle(.white)
                                    Text(CharacterBilling.playedBy(c)).font(ZMF.label(9)).foregroundStyle(ZMF.muted)
                                }
                                .frame(width: 90)
                            }
                        }
                    }
                    SectionHeader(title: "Behind the scenes")
                    ForEach(production.cuts.filter { $0.kind != (production.cuts.first(where: { $0.fileName == production.finalCutFile })?.kind ?? "") }) { c in
                        Button { play(c.fileName, resume: false) } label: { Label(c.name, systemImage: "film.stack") }.foregroundStyle(ZMF.gold)
                    }
                    SectionHeader(title: "Credits")
                    Text("A ZMF Hollywood Studios production · Directed with J.A.R.V.I.S. · Made on iPhone").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                }
                .padding(.horizontal)
            }
        }
        .background(ZMF.black.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: Binding(get: { playURL.map { IdentifiedURL(url: $0) } }, set: { playURL = $0?.url })) { item in
            FullScreenPlayer(url: item.url, startAt: startAt) { t in
                if item.url.path == MediaStore.url(production.finalCutFile)?.path {
                    let d = ScreenplayAssembler.runtimeSummary(production).actual
                    production.watchProgress = d > 0 ? min(1, t / max(1, (production.cuts.first(where: { $0.fileName == production.finalCutFile })?.durationSeconds ?? d))) : 0
                }
            }
            .overlay(alignment: .topTrailing) { Button { playURL = nil } label: { Image(systemName: "xmark.circle.fill").font(.title).foregroundStyle(.white) }.padding() }
        }
    }

    private var runtime: String {
        if let c = production.cuts.first(where: { $0.fileName == production.finalCutFile }) { return RuntimeEstimator.format(c.durationSeconds) }
        return "\(production.targetMinutes) min target"
    }

    private func play(_ file: String?, resume: Bool) {
        guard let url = MediaStore.url(file) else { return }
        let total = production.cuts.first(where: { $0.fileName == file })?.durationSeconds ?? 0
        startAt = resume ? production.watchProgress * total : 0
        playURL = url
    }
}
