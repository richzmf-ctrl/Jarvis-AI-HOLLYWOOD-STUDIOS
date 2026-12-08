import SwiftUI
import PhotosUI
import ImageIO
import AVKit
import CoreML
import JarvisCore
import JarvisApple

/// Photoreal AI actors: original people generated on device, or a consenting person's own photo, performing lines
/// with lip-sync. Head-and-shoulders dialogue coverage — ideal for shot/reverse-shot against footage you film.
struct PhotorealActorsView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var installer = ImageModelInstaller()
    @State private var selectedModel = ImageModelEntry.catalog[0]
    @State private var authorised = false

    @State private var name = "Nova Reyes"
    @State private var age = "25-year-old"
    @State private var gender = "woman"
    @State private var look = "dark hair slicked back into a low ponytail, winged eyeliner, small gold earrings"
    @State private var wardrobe = "black embroidered lace evening dress"
    @State private var setting = "wood-panelled reception hall"
    @State private var seed = 1001
    @State private var steps = 20

    @State private var portrait: CGImage?
    @State private var landmarks: FaceLandmarks?
    @State private var genStatus = ""
    @State private var generating = false

    @State private var photoItem: PhotosPickerItem?
    @State private var consentConfirmed = false

    @State private var line = "I didn't think you would actually come tonight."
    @State private var emotion: Emotion = .tender
    @State private var videoURL: URL?
    @State private var performStatus = ""

    var body: some View {
        ScreenScaffold(title: "AI Actors · Photoreal") {
            Card(title: "1 · Image model (Model Center)") {
                Picker("Model", selection: $selectedModel) { ForEach(ImageModelEntry.catalog) { Text($0.title).tag($0) } }
                Text(String(format: "~%.1f GB · %@ · %@", selectedModel.approxGB, selectedModel.license, selectedModel.memoryNote)).font(.caption).foregroundStyle(.secondary)
                if installer.isInstalled(selectedModel) {
                    Label("Installed on this iPhone", systemImage: "checkmark.seal.fill").foregroundStyle(Theme.glow)
                } else {
                    Toggle("Allow a one-time download from huggingface.co", isOn: $authorised)
                    Button(installer.busy ? "Downloading…" : "Download & verify") {
                        model.gate.authoriseDownload(host: "huggingface.co")
                        Task { await installer.install(selectedModel, gate: model.gate); model.gate.revokeDownloads() }
                    }.jarvisButton().disabled(!authorised || installer.busy)
                    if installer.busy { ProgressView(value: installer.progress); Button("Cancel") { installer.cancel() } }
                }
                if !installer.status.isEmpty { Text(installer.status).font(.caption2) }
            }
            Card(title: "2 · Cast an original actor") {
                TextField("Character name", text: $name)
                TextField("Age", text: $age); TextField("Gender", text: $gender)
                TextField("Look (hair, eyes, makeup, features)", text: $look, axis: .vertical)
                TextField("Wardrobe", text: $wardrobe); TextField("Setting", text: $setting)
                Stepper("Seed \(seed)", value: $seed); Stepper("Steps \(steps)", value: $steps, in: 10...40)
                Button(generating ? "Generating on device…" : "Generate photoreal portrait") { generate() }
                    .jarvisButton().disabled(generating || !installer.isInstalled(selectedModel))
                Text("Actors are original synthetic people. Prompts asking to resemble a real or famous person are refused.").font(.caption2).foregroundStyle(.secondary)
                if !genStatus.isEmpty { Text(genStatus).font(.caption) }
            }
            Card(title: "Or · Use a consenting person's photo") {
                Toggle("I am this person, or I have their written consent to create a digital double", isOn: $consentConfirmed)
                PhotosPicker("Choose front-facing photo", selection: $photoItem, matching: .images).disabled(!consentConfirmed)
            }
            if let portrait {
                Card(title: "3 · Perform a line") {
                    Image(decorative: portrait, scale: 1).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 12))
                    Text(landmarks == nil ? "No face found — try another seed or photo." : "Face found · ready to perform").font(.caption)
                    TextField("Dialogue", text: $line, axis: .vertical)
                    Picker("Emotion", selection: $emotion) { ForEach(Emotion.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) } }
                    Button("Perform (lip-synced video)") { perform() }.jarvisButton().disabled(landmarks == nil)
                    Text("Voice: on-device system text-to-speech — not a voice clone.").font(.caption2).foregroundStyle(.secondary)
                    if !performStatus.isEmpty { Text(performStatus).font(.caption) }
                    if let videoURL { VideoPlayer(player: AVPlayer(url: videoURL)).frame(height: 360) }
                }
            }
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let src = CGImageSourceCreateWithData(data as CFData, nil),
                   let cg = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldAllowFloat: false] as CFDictionary) {
                    let scaled = ImageBridge.cgImage(ImageBridge.rgba(cg, maxSide: 1024))
                    portrait = scaled; landmarks = try? FaceLandmarkDetector.detect(scaled)
                    genStatus = landmarks == nil ? "No face detected in that photo." : "Photo loaded (consent confirmed)."
                }
            }
        }
    }

    private func generate() {
        let (prompt, negative) = PortraitPrompt.make(age: age, gender: gender, look: look, wardrobe: wardrobe, setting: setting)
        if let refusal = LikenessGuard.check(prompt) { genStatus = refusal; return }
        generating = true; genStatus = "Loading model…"
        let res = selectedModel.resourceDir, seedValue = UInt32(seed), stepCount = steps
        Task.detached(priority: .userInitiated) {
            do {
                let t0 = Date()
                let gen = try PortraitGenerator(resources: res, computeUnits: .cpuAndNeuralEngine, reduceMemory: true)
                let img = try gen.generate(prompt: prompt, negative: negative, seed: seedValue, steps: stepCount) { s, n in
                    Task { @MainActor in genStatus = "Step \(s)/\(n)" }; return true
                }
                let lm = try? FaceLandmarkDetector.detect(img)
                let secs = Date().timeIntervalSince(t0)
                await MainActor.run {
                    portrait = img; landmarks = lm; generating = false
                    genStatus = String(format: "Generated in %.0f s on device%@", secs, lm == nil ? " · no face found, try another seed" : "")
                }
            } catch { await MainActor.run { generating = false; genStatus = "Generation failed: \(error.localizedDescription)" } }
        }
    }

    private func perform() {
        guard let portrait, let landmarks else { return }
        performStatus = "Voicing line…"
        let dir = FileManager.default.temporaryDirectory
        let caf = dir.appendingPathComponent("line-\(UUID().uuidString).caf")
        let text = line, emo = emotion, actorName = name
        let pr = VoiceDirection.prosody(emotion: emo, delivery: .normal)
        VoiceSynth.shared.render(text, to: caf, pitch: Float(pr.pitch)) { result in
            Task.detached(priority: .userInitiated) {
                do {
                    let audio = try AudioClipLoader.load(try result.get())
                    let rgba = ImageBridge.rgba(portrait, maxSide: 1024)
                    let scale = Double(rgba.width) / Double(portrait.width)
                    let lm = scaleLandmarks(landmarks, scale)
                    let w = rgba.width & ~1, h = rgba.height & ~1
                    let out = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                        .appendingPathComponent("\(actorName.replacingOccurrences(of: " ", with: "-"))-\(Int(Date().timeIntervalSince1970)).mp4")
                    let sink = try AVFrameSink(url: out, width: w, height: h, fps: 24)
                    let t0 = Date()
                    let url = try PhotorealPerformer(portrait: rgba, landmarks: lm).render(text: text, audio: audio, fps: 24, emotion: emo, sink: sink) { p in
                        Task { @MainActor in performStatus = String(format: "Rendering %.0f%%", p * 100) }
                    }
                    let secs = Date().timeIntervalSince(t0)
                    await MainActor.run { videoURL = url; performStatus = String(format: "Rendered %.1f s of dialogue in %.0f s · saved to Files › ZMF Studios", audio.duration, secs) }
                } catch { await MainActor.run { performStatus = "Render failed: \(error.localizedDescription)" } }
            }
        }
    }
}

func scaleLandmarks(_ l: FaceLandmarks, _ k: Double) -> FaceLandmarks {
    func s(_ p: [Point2]) -> [Point2] { p.map { Point2($0.x * k, $0.y * k) } }
    return FaceLandmarks(faceBox: l.faceBox.map { $0 * k }, outerLips: s(l.outerLips), innerLips: s(l.innerLips), leftEye: s(l.leftEye), rightEye: s(l.rightEye),
                         faceContour: s(l.faceContour), noseTip: l.noseTip.map { Point2($0.x * k, $0.y * k) })
}
