import SwiftUI
import PhotosUI
import AVKit
import AVFoundation
import JarvisCore
import JarvisApple

/// Synthesises a line to an AudioClip on device: the owner's Apple Personal Voice when authorised for their own
/// clone, otherwise a system voice (labelled as text-to-speech, never as a clone of anyone's voice).
enum CinemaVoice {
    static func personalVoices() async -> [AVSpeechSynthesisVoice] {
        let status = await withCheckedContinuation { c in AVSpeechSynthesizer.requestPersonalVoiceAuthorization { c.resume(returning: $0) } }
        guard status == .authorized else { return [] }
        return AVSpeechSynthesisVoice.speechVoices().filter { $0.voiceTraits.contains(.isPersonalVoice) }
    }

    static let synth = AVSpeechSynthesizer()

    static func render(_ text: String, voice: AVSpeechSynthesisVoice?, emotion: Emotion) async throws -> AudioClip {
        let u = AVSpeechUtterance(string: text)
        u.voice = voice ?? AVSpeechSynthesisVoice(language: "en-US")
        switch emotion {
        case .sad, .tender: u.rate = 0.44; u.pitchMultiplier = 0.95
        case .angry, .determined: u.rate = 0.52; u.pitchMultiplier = 1.0
        case .happy, .surprised: u.rate = 0.5; u.pitchMultiplier = 1.08
        default: u.rate = 0.48
        }
        final class Acc: @unchecked Sendable { var s: [Float] = []; var rate = 22_050; var done = false }
        let acc = Acc()
        return try await withCheckedThrowingContinuation { cont in
            synth.write(u) { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                if pcm.frameLength == 0 {
                    if !acc.done { acc.done = true; cont.resume(returning: AudioClip(samples: acc.s, sampleRate: acc.rate)) }
                    return
                }
                acc.rate = Int(pcm.format.sampleRate)
                if let f = pcm.floatChannelData { acc.s += Array(UnsafeBufferPointer(start: f[0], count: Int(pcm.frameLength))) }
                else if let i = pcm.int16ChannelData { acc.s += UnsafeBufferPointer(start: i[0], count: Int(pcm.frameLength)).map { Float($0) / 32768 } }
            }
        }
    }
}

struct CloneCinemaView: View {
    @EnvironmentObject var model: AppModel
    @State private var clones = CloneStore.shared.all()
    @State private var scenes: [CloneScene] = []
    @State private var sceneIndex = 0
    @State private var typed = "INT. GRAND HALL - EVENING\n\nNOVA\n(softly)\nI didn't think you would come tonight.\n\nKAI\nNeither did I. But some promises are worth keeping.\n\nNOVA\nThen stay.\n"
    @State private var cast: [String: String] = [:]           // character -> clone id
    @State private var plates: [String: URL] = [:]            // scene heading -> location photo
    @State private var plateItem: PhotosPickerItem?
    @State private var portraitItem: PhotosPickerItem?
    @State private var portraitFor: String?
    @State private var lookIndex = 0
    @State private var quality = 1
    @State private var personal: [AVSpeechSynthesisVoice] = []
    @State private var busy = false
    @State private var progress: Double?
    @State private var status = ""
    @State private var rendered: [Int: URL] = [:]
    @State private var playing: URL?

    var scene: CloneScene? { scenes.indices.contains(sceneIndex) ? scenes[sceneIndex] : nil }

    var body: some View {
        ScreenScaffold(title: "Clone Cinema") {
            introCard
            scriptCard
            if let scene { castCard(scene); locationCard(scene); renderCard(scene) }
            finalCutCard
            if let playing { VideoPlayer(player: AVPlayer(url: playing)).frame(height: 230).clipShape(RoundedRectangle(cornerRadius: 12)) }
        }
        .task { loadScript(); personal = await CinemaVoice.personalVoices() }
        .onChange(of: plateItem) { _, item in savePlate(item) }
        .onChange(of: portraitItem) { _, item in savePortrait(item) }
    }

    private var introCard: some View {
        Card(title: "Photoreal scenes from your clones — no recording") {
            Text("Your consented clones perform the script from their own photos: lip-synced dialogue, blinks and head movement, cut into a real location photo with cinematic coverage, depth of field and a film grade. No 3D actors are used.")
                .font(.caption)
            Text("Limits: faces and upper bodies perform; bodies don't walk, gesture or touch. Voices are your Apple Personal Voice (for your own clone, if you've made one in Settings › Accessibility) or system text-to-speech, labelled as such.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private var scriptCard: some View {
        Card(title: "1 · Scene") {
            if scenes.isEmpty {
                TextEditor(text: $typed).frame(minHeight: 140).font(.system(.caption, design: .monospaced))
                Button("Use this scene") { scenes = CloneCinema.scenes(fountain: typed).filter { !$0.lines.isEmpty }; autoCast() }.jarvisButton()
            } else {
                Picker("Scene", selection: $sceneIndex) {
                    ForEach(scenes.indices, id: \.self) { i in Text("\(i + 1). \(scenes[i].heading.isEmpty ? "Scene" : scenes[i].heading)").tag(i) }
                }
                if let scene { Text("\(scene.lines.count) lines · \(scene.characters.joined(separator: ", "))").font(.caption2) }
                Button("Type a different scene") { scenes = []; sceneIndex = 0 }.font(.caption)
            }
        }
    }

    private func castCard(_ scene: CloneScene) -> some View {
        Card(title: "2 · Cast your clones") {
            if clones.isEmpty { Text("Make a clone first in Actor Clones.").font(.caption).foregroundStyle(.orange) }
            ForEach(scene.characters, id: \.self) { ch in
                VStack(alignment: .leading, spacing: 4) {
                    Picker(ch, selection: Binding(get: { cast[ch] ?? "" }, set: { cast[ch] = $0.isEmpty ? nil : $0 })) {
                        Text("Choose a clone…").tag("")
                        ForEach(clones) { c in Text(c.name).tag(c.id) }
                    }
                    if let id = cast[ch], let c = clones.first(where: { $0.id == id }) {
                        let n = CloneStore.shared.photos(c).count
                        HStack {
                            Text(n == 0 ? "No photo yet — add a front-facing portrait" : "\(n) photo(s) · voice: \(voiceLabel(c))").font(.caption2)
                            Spacer()
                            PhotosPicker("Add portrait", selection: $portraitItem, matching: .images).font(.caption2)
                                .simultaneousGesture(TapGesture().onEnded { portraitFor = id })
                        }
                    }
                }
            }
        }
    }

    private func locationCard(_ scene: CloneScene) -> some View {
        Card(title: "3 · Location") {
            Text("Choose a real photo of the location (\(scene.heading.isEmpty ? "this scene" : scene.heading)). Wide, sharp, landscape photos work best.").font(.caption2)
            PhotosPicker(plates[scene.heading] == nil ? "Choose location photo" : "Change location photo", selection: $plateItem, matching: .images)
            if let u = plates[scene.heading], let img = UIImage(contentsOfFile: u.path) {
                Image(uiImage: img).resizable().scaledToFill().frame(height: 120).clipped().clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private func renderCard(_ scene: CloneScene) -> some View {
        Card(title: "4 · Look & render") {
            Picker("Look", selection: $lookIndex) { ForEach(FilmLook.presets.indices, id: \.self) { Text(FilmLook.presets[$0].name).tag($0) } }
            Picker("Quality", selection: $quality) { Text("720p").tag(0); Text("1080p").tag(1) }.pickerStyle(.segmented)
            Button(busy ? "Rendering on device…" : "Render scene") { renderScene(sceneIndex) }.jarvisButton().disabled(busy || !ready(scene))
            if let p = progress { ProgressView(status, value: p) } else if !status.isEmpty { Text(status).font(.caption) }
            if let u = rendered[sceneIndex] { Button("Play scene \(sceneIndex + 1)") { playing = u }.font(.caption) }
        }
    }

    private var finalCutCard: some View {
        Card(title: "5 · Final Cut") {
            Text("\(rendered.count) of \(scenes.count) scenes rendered. The Final Cut joins them in script order with a short dissolve between scenes.").font(.caption2)
            Button("Assemble Final Cut") { assembleFinalCut() }.jarvisButton().disabled(rendered.isEmpty || busy)
        }
    }

    // MARK: logic
    private func loadScript() {
        guard scenes.isEmpty, let p = model.selectedProjectID, let src = try? model.store.primaryScreenplay(projectID: p) else { return }
        scenes = CloneCinema.scenes(fountain: src.extractedText).filter { !$0.lines.isEmpty }
        autoCast()
    }

    private func autoCast() {
        clones = CloneStore.shared.all()
        if let me = clones.first(where: { $0.consent == .isMe }), let first = scenes.first?.characters.first, cast[first] == nil { cast[first] = me.id }
    }

    private func ready(_ s: CloneScene) -> Bool {
        plates[s.heading] != nil && s.characters.allSatisfy { ch in cast[ch].flatMap { id in clones.first { $0.id == id } }.map { !CloneStore.shared.photos($0).isEmpty } ?? false }
    }

    private func voiceLabel(_ c: ActorClone) -> String {
        c.consent == .isMe && !personal.isEmpty ? "your Personal Voice" : "system TTS (not their real voice)"
    }

    private func savePlate(_ item: PhotosPickerItem?) {
        guard let item, let scene else { return }
        Task {
            guard let data = try? await item.loadTransferable(type: Data.self) else { status = "Could not load that photo."; return }
            let dir = CloneStore.docs.appendingPathComponent("CloneCinema/Locations"); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let u = dir.appendingPathComponent(UUID().uuidString + ".jpg"); try? data.write(to: u)
            plates[scene.heading] = u; plateItem = nil
        }
    }

    private func savePortrait(_ item: PhotosPickerItem?) {
        guard let item, let id = portraitFor, let c = clones.first(where: { $0.id == id }) else { return }
        Task {
            if let data = try? await item.loadTransferable(type: Data.self) {
                try? CloneStore.shared.addPhoto(c, data: data, name: "portrait-\(Int(Date().timeIntervalSince1970)).jpg")
                clones = CloneStore.shared.all(); status = "Portrait added for \(c.name)."
            }
            portraitItem = nil
        }
    }

    private func renderScene(_ index: Int) {
        guard scenes.indices.contains(index) else { return }
        let scene = scenes[index]
        guard let plateURL = plates[scene.heading] else { return }
        busy = true; progress = 0; status = "Preparing clones…"
        let look = FilmLook.presets[lookIndex], w = quality == 0 ? 1280 : 1920, h = w * 9 / 16
        let castIDs = cast, all = clones, pv = personal.first
        Task {
            do {
                // Voices on the main actor (AVSpeechSynthesizer), then the heavy render off it.
                var voices: [Int: AudioClip] = [:], speech: [Double] = []
                for (i, l) in scene.lines.enumerated() {
                    status = "Voicing line \(i + 1)/\(scene.lines.count)…"
                    let clone = castIDs[l.speaker].flatMap { id in all.first { $0.id == id } }
                    let clip = try await CinemaVoice.render(l.text, voice: clone?.consent == .isMe ? pv : nil, emotion: l.emotion)
                    voices[i] = clip; speech.append(clip.duration)
                }
                status = "Rendering scene \(index + 1) on device…"
                let url = CloneStore.docs.appendingPathComponent("CloneCinema/Scene-\(index + 1).mp4")
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let out = try await Task.detached(priority: .userInitiated) { () throws -> URL in
                    var talents: [String: CloneCinemaRenderer.Talent] = [:]
                    for ch in scene.characters {
                        guard let id = castIDs[ch], let c = all.first(where: { $0.id == id }) else { throw CloneCinemaRenderer.CinemaError.missingTalent(ch) }
                        var last: Error = CloneCinemaRenderer.CinemaError.noPerson(c.name)
                        for p in CloneStore.shared.photos(c) {
                            do { let t = try CloneCinemaRenderer.prepare(name: ch, photo: try ImageBridge.load(p)); if t.canSpeak { talents[ch] = t; break } }
                            catch { last = error }
                        }
                        if talents[ch] == nil { throw last }
                    }
                    let plan = CloneCinema.plan(scene, speech: speech)
                    return try CloneCinemaRenderer(look: look, width: w, height: h).render(plan: plan, talents: talents, plate: try ImageBridge.load(plateURL), voices: voices, to: url) { p in
                        Task { @MainActor in progress = p }
                    }
                }.value
                rendered[index] = out; playing = out; busy = false; progress = nil
                status = "Scene \(index + 1) rendered (\(w)×\(h), \(look.name)). Saved in Files › ZMF Studios › CloneCinema."
            } catch { busy = false; progress = nil; status = "Render failed: \(error.localizedDescription)" }
        }
    }

    private func assembleFinalCut() {
        busy = true; status = "Assembling Final Cut…"
        let parts = rendered.keys.sorted().compactMap { rendered[$0] }
        Task {
            do {
                let comp = AVMutableComposition()
                guard let v = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
                      let a = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CocoaError(.fileWriteUnknown) }
                var at = CMTime.zero
                for u in parts {
                    let asset = AVURLAsset(url: u), d = try await asset.load(.duration)
                    if let vt = try await asset.loadTracks(withMediaType: .video).first { try v.insertTimeRange(CMTimeRange(start: .zero, duration: d), of: vt, at: at) }
                    if let t = try await asset.loadTracks(withMediaType: .audio).first { try a.insertTimeRange(CMTimeRange(start: .zero, duration: d), of: t, at: at) }
                    at = at + d
                }
                let out = CloneStore.docs.appendingPathComponent("CloneCinema/Final-Cut.mp4")
                try? FileManager.default.removeItem(at: out)
                guard let ex = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else { throw CocoaError(.fileWriteUnknown) }
                ex.outputURL = out; ex.outputFileType = .mp4
                await ex.export()
                if let e = ex.error { throw e }
                busy = false; playing = out; status = "Final Cut assembled: \(parts.count) scenes → Files › ZMF Studios › CloneCinema › Final-Cut.mp4"
            } catch { busy = false; status = "Final Cut failed: \(error.localizedDescription)" }
        }
    }
}
