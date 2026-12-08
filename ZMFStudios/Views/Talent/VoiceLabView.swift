import SwiftUI
import SwiftData
import AVFoundation
import UniformTypeIdentifiers

struct VoiceLabView: View {
    @Bindable var actor: DigitalActor
    @Environment(\.modelContext) private var context
    @State private var recorder = VoiceRecorder()
    @State private var category: VoiceCategory = .neutral
    @State private var importing = false
    @State private var status: String?
    @State private var player: AVAudioPlayer?
    @State private var performer = TableReadPerformer()
    @State private var testLine = "Lane four. Six a.m. Don't be late."
    @State private var newWord = ""
    @State private var newPron = ""

    var humanSamples: [VoiceSample] { actor.voiceSamples.filter { !$0.isSynthetic }.sorted { $0.createdAt > $1.createdAt } }

    var body: some View {
        List {
            Section {
                let rank = VoiceProfileRank.rank(for: actor.voiceSamples)
                VStack(alignment: .leading, spacing: 6) {
                    Text(rank.rawValue).font(ZMF.title(18)).foregroundStyle(ZMF.gold)
                    Text("Rank reflects sample coverage and validated quality — not a percentage of vocal identity.").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
                    let covered = Set(humanSamples.map(\.category))
                    Text("Coverage: \(covered.count)/\(VoiceCategory.allCases.count) categories · \(String(format: "%.1f", humanSamples.reduce(0) { $0 + $1.duration } / 60)) min").font(ZMF.label(12)).foregroundStyle(.white)
                    if let missing = VoiceCategory.allCases.first(where: { !covered.contains($0.rawValue) }) {
                        Text("Suggested next exercise (\(missing.rawValue)): \(missing.exercise)").font(ZMF.label(12)).foregroundStyle(ZMF.muted)
                    }
                }
            }
            let voiceDecision = ConsentGuard.check(actor, for: .voice)
            if !voiceDecision.allowed {
                Section { Label(voiceDecision.reason, systemImage: "hand.raised.fill").foregroundStyle(ZMF.danger) }
            }
            Section("Record") {
                Picker("Category", selection: $category) { ForEach(VoiceCategory.allCases) { Text($0.rawValue).tag($0) } }
                Text(category.exercise).font(ZMF.label(12)).foregroundStyle(ZMF.muted)
                HStack {
                    Button { toggleRecord() } label: {
                        Label(recorder.isRecording ? "Stop" : "Record", systemImage: recorder.isRecording ? "stop.circle.fill" : "record.circle")
                            .foregroundStyle(recorder.isRecording ? ZMF.danger : ZMF.gold)
                    }
                    .disabled(!voiceDecision.allowed && actor.isRealPersonLikeness)
                    Spacer()
                    XPBar(fraction: Double(recorder.level), height: 8).frame(width: 140)
                }
                Button { importing = true } label: { Label("Import authorised recording", systemImage: "square.and.arrow.down") }
                if let status { Text(status).font(ZMF.label(12)).foregroundStyle(ZMF.muted) }
            }
            Section("Samples (authorised human recordings)") {
                if humanSamples.isEmpty { Text("No samples yet.").foregroundStyle(ZMF.muted) }
                ForEach(humanSamples) { s in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(s.category).foregroundStyle(.white)
                            Spacer()
                            StatusPill(text: "Q \(Int(s.qualityScore * 100))", color: s.qualityScore > 0.6 ? ZMF.success : ZMF.warning)
                            Button { play(s.fileName) } label: { Image(systemName: "play.circle") }.foregroundStyle(ZMF.gold).buttonStyle(.plain)
                        }
                        Text(String(format: "%.1f s · level %.0f dBFS · noise floor %.0f dBFS · clipping %.2f%%", s.duration, s.rmsDB, s.noiseFloorDB, s.clippingRatio * 100))
                            .font(ZMF.label(10)).foregroundStyle(ZMF.muted)
                        if !s.transcript.isEmpty { Text("“\(s.transcript)”").font(ZMF.label(11)).foregroundStyle(.white.opacity(0.8)) }
                        HStack(spacing: 14) {
                            Button("Transcribe (on-device)") { transcribe(s) }
                            Button("Clean & trim") { clean(s) }
                        }
                        .font(ZMF.label(11)).foregroundStyle(ZMF.gold).buttonStyle(.borderless)
                    }
                }
                .onDelete { idx in idx.map { humanSamples[$0] }.forEach { MediaStore.delete($0.fileName); context.delete($0) } }
            }
            Section("Performance voice (offline synthesis)") {
                Picker("System voice", selection: Binding(get: { actor.systemVoiceIdentifier ?? "" }, set: { actor.systemVoiceIdentifier = $0.isEmpty ? nil : $0 })) {
                    Text("Default").tag("")
                    ForEach(TableReadPerformer.voices(), id: \.identifier) { v in
                        Text("\(v.name) (\(v.language))\(v.quality == .premium ? " ★★" : v.quality == .enhanced ? " ★" : "")").tag(v.identifier)
                    }
                }
                HStack { Text("Rate"); Slider(value: $actor.speechRate, in: 0.3...0.65) }
                HStack { Text("Pitch"); Slider(value: $actor.speechPitch, in: 0.7...1.4) }
                TextField("Pronunciation test line", text: $testLine)
                Button("Speak test line") { performer.perform(script: "\n\nACTOR\n\(testLine)\n", cast: ["ACTOR": actor]) }
                    .disabled(!voiceDecision.allowed)
                Text("System voices are synthetic and generic; they are not a clone of the actor. Reference-conditioned voice cloning is not available in V0.1.0.").font(ZMF.label(11)).foregroundStyle(ZMF.muted)
            }
            Section("Pronunciation dictionary") {
                ForEach(actor.pronunciationDictionary.keys.sorted(), id: \.self) { k in LabeledValue(label: k, value: actor.pronunciationDictionary[k] ?? "") }
                HStack {
                    TextField("Word", text: $newWord)
                    TextField("Say as", text: $newPron)
                    Button("Add") { var d = actor.pronunciationDictionary; d[newWord] = newPron; actor.pronunciationDictionary = d; newWord = ""; newPron = "" }
                        .disabled(newWord.isEmpty || newPron.isEmpty)
                }
            }
        }
        .zmfScreen()
        .navigationTitle("Voice Laboratory")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { r in
            guard case .success(let url) = r, let rel = try? MediaStore.importFile(from: url, into: MediaStore.audio) else { return }
            addSample(rel)
        }
    }

    private func toggleRecord() {
        if recorder.isRecording {
            if let url = recorder.stop() { addSample(MediaStore.relative(url)) }
        } else {
            AVAudioApplication.requestRecordPermission { ok in
                Task { @MainActor in
                    if ok { do { try recorder.start() } catch { status = error.localizedDescription } }
                    else { status = "Microphone permission denied." }
                }
            }
        }
    }

    private func addSample(_ rel: String) {
        let s = VoiceSample(category: category, fileName: rel)
        if let url = MediaStore.url(rel), let m = VoiceAnalyzer.analyze(url: url) {
            s.duration = m.duration; s.rmsDB = m.rmsDB; s.peakDB = m.peakDB; s.noiseFloorDB = m.noiseFloorDB; s.clippingRatio = m.clipping; s.qualityScore = m.score
            status = m.score < 0.5 ? "Saved. Quality is low — record closer to the mic in a quieter room." : "Saved. Good quality sample."
        }
        s.actor = actor
        context.insert(s)
        try? context.save()
    }

    private func play(_ rel: String) {
        guard let url = MediaStore.url(rel) else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        player = try? AVAudioPlayer(contentsOf: url)
        player?.play()
    }

    private func transcribe(_ s: VoiceSample) {
        Task {
            guard await OnDeviceTranscriber.requestAuthorization(), let url = MediaStore.url(s.fileName) else { status = "Speech recognition not authorised."; return }
            do { s.transcript = try await OnDeviceTranscriber.transcribe(url: url) } catch { status = error.localizedDescription }
        }
    }

    private func clean(_ s: VoiceSample) {
        guard let url = MediaStore.url(s.fileName) else { return }
        do {
            let out = try VoiceAnalyzer.cleanAndTrim(url: url)
            let n = VoiceSample(category: VoiceCategory(rawValue: s.category) ?? .neutral, fileName: MediaStore.relative(out))
            if let m = VoiceAnalyzer.analyze(url: out) { n.duration = m.duration; n.rmsDB = m.rmsDB; n.peakDB = m.peakDB; n.noiseFloorDB = m.noiseFloorDB; n.clippingRatio = m.clipping; n.qualityScore = m.score }
            n.transcript = s.transcript
            n.actor = actor
            context.insert(n)
            status = "Cleaned copy saved (original kept)."
        } catch { status = error.localizedDescription }
    }
}
