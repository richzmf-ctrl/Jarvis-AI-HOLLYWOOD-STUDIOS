import SwiftUI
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
    @State private var world: WorldScene?
    @State private var playback: WorldPlayback?
    @State private var planning = false
    @State private var status = ""
    @State private var rendering = false
    @State private var videoURL: URL?
    @State private var quality = 1

    var body: some View {
        ScreenScaffold(title: "Worlds · 3D Scenes") {
            Card(title: "Describe a scene") {
                Picker("Source", selection: $useScript) { Text("Prompt").tag(false); Text("Screenplay scene").tag(true) }.pickerStyle(.segmented)
                if useScript { TextEditor(text: $sceneText).frame(minHeight: 120).font(.system(.caption, design: .monospaced)) }
                else { TextField("What happens?", text: $prompt, axis: .vertical) }
                Button(planning ? "J.A.R.V.I.S. is planning…" : "Build world with J.A.R.V.I.S.") { plan() }.jarvisButton().disabled(planning)
                Text("3D worlds are rendered on this iPhone with full-body actors, particle VFX and procedural sound. Look: stylised game-engine 3D, not photoreal.")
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
                    Picker("Quality", selection: $quality) { Text("Draft 640p").tag(0); Text("HD 720p").tag(1); Text("Full HD 1080p").tag(2) }.pickerStyle(.segmented)
                    Button(rendering ? "Rendering…" : "Render movie (with SFX)") { render() }.jarvisButton().disabled(rendering)
                    if !status.isEmpty { Text(status).font(.caption) }
                    if let videoURL { VideoPlayer(player: AVPlayer(url: videoURL)).frame(height: 240) }
                }
            }
        }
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
            let w = WorldScene(recipe: r)
            await MainActor.run { recipe = r; world = w; playback = WorldPlayback(world: w); planning = false; videoURL = nil }
        }
    }

    private func render() {
        guard let recipe else { return }
        rendering = true
        let w = [640, 1280, 1920][quality], h = w * 9 / 16
        Task.detached(priority: .userInitiated) {
            do {
                let renderWorld = WorldScene(recipe: recipe)   // separate scene so the live preview keeps running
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
