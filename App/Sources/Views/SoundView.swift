import SwiftUI
import JarvisCore

/// Mixing: track levels and mutes, music bed import, per-clip levels, and on-device
/// synthesised temp dialogue (AVSpeechSynthesizer — clearly labelled as a temp voice, not a cloned voice).
struct SoundView: View {
    @EnvironmentObject var model: AppModel
    @State private var timeline: Timeline?
    @State private var importMusic = false
    @State private var tempLine = ""
    @State private var message: String?
    private let voice = VoiceSynth()
    var pid: String { model.selectedProjectID ?? "" }

    var body: some View {
        List {
            if let message { Text(message).font(.caption).foregroundStyle(Theme.glow) }
            if let tl = timeline {
                Section("Mixer — \(tl.name)") {
                    ForEach(tl.tracks.filter { $0.kind == .audio || $0.kind == .video }) { tr in
                        VStack(alignment: .leading) {
                            HStack {
                                Text(tr.name).font(.subheadline)
                                Spacer()
                                Text(String(format: "%+.1f dB", 20 * log10(max(tr.volume, 0.0001)))).font(.caption.monospaced())
                                Button { setTrack(tr.id, tr.volume, muted: !tr.muted) } label: { Image(systemName: tr.muted ? "speaker.slash.fill" : "speaker.wave.2.fill") }
                            }
                            Slider(value: Binding(get: { tr.volume }, set: { setTrack(tr.id, $0, muted: nil) }), in: 0...2)
                        }.listRowBackground(Theme.panel)
                    }
                }
                Section("Music bed") {
                    Button("Import music from Files…") { importMusic = true }
                    Text("Use music you own or have licensed. JARVIS does not generate music in V0.1.0.").font(.caption).foregroundStyle(.secondary)
                }.listRowBackground(Theme.panel)
            } else {
                Text("No First Cut yet — mixing becomes available once the pipeline assembles it.").foregroundStyle(.secondary)
            }
            Section("Temp dialogue (on-device synthetic voice)") {
                TextField("Line to speak", text: $tempLine)
                HStack {
                    Button("Speak") { voice.speak(tempLine) }.disabled(tempLine.isEmpty)
                    Button("Render to project audio") { renderTemp() }.disabled(tempLine.isEmpty)
                }
                Text("System voice only. Voice cloning of real people is NOT IMPLEMENTED and would require a consent record.").font(.caption2).foregroundStyle(.secondary)
            }.listRowBackground(Theme.panel)
        }
        .scrollContentBackground(.hidden).background(Theme.background)
        .navigationTitle("Sound")
        .onAppear(perform: load)
        .fileImporter(isPresented: $importMusic, allowedContentTypes: [.audio]) { r in if case .success(let url) = r { addMusic(url) } }
    }

    private func load() { timeline = ((try? model.store.all(Timeline.self, projectID: pid)) ?? []).first { $0.name == "First Cut" } }

    private func setTrack(_ id: String, _ v: Double, muted: Bool?) {
        guard let tl = timeline else { return }
        let ed = TimelineEditor(tl)
        do { try ed.setTrackVolume(id, v, muted: muted); try model.store.save(ed.timeline); timeline = ed.timeline } catch { message = "\(error)" }
    }

    private func addMusic(_ url: URL) {
        Task {
            let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let a = try await AssetImport.file(url, project: pid, store: model.store, kind: .audio, tags: ["music"])
                guard let tl = timeline else { return }
                let ed = TimelineEditor(tl)
                let len = min(a.durationSeconds ?? 10, max(1, tl.duration))
                try ed.insert(Clip(assetID: a.id, sourceIn: 0, sourceOut: len, start: 0, volume: 0.6, label: "MUSIC"), to: "A2 Music")
                try model.store.save(ed.timeline); timeline = ed.timeline
                message = String(format: "Music bed added (%.1f s)", len)
            } catch { message = "Music import failed: \(error)" }
        }
    }

    private func renderTemp() {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("temp-\(UUID().uuidString).caf")
        voice.render(tempLine, to: out) { result in
            Task { @MainActor in
                switch result {
                case .failure(let e): message = "Render failed: \(e.localizedDescription)"
                case .success(let url):
                    do { let a = try await AssetImport.file(url, project: pid, store: model.store, kind: .audio, tags: ["temp-dialogue", "synthetic"], move: true)
                         message = String(format: "Temp dialogue saved (%.1f s)", a.durationSeconds ?? 0) }
                    catch { message = "\(error)" }
                }
            }
        }
    }
}
