import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import PhotosUI

/// Post-production: assemble rough cut, grade, mix, subtitle and export the final cut.
struct EditorView: View {
    @Bindable var production: Production
    @Environment(\.modelContext) private var context
    @Environment(JarvisDirector.self) private var jarvis
    @Query private var audioAssets: [AudioAsset]
    @Query private var studios: [Studio]
    @State private var assembly: CutAssembler.Assembly?
    @State private var grade = ColorGrade()
    @State private var outputHeight = 1080
    @State private var burnSubs = false
    @State private var musicID: PersistentIdentifier?
    @State private var ambienceID: PersistentIdentifier?
    @State private var busy = false
    @State private var progress = 0.0
    @State private var status: String?
    @State private var importingLUT = false
    @State private var cutName = "Theatrical Cut"
    @State private var episodeFilter: Episode?

    var body: some View {
        List {
            Section("1 · Automatic rough cut") {
                if production.productionFormat == .series {
                    Picker("Episode", selection: $episodeFilter) {
                        Text("All episodes").tag(Episode?.none)
                        ForEach(production.sortedEpisodes) { Text($0.code).tag(Episode?.some($0)) }
                    }
                }
                Button(busy ? "Assembling…" : "Assemble rough cut") { assemble() }.disabled(busy)
                if let a = assembly {
                    Text(a.report).font(ZMF.label(12)).foregroundStyle(a.isComplete ? ZMF.success : ZMF.warning)
                    LabeledValue(label: "Timeline length", value: RuntimeEstimator.format(a.timeline.totalDuration))
                    ForEach(a.timeline.clips) { c in
                        HStack {
                            Text(c.label).font(ZMF.label(11)).foregroundStyle(.white)
                            Spacer()
                            Text(String(format: "%.1fs", c.duration)).font(ZMF.label(10)).foregroundStyle(ZMF.muted)
                            let k = TakeMediaKind(rawValue: c.kind)
                            StatusPill(text: c.kind == "Title" ? "Title" : (k?.isLiveAction == true ? "Live" : (k == .virtualProduction ? "Rendered" : "Preview")),
                                       color: k?.isLiveAction == true ? ZMF.success : (k == .virtualProduction ? ZMF.gold : ZMF.warning))
                        }
                    }
                    .onMove { from, to in assembly?.timeline.clips.move(fromOffsets: from, toOffset: to) }
                    .onDelete { idx in assembly?.timeline.clips.remove(atOffsets: idx) }
                }
            }
            Section("2 · Colour grade") {
                Picker("Look", selection: $grade) { ForEach(ColorGrade.presets, id: \.self) { Text($0.name).tag($0) } }
                VStack(alignment: .leading) {
                    Text(String(format: "Exposure %+.2f EV", grade.exposure)); Slider(value: $grade.exposure, in: -1...1)
                    Text(String(format: "Contrast %.2f", grade.contrast)); Slider(value: $grade.contrast, in: 0.7...1.4)
                    Text(String(format: "Saturation %.2f", grade.saturation)); Slider(value: $grade.saturation, in: 0...1.5)
                    Text("Temperature \(Int(grade.temperature)) K"); Slider(value: $grade.temperature, in: 3500...9000)
                    Text(String(format: "Vignette %.1f", grade.vignette)); Slider(value: $grade.vignette, in: 0...2)
                }
                .font(ZMF.label(11))
                Button(grade.lutFile == nil ? "Import .cube LUT" : "LUT loaded ✓ (replace)") { importingLUT = true }
            }
            Section("3 · Sound") {
                Picker("Music", selection: $musicID) {
                    Text("None").tag(PersistentIdentifier?.none)
                    ForEach(audioAssets.filter { $0.layer == AudioLayer.music.rawValue }) { Text($0.name).tag(PersistentIdentifier?.some($0.persistentModelID)) }
                }
                Picker("Ambience", selection: $ambienceID) {
                    Text("None").tag(PersistentIdentifier?.none)
                    ForEach(audioAssets.filter { $0.layer != AudioLayer.music.rawValue }) { Text($0.name).tag(PersistentIdentifier?.some($0.persistentModelID)) }
                }
                Text("Music and ambience automatically duck under dialogue. Generate ambience in the Audio Studio.").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
            }
            Section("4 · Export") {
                Toggle("Burn in subtitles", isOn: $burnSubs)
                Picker("Resolution", selection: $outputHeight) { Text("720p").tag(720); Text("1080p").tag(1080); Text("4K").tag(2160) }.pickerStyle(.segmented)
                TextField("Cut name", text: $cutName)
                Button(busy ? "Rendering…" : "Export final cut") { export() }.disabled(busy || assembly == nil)
                if busy { ProgressView(value: progress) }
                if let status { Text(status).font(ZMF.label(12)).foregroundStyle(ZMF.muted) }
            }
            Section("Director's cuts") {
                ForEach(production.cuts.sorted { $0.createdAt > $1.createdAt }) { c in
                    VStack(alignment: .leading) {
                        Text(c.name).foregroundStyle(.white)
                        Text("\(RuntimeEstimator.format(c.durationSeconds)) · \(c.coverageLabel)").font(ZMF.label(11)).foregroundStyle(c.isComplete ? ZMF.success : ZMF.warning)
                        HStack {
                            Button("Set as feature presentation") { production.finalCutFile = c.fileName; production.finalCutIsComplete = c.isComplete }
                            if let url = MediaStore.url(c.fileName) { ShareLink(item: url) { Image(systemName: "square.and.arrow.up") } }
                        }
                        .buttonStyle(.borderless).font(ZMF.label(11)).foregroundStyle(ZMF.gold)
                    }
                }
                let bloopers = production.allShots.flatMap(\.takes).filter { $0.blooperCandidate && $0.kind.isLiveAction }
                if !bloopers.isEmpty { Button("Assemble blooper reel (\(bloopers.count) takes)") { blooperReel(bloopers) } }
            }
        }
        .zmfScreen().navigationTitle("Editor")
        .fileImporter(isPresented: $importingLUT, allowedContentTypes: [.cubeLUT, .data]) { r in
            if case .success(let url) = r, let rel = try? MediaStore.importFile(from: url, into: MediaStore.dir("LUTs")) {
                if LUTLoader.load(MediaStore.root.appendingPathComponent(rel)) != nil { grade.lutFile = rel; status = "LUT loaded." } else { status = "Not a valid .cube 3D LUT." }
            }
        }
    }

    private func assemble() {
        busy = true
        Task {
            do { assembly = try await CutAssembler.assemble(production: production, episode: episodeFilter); status = nil }
            catch { status = error.localizedDescription }
            busy = false
        }
    }

    private func buildTimeline(_ base: Timeline) -> Timeline {
        var tl = base
        tl.grade = grade
        tl.outputHeight = outputHeight
        tl.burnInSubtitles = burnSubs
        tl.aspect = production.aspectRatio
        if let id = musicID, let m = audioAssets.first(where: { $0.persistentModelID == id }) {
            tl.audio.append(AudioClip(file: m.fileName, start: 0, duration: nil, layer: AudioLayer.music.rawValue, volume: 0.7, loop: true))
        }
        if let id = ambienceID, let a = audioAssets.first(where: { $0.persistentModelID == id }) {
            tl.audio.append(AudioClip(file: a.fileName, start: 0, duration: nil, layer: AudioLayer.ambience.rawValue, volume: 0.5, loop: true))
        }
        return tl
    }

    private func export() {
        guard let a = assembly else { return }
        let blockers = ConsentGuard.blockers(for: production, use: .export)
        guard blockers.isEmpty else { status = "Export blocked: " + blockers.joined(separator: "; "); return }
        busy = true
        progress = 0
        let out = MediaStore.newURL(in: MediaStore.exports, ext: "mp4")
        let tl = buildTimeline(a.timeline)
        Task {
            do {
                let r = try await VideoComposer.export(tl, to: out) { p in Task { @MainActor in progress = p } }
                let cut = CutVersion(name: cutName, kind: cutName.lowercased().replacingOccurrences(of: " ", with: "-"), fileName: MediaStore.relative(r.url))
                cut.durationSeconds = r.duration
                cut.liveActionShots = a.liveActionShots
                cut.previewShots = a.previewShots
                cut.missingShots = a.missingShots
                cut.renderedShots = a.renderedShots
                cut.production = production
                context.insert(cut)
                production.finalCutFile = cut.fileName
                production.finalCutIsComplete = a.isComplete
                production.finalCutReport = a.report
                if production.backdropFile == nil { production.backdropFile = production.allShots.compactMap { $0.storyboardFile }.first }
                production.status = ProductionStatus.postProduction.rawValue
                let res = "\(Int(r.renderSize.width))×\(Int(r.renderSize.height))"
                status = "Exported \(RuntimeEstimator.format(r.duration)) at \(res)" + (r.isUpscaled ? " — UPSCALED from \(r.maxSourceHeight)p source (not native)." : " (native).") + " " + a.report
                studios.first?.productionHours += r.duration / 3600
                Haptics.success()
            } catch { status = error.localizedDescription }
            busy = false
        }
    }

    private func blooperReel(_ takes: [Take]) {
        busy = true
        Task {
            var tl = Timeline()
            tl.aspect = production.aspectRatio
            let card = try? await TitleRenderer.renderCard(.init(lines: ["Bloopers", production.title], seconds: 3), size: production.aspect.renderSize(height: 720))
            if let card { tl.clips.append(TimelineClip(file: card.path, isAbsolute: true, duration: 3, label: "Bloopers", kind: "Title")) }
            for t in takes { tl.clips.append(TimelineClip(file: t.mediaFile, duration: max(1, (t.quality?.durationSeconds ?? 4)), label: "Take \(t.number)", kind: t.mediaKind)) }
            tl.outputHeight = 720
            let out = MediaStore.newURL(in: MediaStore.exports, ext: "mp4")
            do {
                let r = try await VideoComposer.export(tl, to: out)
                let cut = CutVersion(name: "Blooper Reel", kind: "bloopers", fileName: MediaStore.relative(r.url))
                cut.durationSeconds = r.duration
                cut.liveActionShots = takes.count
                cut.production = production
                context.insert(cut)
                status = "Blooper reel ready (behind-the-scenes)."
            } catch { status = error.localizedDescription }
            busy = false
        }
    }
}

struct ReleaseView: View {
    @Bindable var production: Production
    @Environment(\.modelContext) private var context
    @Environment(JarvisDirector.self) private var jarvis
    @Query private var studios: [Studio]
    @State private var busy = false
    @State private var status: String?
    @State private var tagline = "More than a race."
    @State private var packageURL: URL?
    @State private var posterItem: PhotosPickerItem?

    var body: some View {
        List {
            Section("Automatic trailer director") {
                Picker("Length", selection: $production.trailerSeconds) { ForEach([15, 30, 60, 90, 120], id: \.self) { Text("\($0) s").tag($0) } }
                TextField("Tagline", text: $tagline)
                Button(busy ? "Cutting…" : "Build trailer from approved highlights") { trailer() }.disabled(busy)
                if production.trailerFile != nil { Label("Trailer ready", systemImage: "checkmark.seal").foregroundStyle(ZMF.success) }
            }
            Section("Movie poster studio") {
                if production.posterFile != nil { StoredImage(file: production.posterFile, contentMode: .fit).frame(maxHeight: 320) }
                Button("Compose poster from approved stills") { poster(background: nil) }
                PhotosPicker(selection: $posterItem, matching: .images) { Text("Compose poster from a chosen image") }
                Button("Generate key art locally, then compose") { generatePoster() }.disabled(busy)
            }
            Section("Release") {
                Button("Release to ZMF+") { release() }.disabled(production.finalCutFile == nil)
                Text(production.finalCutIsComplete ? "Final cut: complete live action." : "Final cut contains previews/unfilmed slates — it will be shown in ZMF+ as a WORK-IN-PROGRESS cut.").font(ZMF.label(11)).foregroundStyle(production.finalCutIsComplete ? ZMF.success : ZMF.warning)
                Button("Build release package (.zip)") { package() }.disabled(busy)
                if let packageURL { ShareLink(item: packageURL) { Label("Share release package", systemImage: "shippingbox") } }
                if let status { Text(status).font(ZMF.label(12)).foregroundStyle(ZMF.muted) }
            }
            if production.productionFormat == .series && production.productionStatus == .released {
                Section("Automatic season renewal") {
                    Button("Draft Season \(production.seasonCount + 1) proposal") { renewal() }
                }
            }
        }
        .zmfScreen().navigationTitle("Release")
        .onChange(of: posterItem) { _, item in
            Task { if let d = try? await item?.loadTransferable(type: Data.self), let img = UIImage(data: d) { poster(background: img) } }
        }
    }

    private func trailer() {
        busy = true
        Task {
            do {
                var a = try await TrailerDirector.build(production: production, seconds: production.trailerSeconds,
                                                        taglines: [production.logline.isEmpty ? "Every legend begins with a first scene." : production.logline, tagline, "Coming soon"])
                a.timeline.outputHeight = 1080
                a.timeline.grade = ColorGrade.presets[1]
                let out = MediaStore.newURL(in: MediaStore.exports, ext: "mp4")
                let r = try await VideoComposer.export(a.timeline, to: out)
                production.trailerFile = MediaStore.relative(r.url)
                status = a.liveActionShots == 0 ? "No approved live-action footage yet: built an honest title-only teaser." : "Trailer: \(a.liveActionShots) live-action highlights, \(RuntimeEstimator.format(r.duration))."
            } catch { status = error.localizedDescription }
            busy = false
        }
    }

    private func poster(background: UIImage?) {
        let bg = background ?? MediaStore.image(production.allShots.compactMap { $0.storyboardFile }.first ?? production.characters.compactMap { $0.actor?.headshotFile }.first)
        let img = TitleRenderer.poster(title: production.title, tagline: tagline, background: bg)
        production.posterFile = MediaStore.saveJPEG(img)
        if production.backdropFile == nil, let bg { production.backdropFile = MediaStore.saveJPEG(bg) }
    }

    private func generatePoster() {
        busy = true
        Task {
            let (img, msg) = await jarvis.generateImage(prompt: "cinematic movie key art, \(production.genres.joined(separator: " ")), \(production.logline), dramatic lighting, photorealistic, no text", context: context)
            if let img { poster(background: img) }
            status = msg
            busy = false
        }
    }

    private func release() {
        production.status = ProductionStatus.released.rawValue
        production.releaseDate = Date()
        studios.first?.xp += 300
        for ch in production.characters {
            guard let a = ch.actor else { continue }
            let performed = production.allShots.contains { $0.approvedTake?.kind.isLiveAction == true && $0.actorNames.contains(ch.name.uppercased()) }
            guard performed else { continue } // cast but never performed: no XP
            CareerEngine.grant(to: a, activity: production.productionFormat == .series ? .episodeReleased : .productionCompleted, category: .conversation,
                               approved: true, screenSeconds: 120, productionTitle: production.title, context: context, studio: studios.first)
        }
        jarvis.say("\(production.title) premiered on ZMF+.")
        Haptics.success()
    }

    private func package() {
        do { packageURL = try ReleasePackager.build(production); status = "Release package saved to Files › ZMF › Exports." }
        catch { status = error.localizedDescription }
    }

    private func renewal() {
        busy = true
        Task {
            let engine = jarvis.languageEngine
            let summary = production.sortedEpisodes.map { "\($0.code): \($0.synopsis)" }.joined(separator: "\n")
            var text = "Season \(production.seasonCount + 1) proposal (rule-based): continue unresolved threads from the finale; raise stakes for \(production.characters.filter { $0.role == .lead }.map(\.name).joined(separator: " & "))."
            if engine.isGenerative, let t = try? await engine.generate(system: "You are a showrunner pitching the next season. Stay consistent with established continuity.", prompt: "Pitch season \(production.seasonCount + 1) in 6 bullet points based on:\n\(summary.prefix(6000))", maxTokens: 500, temperature: 0.8) {
                text = t
            }
            production.outline += "\n\n— SEASON \(production.seasonCount + 1) PROPOSAL —\n" + text
            status = "Season proposal added to the production outline."
            busy = false
        }
    }
}
