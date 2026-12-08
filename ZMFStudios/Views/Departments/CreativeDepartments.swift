import SwiftUI
import SwiftData
import AVFoundation
import UniformTypeIdentifiers

struct AcademyHubView: View {
    @Query(sort: \DigitalActor.createdAt) private var actors: [DigitalActor]
    var body: some View {
        List {
            Section { Text("Pick an actor to train. Rehearsals are real takes you film or import; they are measured, reviewed and only approved takes earn XP.").font(ZMF.label(12)).foregroundStyle(ZMF.muted) }
            ForEach(actors) { a in
                NavigationLink { ActingAcademyView(actor: a) } label: {
                    HStack {
                        StoredImage(file: a.headshotFile).frame(width: 44, height: 44).clipShape(Circle())
                        VStack(alignment: .leading) {
                            Text(a.displayName).foregroundStyle(.white)
                            Text("Lv \(a.careerLevel) · \(a.careerRank.rawValue)").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                        }
                    }
                }
            }
        }
        .zmfScreen().navigationTitle("Acting Academy")
    }
}

struct WorldStudioView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \World.createdAt) private var worlds: [World]
    @State private var newName = ""
    var body: some View {
        List {
            Section("New world") {
                HStack {
                    TextField("World name", text: $newName)
                    Button("Create") { let w = World(name: newName); context.insert(w); newName = "" }.disabled(newName.isEmpty)
                }
            }
            ForEach(worlds) { w in
                NavigationLink { WorldDetailView(world: w) } label: {
                    VStack(alignment: .leading) {
                        Text(w.name).foregroundStyle(.white)
                        Text("\(w.locations.count) locations · \(w.era)").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                    }
                }
            }
            .onDelete { idx in idx.map { worlds[$0] }.forEach { context.delete($0) } }
        }
        .zmfScreen().navigationTitle("World Studio")
    }
}

struct WorldDetailView: View {
    @Bindable var world: World
    @Environment(\.modelContext) private var context
    @Environment(JarvisDirector.self) private var jarvis
    @State private var locName = ""
    @State private var generating: LocationItem?
    @State private var status: String?
    static let presets = ["Swimming arena", "College campus", "High school", "Apartment", "Family home", "Restaurant", "Coffee shop", "Hospital", "Christmas market", "New York street", "Beach", "Hollywood studio backlot"]

    var body: some View {
        List {
            Section("World bible") {
                TextField("Era / time period", text: $world.era)
                TextField("Colour palette", text: $world.palette)
                TextField("Geography", text: $world.geography)
                TextField("Notes", text: $world.notes, axis: .vertical)
            }
            Section("Add location") {
                HStack { TextField("Location", text: $locName); Button("Add") { add(locName) }.disabled(locName.isEmpty) }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { ForEach(Self.presets, id: \.self) { p in Button(p) { add(p) }.buttonStyle(.bordered).tint(ZMF.gold) } }
                }
            }
            Section("Locations") {
                ForEach(world.locations) { loc in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(loc.name).foregroundStyle(.white)
                            Spacer()
                            StatusPill(text: loc.interior ? "INT" : "EXT")
                        }
                        if !loc.details.isEmpty { Text(loc.details).font(ZMF.label(11)).foregroundStyle(ZMF.muted) }
                        if !loc.referenceFiles.isEmpty {
                            ScrollView(.horizontal) { HStack { ForEach(loc.referenceFiles, id: \.self) { f in StoredImage(file: f).frame(width: 120, height: 68).clipShape(RoundedRectangle(cornerRadius: 8)) } } }
                        }
                        Button(generating === loc ? "Generating…" : "Generate reference still (local)") { generate(loc) }
                            .font(ZMF.label(12)).foregroundStyle(ZMF.gold).disabled(generating != nil)
                    }
                }
                .onDelete { idx in idx.map { world.locations[$0] }.forEach { context.delete($0) } }
            }
            if let status { Section { Text(status).font(ZMF.label(12)).foregroundStyle(ZMF.muted) } }
        }
        .zmfScreen().navigationTitle(world.name)
    }

    private func add(_ name: String) {
        let l = LocationItem(name: name, interior: !["street", "beach", "campus", "market", "backlot"].contains { name.lowercased().contains($0) }, details: "")
        l.world = world
        context.insert(l)
        locName = ""
    }

    private func generate(_ loc: LocationItem) {
        generating = loc
        Task {
            let prompt = "cinematic establishing film still, \(loc.name), \(loc.details), \(world.era), palette \(world.palette), photorealistic, no people"
            let (img, msg) = await jarvis.generateImage(prompt: prompt, context: context)
            if let img, let f = MediaStore.saveJPEG(img) { loc.referenceFiles.append(f) }
            status = msg
            generating = nil
        }
    }
}

struct WardrobeView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \WardrobeItem.characterName) private var items: [WardrobeItem]
    @State private var editing: WardrobeItem?
    static let presets = ["Sports", "Formal", "Casual", "School", "Work", "Christmas", "Swimming", "Period"]
    var body: some View {
        List {
            Section("New outfit from preset") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { ForEach(Self.presets, id: \.self) { p in Button(p) { let w = WardrobeItem(name: "\(p) look", preset: p); context.insert(w); editing = w }.buttonStyle(.bordered).tint(ZMF.gold) } }
                }
            }
            ForEach(items) { w in
                Button { editing = w } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack { Text(w.name).foregroundStyle(.white); Spacer(); StatusPill(text: w.preset) }
                        Text(w.summary.isEmpty ? "No pieces yet" : w.summary).font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                        Text("\(w.characterName.isEmpty ? "Unassigned" : w.characterName) · \(w.productionTitle) · Story day \(w.storyDay)").font(ZMF.label(11)).foregroundStyle(ZMF.gold.opacity(0.8))
                    }
                }
            }
            .onDelete { idx in idx.map { items[$0] }.forEach { context.delete($0) } }
            Section { Text("The Continuity Supervisor blocks unexpected wardrobe changes between adjacent shots; different outfits are allowed across story days.").font(ZMF.label(11)).foregroundStyle(ZMF.muted) }
        }
        .zmfScreen().navigationTitle("Wardrobe & Makeup")
        .sheet(item: $editing) { w in NavigationStack { WardrobeEditor(item: w) } }
    }
}

struct WardrobeEditor: View {
    @Bindable var item: WardrobeItem
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Form {
            TextField("Name", text: $item.name)
            TextField("Character (e.g. BEAU)", text: $item.characterName)
            TextField("Production", text: $item.productionTitle)
            Stepper("Story day \(item.storyDay)", value: $item.storyDay, in: 1...365)
            Section("Pieces") {
                TextField("Shirt", text: $item.shirt); TextField("Pants", text: $item.pants); TextField("Shoes", text: $item.shoes)
                TextField("Jacket", text: $item.jacket); TextField("Accessories", text: $item.accessories)
            }
            Section("Hair & makeup") { TextField("Hairstyle", text: $item.hairstyle); TextField("Makeup", text: $item.makeup); TextField("Colour palette", text: $item.palette) }
        }
        .navigationTitle("Outfit").toolbar { Button("Done") { dismiss() } }
    }
}

struct AudioStudioView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \AudioAsset.createdAt, order: .reverse) private var assets: [AudioAsset]
    @State private var seconds = 30.0
    @State private var busy = false
    @State private var importing = false
    @State private var player: AVAudioPlayer?
    var body: some View {
        List {
            Section("Procedural ambience (generated on-device)") {
                Stepper("Length \(Int(seconds)) s", value: $seconds, in: 5...300, step: 5)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140))]) {
                    ForEach(ProceduralAudio.Preset.allCases) { p in
                        Button(p.rawValue) { make(p) }.buttonStyle(.bordered).tint(ZMF.gold).disabled(busy)
                    }
                }
                if busy { ProgressView() }
            }
            Section("Sound effects (synthesised on-device)") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140))]) {
                    ForEach(SoundEffects.Effect.allCases) { e in
                        Button(e.rawValue) { makeSFX(e) }.buttonStyle(.bordered).tint(ZMF.gold).disabled(busy)
                    }
                }
                Text("Adds the effect to your library (Sound Effects / Crowd layer). Audition any effect in the VFX & CGI Studio.").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
            }
            Section("Import licensed music / SFX") {
                Button { importing = true } label: { Label("Import audio file", systemImage: "music.note") }
                Text("Use original, licensed or your own audio. AI music generation is not enabled: no verified local model.").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
            }
            Section("Library") {
                ForEach(assets) { a in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(a.name).foregroundStyle(.white)
                            Text("\(a.layer) · \(String(format: "%.0f s", a.duration)) · \(a.origin)").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                        }
                        Spacer()
                        Button { play(a) } label: { Image(systemName: "play.circle") }.foregroundStyle(ZMF.gold)
                    }
                }
                .onDelete { idx in idx.map { assets[$0] }.forEach { MediaStore.delete($0.fileName); context.delete($0) } }
            }
        }
        .zmfScreen().navigationTitle("Audio Studio")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { r in
            guard case .success(let url) = r, let rel = try? MediaStore.importFile(from: url, into: MediaStore.audio) else { return }
            let dur = (try? AVAudioPlayer(contentsOf: MediaStore.root.appendingPathComponent(rel)).duration) ?? 0
            context.insert(AudioAsset(name: url.deletingPathExtension().lastPathComponent, layer: .music, fileName: rel, duration: dur, origin: "Imported by user (licence: user-confirmed)"))
        }
    }

    private func make(_ p: ProceduralAudio.Preset) {
        busy = true
        let secs = seconds
        Task.detached {
            let url = MediaStore.newURL(in: MediaStore.audio, ext: "m4a")
            try? ProceduralAudio.render(p, seconds: secs, to: url)
            await MainActor.run {
                context.insert(AudioAsset(name: p.rawValue, layer: p.layer, fileName: MediaStore.relative(url), duration: secs, origin: "Procedural (generated on device)"))
                busy = false
            }
        }
    }

    private func makeSFX(_ e: SoundEffects.Effect) {
        busy = true
        Task.detached {
            let url = MediaStore.newURL(in: MediaStore.audio, ext: "m4a")
            try? SoundEffects.render(e, to: url)
            await MainActor.run {
                context.insert(AudioAsset(name: e.rawValue, layer: e.layer, fileName: MediaStore.relative(url), duration: e.defaultSeconds, origin: "Procedural SFX (generated on device)"))
                busy = false
            }
        }
    }

    private func play(_ a: AudioAsset) {
        guard let url = MediaStore.url(a.fileName) else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        player = try? AVAudioPlayer(contentsOf: url)
        player?.play()
    }
}

struct AwardsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Award.date, order: .reverse) private var awards: [Award]
    @Query private var productions: [Production]
    var body: some View {
        List {
            Section { Text("ZMF Golden Reel Festival — fictional awards inside your studio simulation. Not real public recognition.").font(ZMF.label(12)).foregroundStyle(ZMF.warning) }
            Section {
                Button("Hold the ZMF Golden Reel ceremony") { ceremony() }.disabled(productions.filter { $0.finalCutFile != nil }.isEmpty)
            }
            ForEach(awards) { a in
                HStack {
                    Image(systemName: "trophy.fill").foregroundStyle(ZMF.gold)
                    VStack(alignment: .leading) {
                        Text(a.title).foregroundStyle(.white)
                        Text("\(a.recipient) · \(a.productionTitle) · \(a.festival) (simulated)").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                    }
                }
            }
        }
        .zmfScreen().navigationTitle("Awards & Festivals")
    }

    /// Awards are decided from measured quality of approved takes, not from XP or random chance.
    private func ceremony() {
        let eligible = productions.filter { $0.finalCutFile != nil }
        func quality(_ p: Production) -> Double {
            let q = p.allShots.compactMap { $0.approvedTake?.quality?.overall }
            return q.isEmpty ? 0 : q.reduce(0, +) / Double(q.count)
        }
        if let best = eligible.max(by: { quality($0) < quality($1) }) {
            let cat = best.productionFormat == .series ? "Best Original Series" : "Best Feature Film"
            context.insert(Award(title: cat, festival: "ZMF Golden Reel", recipient: best.title, productionTitle: best.title))
            if let lead = best.characters.first(where: { $0.role == .lead })?.actor {
                context.insert(Award(title: "Best Leading Actor", festival: "ZMF Golden Reel", recipient: lead.displayName, productionTitle: best.title))
            }
        }
    }
}

struct ProductionCalendarView: View {
    @Query(sort: \Production.createdAt) private var productions: [Production]
    var body: some View {
        List {
            ForEach(ProductionStatus.allCases, id: \.self) { status in
                let items = productions.filter { $0.productionStatus == status }
                if !items.isEmpty {
                    Section(status.rawValue) {
                        ForEach(items) { p in
                            NavigationLink { ProductionDetailView(production: p) } label: {
                                VStack(alignment: .leading) {
                                    Text(p.title).foregroundStyle(.white)
                                    let shots = p.allShots
                                    Text("\(p.episodes.count) unit(s) · \(shots.filter { $0.approvedTake != nil }.count)/\(shots.count) shots approved").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                                }
                            }
                        }
                    }
                }
            }
        }
        .zmfScreen().navigationTitle("Production Calendar")
    }
}

struct ChemistryView: View {
    @Query private var productions: [Production]
    var body: some View {
        let pairs = ChemistryEngine.pairScores(productions: productions)
        List {
            Section { Text("Historical measured quality of approved shots featuring each actor pair.").font(ZMF.label(12)).foregroundStyle(ZMF.muted) }
            if pairs.isEmpty { Text("No approved two-actor shots yet.").foregroundStyle(ZMF.muted) }
            ForEach(pairs, id: \.pair) { p in
                VStack(alignment: .leading, spacing: 4) {
                    Text(p.pair).foregroundStyle(.white)
                    XPBar(fraction: p.quality)
                    Text("\(p.shots) shared shots · measured quality \(Int(p.quality * 100))%").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                }
            }
        }
        .zmfScreen().navigationTitle("Chemistry Engine")
    }
}
