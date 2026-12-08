import SwiftUI
import SwiftData
import PhotosUI

/// The Film tab: Text → Video, Image → Video and Screenplay → Movie, with @mentions for the cast.
struct FilmStudioView: View {
    @Environment(\.modelContext) private var context
    @Environment(JarvisDirector.self) private var jarvis
    @Query(sort: \Production.createdAt, order: .reverse) private var productions: [Production]
    @Query(sort: \DigitalActor.fullName) private var actors: [DigitalActor]
    @Query(sort: \FilmClip.createdAt, order: .reverse) private var clips: [FilmClip]
    @AppStorage(AutoFilmDirector.autoFilmKey) private var autoFilm = false

    @State private var mode: FilmMode = .textToVideo
    @State private var productionID: PersistentIdentifier?
    @State private var prompt = ""
    @State private var title = ""
    @State private var seconds = 6.0
    @State private var quality: FilmQuality = .hd
    @State private var aspect: AspectRatioOption = .widescreen
    @State private var backdrop: BackdropSource = .auto
    @State private var cgiSet: CGISet?
    @State private var effects: [VFXEffect] = []
    @State private var autoEffects = true
    @AppStorage("zmf.film.aiDirect") private var aiDirect = true
    @State private var voice: DialogueVoice = .best
    @State private var pickerItem: PhotosPickerItem?
    @State private var image: UIImage?
    @State private var animateSubject = true
    @State private var busy = false
    @State private var progress = 0.0
    @State private var stage = ""
    @State private var status: String?
    @State private var playing: PlayableURL?
    @State private var task: Task<Void, Never>?

    private var production: Production? { productions.first { $0.persistentModelID == productionID } }
    private var candidates: [MentionCandidate] { MentionParser.candidates(production: production, actors: actors) }

    var body: some View {
        Form {
            Section {
                Picker("Mode", selection: $mode) { ForEach(FilmMode.allCases) { Label($0.rawValue, systemImage: $0.symbol).tag($0) } }
                    .pickerStyle(.segmented)
                Picker("Production", selection: $productionID) {
                    Text(mode == .screenplay ? "Choose a production" : "None — quick clip").tag(PersistentIdentifier?.none)
                    ForEach(productions) { Text($0.title).tag(PersistentIdentifier?.some($0.persistentModelID)) }
                }
                .onChange(of: productionID) { _, _ in if let p = production { aspect = p.aspect } }
            } footer: {
                Text(mode == .screenplay ? "J.A.R.V.I.S. plans every shot from the screenplay, films them with the cast, edits and exports the movie."
                     : "Type @ to put characters or actors in the scene. Give them lines with “@Name: line”. With a production selected, @mentions are its CHARACTERS.")
            }

            switch mode {
            case .textToVideo, .imageToVideo: clipForm
            case .screenplay: screenplayForm
            }

            if busy || status != nil {
                Section {
                    if busy {
                        ProgressView(value: progress).tint(ZMF.gold)
                        Text(stage).font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                        Button("Stop", role: .destructive) { task?.cancel() }
                    }
                    if let status { Text(status).font(ZMF.label(12)).foregroundStyle(ZMF.muted) }
                }
            }

            Section("Your clips") {
                if clips.isEmpty { Text("Nothing filmed yet.").foregroundStyle(ZMF.muted) }
                ForEach(clips) { c in
                    HStack(spacing: 10) {
                        Button { if let u = MediaStore.url(c.fileName) { playing = PlayableURL(url: u) } } label: {
                            VideoThumbnail(file: c.fileName).frame(width: 96, height: 54).clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(Image(systemName: "play.fill").foregroundStyle(.white.opacity(0.85)))
                        }.buttonStyle(.plain)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.title).foregroundStyle(.white).lineLimit(1)
                            Text("\(c.mode) · \(String(format: "%.0f s", c.seconds))" + (c.castNames.isEmpty ? "" : " · " + c.castNames.joined(separator: ", ")))
                                .font(ZMF.label(10)).foregroundStyle(ZMF.muted).lineLimit(2)
                            StatusPill(text: "Virtual production render", color: ZMF.gold)
                        }
                        Spacer(minLength: 0)
                        if let u = MediaStore.url(c.fileName) { ShareLink(item: u) { Image(systemName: "square.and.arrow.up") }.buttonStyle(.borderless) }
                    }
                }
                .onDelete { idx in idx.map { clips[$0] }.forEach { MediaStore.delete($0.fileName); context.delete($0) } }
            }
        }
        .zmfScreen()
        .navigationTitle("Film")
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task { if let d = try? await item.loadTransferable(type: Data.self) { image = UIImage(data: d) }; pickerItem = nil }
        }
        .fullScreenCover(item: $playing) { p in
            FullScreenPlayer(url: p.url).overlay(alignment: .topTrailing) { Button { playing = nil } label: { Image(systemName: "xmark.circle.fill").font(.title) }.padding() }
        }
    }

    // MARK: Text / image

    @ViewBuilder private var clipForm: some View {
        if mode == .imageToVideo {
            Section("Image") {
                if let image { Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 220).clipShape(RoundedRectangle(cornerRadius: 10)) }
                PhotosPicker(selection: $pickerItem, matching: .images) { Label(image == nil ? "Choose a photo" : "Choose another photo", systemImage: "photo") }
                Button { generateStill() } label: { Label("Create the image from the prompt (image model)", systemImage: "wand.and.stars") }
                    .disabled(busy || prompt.isEmpty || jarvis.models.diffusionModel == nil)
                Toggle("Animate the person in the image (2.5D)", isOn: $animateSubject)
            }
        }
        Section(mode == .textToVideo ? "Prompt" : "Motion & cast (optional)") {
            TextField(mode == .textToVideo ? "Night swimming pool, slow push in. @Beau and @Oliver face each other.\n@Beau: You can't beat me.\n@Oliver: Watch me."
                                           : "Slow push in, rain. @Maya walks into frame.", text: $prompt, axis: .vertical)
                .lineLimit(4...10)
            mentionBar
            let script = FilmStudio.parse(prompt, production: production, actors: actors)
            if !script.cast.isEmpty || !script.unresolved.isEmpty || !script.uncast.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    if !script.cast.isEmpty {
                        Text("In the scene: " + script.cast.map(\.name).joined(separator: ", ")).font(ZMF.label(11)).foregroundStyle(ZMF.success)
                    }
                    if !script.lines.isEmpty { Text("\(script.lines.count) line(s) of dialogue · \(script.shotType.rawValue)").font(ZMF.label(11)).foregroundStyle(ZMF.muted) }
                    if !script.unresolved.isEmpty { Text("Unknown: " + script.unresolved.joined(separator: ", ")).font(ZMF.label(11)).foregroundStyle(ZMF.warning) }
                    if !script.uncast.isEmpty { Text("No actor cast yet: " + script.uncast.joined(separator: ", ")).font(ZMF.label(11)).foregroundStyle(ZMF.warning) }
                    ForEach(VirtualProductionStudio.blockers(script.cast), id: \.self) { Text($0).font(ZMF.label(11)).foregroundStyle(ZMF.danger) }
                }
            }
            TextField("Clip title (optional)", text: $title)
            Toggle(isOn: $aiDirect) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("J.A.R.V.I.S. directs it")
                    Text("Writes @character dialogue if you didn't, and designs VFX & SFX (including brand-new ones) before filming.")
                        .font(ZMF.label(10)).foregroundStyle(ZMF.muted)
                }
            }
        }
        Section("Output") {
            VStack(alignment: .leading) {
                Text(String(format: "Length at least %.0f s (dialogue can make it longer)", seconds)).font(ZMF.label(12))
                Slider(value: $seconds, in: 2...20, step: 1)
            }
            Picker("Quality", selection: $quality) { ForEach(FilmQuality.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            Picker("Aspect", selection: $aspect) { ForEach(AspectRatioOption.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            Text("Draft 540p renders fastest. Every shot after the first reuses the matted cast and cached sets.").font(ZMF.label(10)).foregroundStyle(ZMF.muted)
        }
        Section {
            DisclosureGroup("Set, effects & voice") {
                if mode == .textToVideo {
                    Picker("Set", selection: $backdrop) {
                        ForEach([BackdropSource.auto, .generatedPlate, .cgi]) { Text($0.rawValue).tag($0) }
                    }
                    if backdrop != .generatedPlate {
                        Picker("CGI set", selection: $cgiSet) {
                            Text("Match the prompt").tag(CGISet?.none)
                            ForEach(CGISet.allCases) { Text($0.rawValue).tag(CGISet?.some($0)) }
                        }
                    }
                }
                Toggle("Choose effects from the prompt", isOn: $autoEffects)
                if !autoEffects { VFXChips(selection: $effects) }
                Picker("Dialogue voice", selection: $voice) { ForEach(DialogueVoice.allCases) { Text($0.rawValue).tag($0) } }
            }
            Button(busy ? "Filming…" : "Film it") { film() }
                .buttonStyle(GoldButtonStyle())
                .disabled(busy || (mode == .textToVideo && prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) || (mode == .imageToVideo && image == nil))
        } footer: {
            Text("Real video rendered on this iPhone: your cast (from approved references) on a generated, CGI or photo set, with camera moves, mouth movement on dialogue, VFX, ambience and SFX. It is a labelled 2.5D/CGI virtual-production render — not photoreal generated footage.")
        }
    }

    @ViewBuilder private var mentionBar: some View {
        let partial = MentionParser.partial(in: prompt)
        let list = candidates.filter { c in
            guard let p = partial, !p.isEmpty else { return true }
            return MentionParser.normalize(c.token).hasPrefix(p) || MentionParser.normalize(c.display).hasPrefix(p)
        }
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(list.prefix(24)) { c in
                    Button {
                        prompt = partial != nil ? MentionParser.complete(prompt, with: c) : (prompt.isEmpty || prompt.hasSuffix(" ") || prompt.hasSuffix("\n") ? prompt : prompt + " ") + "@" + c.token + " "
                    } label: {
                        VStack(spacing: 0) {
                            Text("@" + c.display).font(ZMF.label(11)).lineLimit(1)
                            Text(c.subtitle).font(ZMF.label(8)).opacity(0.7)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .foregroundStyle(partial != nil ? Color.black : ZMF.gold)
                        .background(partial != nil ? ZMF.gold : ZMF.gold.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Screenplay

    @ViewBuilder private var screenplayForm: some View {
        Section {
            if let p = production {
                let shots = p.allShots
                let covered = shots.filter { s in s.takes.contains { $0.kind.coversShot } }.count
                LabeledValue(label: "Scenes", value: "\(p.sortedEpisodes.flatMap(\.sortedScenes).count)")
                LabeledValue(label: "Shots filmed", value: "\(covered)/\(shots.count)")
                Picker("Quality", selection: $quality) { ForEach(FilmQuality.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                Button(busy ? "Making the movie…" : "Make the movie") { makeMovie(p) }.buttonStyle(GoldButtonStyle()).disabled(busy)
                if let f = p.finalCutFile, let u = MediaStore.url(f) {
                    Button { playing = PlayableURL(url: u) } label: { Label("Play the final cut", systemImage: "play.rectangle.fill") }
                    Text(p.finalCutReport).font(ZMF.label(10)).foregroundStyle(ZMF.muted)
                }
            } else {
                Text("Pick a production with a screenplay above.").foregroundStyle(ZMF.muted)
            }
            Toggle("Automatically film every new screenplay", isOn: $autoFilm)
            if let p = production {
                NavigationLink { AutopilotView(production: p).onAppear { if p.autopilotStage < 0 { p.autopilotStage = (p.revisions.isEmpty ? AutopilotStage.screenplay : .casting).rawValue } } } label: {
                    Label("Run the whole production on Autopilot (storyboards, VFX/SFX design, filming, final cut — you approve)", systemImage: "wand.and.stars.inverse")
                        .foregroundStyle(ZMF.gold)
                }
            }
        } header: {
            Text("Screenplay → movie")
        } footer: {
            Text("Shots that already have live-action or rendered takes are kept. Characters keep their actors in every shot; consent is checked for each one.")
        }
    }

    // MARK: Actions

    private func begin() {
        busy = true; progress = 0; status = nil; stage = "Starting…"
        UIApplication.shared.isIdleTimerDisabled = true
    }
    private func end() {
        busy = false
        UIApplication.shared.isIdleTimerDisabled = false
    }
    private func report(_ f: Double, _ s: String) { progress = f; stage = s }

    private func film() {
        begin()
        let fx = effects, auto = autoEffects, bd = backdrop, set = cgiSet, v = voice, m = mode
        let start = Date()
        task = Task {
            do {
                // Automation: J.A.R.V.I.S. writes the dialogue and designs the effects before filming.
                var design: ShotDesign?
                var directedNote = ""
                if aiDirect {
                    report(0.01, "J.A.R.V.I.S. is directing the clip")
                    jarvis.prepareForLanguage()
                    let d = await ShotDesigner.directClip(prompt: prompt, castTokens: MentionParser.mentions(in: prompt), production: production,
                                                          imageToVideo: m == .imageToVideo, engine: jarvis.languageEngine)
                    try Task.checkCancellation()
                    if d.wroteDialogue { prompt = d.prompt; directedNote = "Dialogue written by J.A.R.V.I.S. " }
                    design = d.design
                    if !d.design.summary.isEmpty { directedNote += "Design (\(d.design.designer)): \(d.design.summary). " }
                    LlamaRuntime.shared.unload()
                }
                let overrides: (inout FilmingOptions) -> Void = { o in
                    if let design { FilmingOptions.apply(design, to: &o, hasStoryboard: m == .imageToVideo) }
                    if m == .imageToVideo { o.backdrop = .storyboard }
                    if !auto { o.effects = fx }
                    if m == .textToVideo && bd != .auto { o.backdrop = bd }
                    if let set { o.cgiSet = set }
                    o.voice = v
                }
                let clip: FilmClip
                if mode == .imageToVideo, let image {
                    clip = try await FilmStudio.imageToVideo(image: image, prompt: prompt, title: title, production: production, actors: actors, seconds: seconds,
                                                             animateSubject: animateSubject, quality: quality, aspect: aspect, overrides: overrides,
                                                             jarvis: jarvis, context: context) { f, s in Task { @MainActor in report(f, s) } }
                } else {
                    clip = try await FilmStudio.textToVideo(prompt: prompt, title: title, production: production, actors: actors, seconds: seconds,
                                                            quality: quality, aspect: aspect, overrides: overrides,
                                                            jarvis: jarvis, context: context) { f, s in Task { @MainActor in report(f, s) } }
                }
                status = String(format: "Filmed “%@” (%.0f s) in %.0f s. ", clip.title, clip.seconds, Date().timeIntervalSince(start)) + directedNote + clip.notes
                if let u = MediaStore.url(clip.fileName) { playing = PlayableURL(url: u) }
                Haptics.success()
            } catch is CancellationError {
                status = "Stopped."
            } catch {
                status = error.localizedDescription
            }
            end()
        }
    }

    private func generateStill() {
        begin()
        stage = "Creating the image on the Neural Engine"
        let desc = MentionParser.description(of: prompt, keepNames: false)
        task = Task {
            let (img, msg) = await jarvis.generateImage(prompt: desc + ", cinematic live-action film still, photorealistic", context: context)
            if let img { image = img }
            status = msg
            end()
        }
    }

    private func makeMovie(_ p: Production) {
        begin()
        let q = quality
        task = Task {
            do {
                status = try await AutoFilmDirector.makeMovie(production: p, quality: q, jarvis: jarvis, context: context) { f, s in Task { @MainActor in report(f, s) } }
                Haptics.success()
            } catch is CancellationError {
                status = "Stopped. Filmed shots are kept; tap again to continue."
            } catch {
                status = error.localizedDescription
            }
            end()
        }
    }
}
