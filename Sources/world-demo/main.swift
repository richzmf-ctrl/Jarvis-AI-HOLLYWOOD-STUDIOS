// Renders J.A.R.V.I.S.-planned 3D worlds (full-body actors, VFX, SFX, cinematic camera) to MP4 on Apple hardware.
import Foundation
import JarvisCore
import JarvisApple

let args = CommandLine.arguments
let outDir = args.firstIndex(of: "--out").map { args[$0 + 1] } ?? "world-output"
let width = Int(args.firstIndex(of: "--width").map { args[$0 + 1] } ?? "") ?? 1280
let out = URL(fileURLWithPath: outDir); try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
final class TappingSink: FrameSink {
    let inner: AVFrameSink, label: String, every: Int
    init(_ inner: AVFrameSink, label: String, every: Int) { self.inner = inner; self.label = label; self.every = every }
    func append(_ frame: RGBAImage, index: Int) throws {
        if index % every == every / 2 { DebugThumbnail.print(frame, label: "\(label)-f\(index)", maxSide: 240) }
        try inner.append(frame, index: index)
    }
    func finish(audio: AudioClip?) throws -> URL { try inner.finish(audio: audio) }
}
let prompts = [
    "Two friends run through a burning forest at night as a magic portal opens",
    "A lone hero walks down a rainy city street at night",
    "Two warriors fight on a snowy mountain at sunset",
]
var report: [[String: Any]] = []
for (k, p) in prompts.enumerated() {
    var recipe = WorldDirector.plan(prompt: p)
    recipe.duration = min(recipe.duration, 8); recipe.sanitise()
    let h = width * 9 / 16
    let t0 = Date()
    let world = WorldScene(recipe: recipe)
    let build = Date().timeIntervalSince(t0)
    let url = out.appendingPathComponent("world-\(k + 1).mp4")
    let sink = TappingSink(try AVFrameSink(url: url, width: width, height: h, fps: 24), label: "world\(k + 1)", every: 48)
    let r0 = Date()
    do {
        _ = try world.render(to: sink, width: width, height: h, fps: 24) { f in if Int(f * 100) % 25 == 0 { print("  world \(k + 1): \(Int(f * 100))%"); fflush(stdout) } }
    } catch { print("World \(k + 1) failed: \(error)"); exit(1) }
    let secs = Date().timeIntervalSince(r0)
    let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    print("World \(k + 1) '\(p)': terrain \(recipe.terrain.rawValue), \(recipe.characters.count) actors, \(recipe.effects.map(\.kind.rawValue)), built \(String(format: "%.1f", build)) s, rendered \(String(format: "%.1f", recipe.duration)) s in \(String(format: "%.1f", secs)) s, \(size / 1024) KB")
    report.append(["prompt": p, "terrain": recipe.terrain.rawValue, "actors": recipe.characters.count, "effects": recipe.effects.map(\.kind.rawValue),
                   "seconds": recipe.duration, "renderSeconds": secs, "bytes": size])
}
try JSONSerialization.data(withJSONObject: report, options: .prettyPrinted).write(to: out.appendingPathComponent("world-report.json"))
