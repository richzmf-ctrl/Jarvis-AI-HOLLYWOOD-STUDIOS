import SwiftUI
import PhotosUI
import SceneKit
import AVKit
import JarvisCore
import JarvisApple

/// Drives a WorldScene from SceneKit's render loop for the live preview.
final class WorldPlayback: NSObject, SCNSceneRendererDelegate {
    let world: WorldScene
    var start: TimeInterval?
    init(world: WorldScene) { self.world = world }
    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        if start == nil { start = time }
        world.update(time: (time - start!).truncatingRemainder(dividingBy: world.recipe.duration))
    }
}

struct WorldsView: View {
    @EnvironmentObject var model: AppModel
    @State private var prompt = "Two friends run through a burning forest at night as a magic portal opens"
    @State private var useScript = false
    @State private var sceneText = "EXT. SNOWY MOUNTAIN PASS - NIGHT\n\nNOVA and KAI walk through the blizzard.\n\nNOVA\nKeep moving.\n"
    @State private var recipe: WorldRecipe?
    @State private var baseRecipe: WorldRecipe?
    @State private var assignments: [Int: String] = [:]
    @State private var clones: [ActorClone] = []
    @State private var world: WorldScene?
    @State private var playback: WorldPlayback?
    @State private var planning = false
    @State private var status = ""
    @State private var rendering = false
    @State private var videoURL: URL?
    @State private var quality = 1
    @State private var motionItem: PhotosPickerItem?
    @State private var capture: MocapClip?
    @State private var captureStatus = ""

    var body: some View {
        ScreenScaffold(title: "3D Previs · Worlds") {
            Card(title: "Describe a scene") {
                Picker("Source", selection: $useScript) { Text("Prompt").tag(false); Text("Screenplay scene").tag(true) }.pickerStyle(.segmented)
                if useScript { TextEditor(text: $sceneText).frame(minHeight: 120).font(.system(.caption, design: .monospaced)) }
                else { TextField("What happens?", text: $prompt, axis: .vertical) }
                Button(planning ? "J.A.R.V.I.S. is planning…" : "Build world with J.A.R.V.I.S.") { plan() }.jarvisButton().disabled(planning)
                Text("Previs only: plan blocking, camera moves and VFX timing in stylised 3D. Final Cut scenes are made in Clone Cinema with your photoreal clones — 3D actors never appear there.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if let recipe, let world, let playback {
                Card(title: recipe.title) {
                    SceneView(scene: world.scene, pointOfView: world.cameraNode, options: [], delegate: playback)
                        .frame(height: 240).clipShape(RoundedRectangle(cornerRadius: 12))
                    Text("\(recipe.terrain.rawValue) · \(recipe.time.rawValue) · \(recipe.weather.rawValue) · \(recipe.characters.count) actors · \(Int(recipe.duration)) s")
                        .font(.caption)
                    Text("VFX: " + (recipe.effects.isEmpty ? "none" : recipe.effects.map(\.kind.rawValue).joined(separator: ", "))).font(.caption2)
                    Text("Action: " + recipe.actions.map { "\(recipe.characters[$0.character].name) \($0.verb.rawValue)" }.joined(separator: ", ")).font(.caption2)
                    Text("Camera: " + recipe.camera.map(\.shot.rawValue).joined(separator: " → ")).font(.caption2)
                    ForEach(recipe.notes, id: \.self) { Text($0).font(.caption2).foregroundStyle(.secondary) }
                    castSection
                    ForEach(world.scanErrors.sorted(by: { $0.key < $1.key }), id: \.key) { e in
                        Text("Clone for actor \(e.key + 1) unavailable (\(e.value)); using a 3D actor.").font(.caption2).foregroundStyle(.orange)
                    }
                    PhotosPicker("Act it out: pick a video of you (full body)", selection: $motionItem, matching: .videos).font(.caption)
                    if !captureStatus.isEmpty { Text(captureStatus).font(.caption2) }
                    Picker("Quality", selection: $quality) { Text("Draft 640p").tag(0); Text("HD 720p").tag(1); Text("Full HD 1080p").tag(2) }.pickerStyle(.segmented)
                    Button(rendering ? "Rendering…" : "Render movie (with SFX)") { render() }.jarvisButton().disabled(rendering)
                    if !status.isEmpty { Text(status).font(.caption) }
                    if let videoURL { VideoPlayer(player: AVPlayer(url: videoURL)).frame(height: 240) }
                }
            }
        }
        .onChange(of: motionItem) { _, item in
            guard let item else { return }
            captureStatus = "Reading your performance…"
            Task {
                do {
                    guard let movie = try await item.loadTransferable(type: MovieFile.self) else { captureStatus = "Could not open that video."; return }
                    let clip = try await BodyCapture.extract(video: movie.url) { p in Task { @MainActor in captureStatus = String(format: "Capturing motion %.0f%%", p * 100) } }
                    capture = clip
                    world?.mocap[0] = clip
                    captureStatus = String(format: "Captured %.1f s of full-body motion → %@ performs it", clip.duration, recipe?.characters.first?.name ?? "actor 1")
                } catch { captureStatus = "Motion capture failed: \(error)" }
            }
        }
    }

    @ViewBuilder private var castSection: some View {
        if let base = baseRecipe, !clones.isEmpty {
            Text("Cast").font(.subheadline.bold())
            ForEach(base.characters.indices, id: \.self) { i in castPicker(i, name: base.characters[i].name) }
        }
    }

    private func castPicker(_ i: Int, name: String) -> some View {
        let binding = Binding<String>(get: { assignments[i] ?? "" }, set: { assignments[i] = $0.isEmpty ? nil : $0; applyCast() })
        return Picker("\(name) played by", selection: binding) {
            Text("3D actor").tag("")
            ForEach(clones) { c in Text("\(c.name) (clone)").tag(c.id) }
        }.font(.caption)
    }

    private func plan() {
        planning = true; status = ""
        let text = useScript ? sceneText : prompt
        let script = useScript
        Task {
            var r: WorldRecipe
            if !script, let t = try? Packs.manager(model).template(for: text) {
                r = t.recipe; r.notes = ["From installed template “\(t.title)”."]
            } else if script { r = WorldDirector.plan(scene: text) }
            else { r = await WorldDirector.plan(prompt: text, cast: [], model: LocalModels.bestLanguageModel()) }
            r.sanitise()
            let lib = CloneStore.shared.all()
            await MainActor.run {
                clones = lib; baseRecipe = r; videoURL = nil
                // Default: the owner's own clone plays the lead.
                assignments = lib.first(where: { $0.consent == .isMe }).map { [0: $0.id] } ?? [:]
                applyCast()
            }
        }
    }

    private func applyCast() {
        guard var r = baseRecipe else { return }
        CloneStore.shared.cast(into: &r, assignments: assignments, relativeTo: CloneStore.docs)
        let c = capture
        planning = true
        Task.detached(priority: .userInitiated) {
            let w = WorldScene(recipe: r)
            if let c { w.mocap[0] = c }
            await MainActor.run { recipe = r; world = w; playback = WorldPlayback(world: w); planning = false }
        }
    }

    private func render() {
        guard let recipe else { return }
        rendering = true
        let w = [640, 1280, 1920][quality], h = w * 9 / 16
        Task.detached(priority: .userInitiated) {
            do {
                let renderWorld = WorldScene(recipe: recipe)   // separate scene so the live preview keeps running
                if let c = await MainActor.run(body: { capture }) { renderWorld.mocap[0] = c }
                let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("World-\(Int(Date().timeIntervalSince1970)).mp4")
                let t0 = Date()
                let out = try renderWorld.render(to: try AVFrameSink(url: url, width: w, height: h, fps: 24), width: w, height: h, fps: 24) { p in
                    Task { @MainActor in status = String(format: "Rendering %.0f%%", p * 100) }
                }
                let secs = Date().timeIntervalSince(t0)
                await MainActor.run { videoURL = out; rendering = false; status = String(format: "Rendered %.0f s at %dx%d in %.0f s · saved to Files › ZMF Studios", recipe.duration, w, h, secs) }
            } catch { await MainActor.run { rendering = false; status = "Render failed: \(error.localizedDescription)" } }
        }
    }
}

/// Imports a picked video into a temporary file so AVFoundation/Vision can read it.
struct MovieFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { SentTransferredFile($0.url) } importing: { received in
            let dst = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + received.file.pathExtension)
            try FileManager.default.copyItem(at: received.file, to: dst)
            return MovieFile(url: dst)
        }
    }
}
