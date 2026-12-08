import SwiftUI
import SwiftData
import PhotosUI
import AVFoundation

/// Wrapper so a file URL can drive `.fullScreenCover(item:)`.
struct PlayableURL: Identifiable {
    let url: URL
    var id: String { url.path }
}

/// Plays short procedural sound effects for auditioning.
@MainActor
final class SFXAuditioner {
    static let shared = SFXAuditioner()
    private var player: AVAudioPlayer?
    func play(_ effect: SoundEffects.Effect) {
        let url = MediaStore.newURL(in: MediaStore.temp, ext: "m4a")
        do {
            try SoundEffects.render(effect, to: url)
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            player = try AVAudioPlayer(contentsOf: url)
            player?.play()
        } catch {}
    }
    func play(_ cue: SFXCue) {
        guard let c = cue.custom else { play(cue.effect); return }
        let url = MediaStore.newURL(in: MediaStore.temp, ext: "m4a")
        do {
            try SoundEffects.render(custom: c, to: url)
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            player = try AVAudioPlayer(contentsOf: url)
            player?.play()
        } catch {}
    }
}

/// Toggle chips for VFX effects.
struct VFXChips: View {
    @Binding var selection: [VFXEffect]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 8)], spacing: 8) {
            ForEach(VFXEffect.allCases) { e in
                let on = selection.contains(e)
                Button {
                    if on { selection.removeAll { $0 == e } } else { selection.append(e) }
                } label: {
                    Label(e.rawValue, systemImage: e.systemImage)
                        .font(ZMF.label(11)).lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity).padding(.vertical, 7)
                        .foregroundStyle(on ? Color.black : ZMF.gold)
                        .background(on ? ZMF.gold : ZMF.gold.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Film one shot

struct FilmShotSheet: View {
    let shot: Shot
    let production: Production
    @Environment(\.modelContext) private var context
    @Environment(JarvisDirector.self) private var jarvis
    @Environment(\.dismiss) private var dismiss
    @State private var options: FilmingOptions
    @State private var ambienceChoice = "Automatic"
    @State private var busy = false
    @State private var progress = 0.0
    @State private var stage = ""
    @State private var result: FilmingResult?
    @State private var failure: String?
    @State private var playing: PlayableURL?
    @State private var newCue: SoundEffects.Effect = .whoosh
    @State private var newCueAt = 0.5

    init(shot: Shot, production: Production) {
        self.shot = shot
        self.production = production
        _options = State(initialValue: FilmingOptions.designed(for: shot))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Cast in \(shot.code)") {
                    let cast = VirtualProductionStudio.cast(of: shot, in: production)
                    if cast.isEmpty { Text("No characters in this shot — the set is filmed on its own (establishing / insert).").font(ZMF.label(12)).foregroundStyle(ZMF.muted) }
                    ForEach(cast.indices, id: \.self) { i in
                        let c = cast[i]
                        HStack {
                            StoredImage(file: c.actor.headshotFile, placeholder: "person.crop.square").frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 8))
                            Text(c.name).foregroundStyle(.white)
                            Spacer()
                            let ok = ConsentGuard.check(c.actor, for: .likeness)
                            StatusPill(text: ok.allowed ? "Cleared" : "Blocked", color: ok.allowed ? ZMF.success : ZMF.danger)
                        }
                    }
                    ForEach(VirtualProductionStudio.blockers(for: shot, in: production), id: \.self) { Text($0).font(ZMF.label(11)).foregroundStyle(ZMF.danger) }
                    if !shot.dialogue.isEmpty { Text("“\(shot.dialogue)”").font(ZMF.label(12)).foregroundStyle(ZMF.muted) }
                }
                Section("Set") {
                    Picker("Backdrop", selection: $options.backdrop) { ForEach(BackdropSource.allCases) { Text($0.rawValue).tag($0) } }
                    if options.backdrop == .cgi || options.backdrop == .auto {
                        Picker("CGI set", selection: Binding(get: { options.cgiSet ?? .livingRoom }, set: { options.cgiSet = $0 })) {
                            ForEach(CGISet.allCases) { Text($0.rawValue).tag($0) }
                        }
                    }
                    Text(options.backdrop == .auto ? "Automatic: a generated location plate when the image model is present (shared by every shot of the scene for continuity), otherwise the 3D CGI set." : "")
                        .font(ZMF.label(10)).foregroundStyle(ZMF.muted)
                }
                Section("Camera & look") {
                    Picker("Move", selection: Binding(get: { options.move ?? CameraMove.suggested(for: shot.type) }, set: { options.move = $0 })) {
                        ForEach(CameraMove.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Grade", selection: $options.grade) { ForEach(ColorGrade.presets, id: \.self) { Text($0.name).tag($0) } }
                    Picker("Resolution", selection: $options.outputHeight) { Text("720p").tag(720); Text("1080p").tag(1080) }.pickerStyle(.segmented)
                }
                Section("Visual effects") {
                    VFXChips(selection: $options.effects)
                    ForEach(options.customVFX, id: \.self) { v in
                        Label("\(v.name) — designed by J.A.R.V.I.S. (\(v.count) \(v.shape)s, \(v.direction))", systemImage: "sparkles")
                            .font(ZMF.label(12)).foregroundStyle(ZMF.gold)
                    }
                    .onDelete { options.customVFX.remove(atOffsets: $0) }
                }
                Section("Sound") {
                    Picker("Dialogue", selection: $options.voice) { ForEach(DialogueVoice.allCases) { Text($0.rawValue).tag($0) } }
                    Picker("Ambience", selection: $ambienceChoice) {
                        Text("Automatic").tag("Automatic")
                        Text("None").tag("None")
                        ForEach(ProceduralAudio.Preset.allCases) { Text($0.rawValue).tag($0.rawValue) }
                    }
                    .onChange(of: ambienceChoice) { _, v in
                        options.autoAmbience = v == "Automatic"
                        options.ambience = ProceduralAudio.Preset(rawValue: v)
                    }
                    ForEach(options.sfx) { cue in
                        HStack {
                            Text(cue.label).foregroundStyle(.white)
                            Spacer()
                            Text(String(format: "at %.1f s", cue.at)).font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                            Button { SFXAuditioner.shared.play(cue) } label: { Image(systemName: "speaker.wave.2") }.buttonStyle(.borderless)
                        }
                    }
                    .onDelete { options.sfx.remove(atOffsets: $0) }
                    HStack {
                        Picker("SFX", selection: $newCue) { ForEach(SoundEffects.Effect.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden()
                        Stepper(String(format: "%.1f s", newCueAt), value: $newCueAt, in: 0...19, step: 0.5)
                    }
                    Button("Add sound effect") { options.sfx.append(SFXCue(effect: newCue, at: newCueAt)) }
                }
                Section {
                    Button(busy ? "Filming…" : "Film \(shot.code)") { film() }
                        .buttonStyle(GoldButtonStyle()).disabled(busy || !VirtualProductionStudio.blockers(for: shot, in: production).isEmpty)
                    if busy {
                        ProgressView(value: progress).tint(ZMF.gold)
                        Text(stage).font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                    }
                    if let failure { Text(failure).font(ZMF.label(12)).foregroundStyle(ZMF.danger) }
                    if let r = result {
                        Button { playing = PlayableURL(url: r.url) } label: { Label(String(format: "Play take %d (%.1f s)", r.take.number, r.seconds), systemImage: "play.rectangle.fill") }
                        ForEach(r.notes, id: \.self) { Text($0).font(ZMF.label(10)).foregroundStyle(ZMF.muted) }
                    }
                } footer: {
                    Text("Virtual production renders your cast from their approved references onto a generated or CGI set, with a moving camera, breathing, dialogue-driven mouth movement, VFX, ambience and SFX. It is real video, labelled “Virtual Production Render” — not photoreal generated footage, and never counted as live action.")
                }
            }
            .zmfScreen()
            .navigationTitle("Virtual Production").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .fullScreenCover(item: $playing) { p in
                FullScreenPlayer(url: p.url).overlay(alignment: .topTrailing) { Button { playing = nil } label: { Image(systemName: "xmark.circle.fill").font(.title) }.padding() }
            }
        }
    }

    private func film() {
        busy = true; failure = nil; result = nil; progress = 0
        let o = options
        Task {
            do {
                result = try await VirtualProductionStudio.film(shot: shot, production: production, options: o, jarvis: jarvis, context: context) { f, s in
                    Task { @MainActor in progress = f; stage = s }
                }
                Haptics.success()
            } catch {
                failure = error.localizedDescription
            }
            busy = false
        }
    }
}

// MARK: - VFX pass on real footage

struct FootageVFXSheet: View {
    let take: Take
    let shot: Shot
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var effects: [VFXEffect] = []
    @State private var key: FootageVFX.KeyMode = .none
    @State private var speed = 1.0
    @State private var gradeIndex = 0
    @State private var bgItem: PhotosPickerItem?
    @State private var background: UIImage?
    @State private var busy = false
    @State private var status: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Take \(take.number) · \(take.kind.rawValue)") {
                    VideoThumbnail(file: take.mediaFile).frame(height: 160).clipShape(RoundedRectangle(cornerRadius: 10))
                }
                Section("Visual effects") { VFXChips(selection: $effects) }
                Section("Background") {
                    Picker("Key", selection: $key) { ForEach(FootageVFX.KeyMode.allCases) { Text($0.rawValue).tag($0) } }
                    if key != .none {
                        PhotosPicker(selection: $bgItem, matching: .images) { Label(background == nil ? "Choose background image" : "Background chosen ✓", systemImage: "photo") }
                        if shot.storyboardFile != nil { Button("Use the storyboard frame") { background = MediaStore.image(shot.storyboardFile) } }
                    }
                }
                Section("Speed & grade") {
                    VStack(alignment: .leading) {
                        Text(speed < 0.99 ? String(format: "Slow motion %.0f%%", speed * 100) : (speed > 1.01 ? String(format: "Speed-up %.1f×", speed) : "Normal speed"))
                        Slider(value: $speed, in: 0.25...2, step: 0.25)
                    }
                    Picker("Grade", selection: $gradeIndex) {
                        Text("None").tag(0)
                        ForEach(Array(ColorGrade.presets.enumerated()), id: \.offset) { i, g in Text(g.name).tag(i + 1) }
                    }
                }
                Section {
                    Button(busy ? "Rendering…" : "Render VFX take") { process() }.buttonStyle(GoldButtonStyle()).disabled(busy || (effects.isEmpty && key == .none && speed == 1 && gradeIndex == 0))
                    if busy { ProgressView().tint(ZMF.gold) }
                    if let status { Text(status).font(ZMF.label(12)).foregroundStyle(ZMF.muted) }
                } footer: {
                    Text("A new take is rendered; the original footage is never modified. Effects on real footage keep it a transformed live-action take.")
                }
            }
            .zmfScreen()
            .navigationTitle("VFX").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .onChange(of: bgItem) { _, item in
                guard let item else { return }
                Task { if let d = try? await item.loadTransferable(type: Data.self) { background = UIImage(data: d) } }
            }
        }
    }

    private func process() {
        guard let url = MediaStore.url(take.mediaFile) else { return }
        busy = true; status = nil
        let fx = effects, k = key, sp = speed, bg = background
        let grade = gradeIndex == 0 ? nil : ColorGrade.presets[gradeIndex - 1]
        Task {
            do {
                let out = try await FootageVFX.process(source: url, effects: fx, key: k, background: bg, speed: sp, grade: grade)
                let kind: TakeMediaKind = take.kind == .virtualProduction ? .virtualProduction : (take.kind.isLiveAction ? .transformedFootage : take.kind)
                let t = Take(number: (shot.takes.map(\.number).max() ?? 0) + 1, mediaFile: MediaStore.relative(out), kind: kind)
                t.shot = shot
                let dur = (try? await AVURLAsset(url: out).load(.duration).seconds) ?? 0
                t.outPoint = dur
                var parts = fx.map(\.rawValue)
                if k != .none { parts.append(k.rawValue) }
                if sp != 1 { parts.append(String(format: "speed %.2f×", sp)) }
                if let grade { parts.append("grade: \(grade.name)") }
                t.directorNote = "VFX pass on take \(take.number): " + parts.joined(separator: ", ")
                context.insert(t)
                try? context.save()
                status = "Rendered take \(t.number)."
                Haptics.success()
            } catch { status = error.localizedDescription }
            busy = false
        }
    }
}

// MARK: - VFX & CGI studio (department)

struct VFXStudioView: View {
    @State private var set: CGISet = .swimmingPool
    @State private var effect: VFXEffect?
    @State private var preview: UIImage?
    @State private var busy = false

    var body: some View {
        List {
            Section {
                Text("Film scenes with your cast: open a production › Scenes & Shots › a shot › “Film this shot”, or film a whole scene at once. Every render is real video, labelled as a virtual-production render.")
                    .font(ZMF.label(12)).foregroundStyle(ZMF.muted)
            }
            Section("CGI set preview (SceneKit, rendered on this iPhone's GPU)") {
                Picker("Set", selection: $set) { ForEach(CGISet.allCases) { Text($0.rawValue).tag($0) } }
                Picker("Effect", selection: $effect) {
                    Text("None").tag(VFXEffect?.none)
                    ForEach(VFXEffect.allCases) { Text($0.rawValue).tag(VFXEffect?.some($0)) }
                }
                Button(busy ? "Rendering…" : "Render preview frame") { render() }.disabled(busy || !CGISetBuilder.isAvailable)
                if !CGISetBuilder.isAvailable { Text("Metal is not available here, so CGI cannot render.").font(ZMF.label(11)).foregroundStyle(ZMF.warning) }
                if let preview { Image(uiImage: preview).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 10)) }
            }
            Section("Sound effects (synthesised on-device — tap to audition)") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130))], spacing: 8) {
                    ForEach(SoundEffects.Effect.allCases) { e in
                        Button(e.rawValue) { SFXAuditioner.shared.play(e) }.buttonStyle(.bordered).tint(ZMF.gold).font(ZMF.label(11))
                    }
                }
            }
            Section("What this is — and isn't") {
                Label("Real H.264 renders: performers from approved references, 2.5D camera, breathing, mouth movement driven by dialogue loudness", systemImage: "checkmark.circle").foregroundStyle(ZMF.success)
                Label("CGI sets, particles, VFX, grading, SFX and ambience — all on-device, free, no network", systemImage: "checkmark.circle").foregroundStyle(ZMF.success)
                Label("Not photoreal generated video: performers do not walk, swim or act full-body; that needs real footage", systemImage: "xmark.circle").foregroundStyle(ZMF.warning)
                Label("Renders are never counted as live-action footage in cuts, reports or ZMF+", systemImage: "lock.shield").foregroundStyle(ZMF.success)
            }
            .font(ZMF.label(11))
        }
        .zmfScreen().navigationTitle("VFX & CGI Studio")
    }

    private func render() {
        busy = true
        let s = set, fx = effect
        Task {
            let size = CGSize(width: 960, height: 540)
            let img: UIImage? = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                let scene = CGISetBuilder.build(s, seed: 42)
                guard let r = CGISetBuilder.FrameRenderer(scene: scene) else { return nil }
                CGISetBuilder.placeCamera(in: scene, move: .still, type: .wide, p: 0.5, t: 1, seed: 42)
                guard let cg = r.frame(at: 1.0, size: size) else { return nil }
                var ci = CIImage(cgImage: cg)
                if let fx { ci = VFXLibrary.apply([fx], to: ci, t: 1.0, duration: 4, seed: 42) }
                guard let out = CIContext().createCGImage(ci, from: CGRect(origin: .zero, size: size)) else { return nil }
                return UIImage(cgImage: out)
            }.value
            preview = img
            busy = false
        }
    }
}
