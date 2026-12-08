// Clone Cinema CI test: two public-domain painted sitters (imaginary people) perform an original scene in a
// public-domain location photo — photoreal 2.5D performance, segmentation, colour match, DOF, film look.
import Foundation
import CoreImage
import CoreGraphics
import JarvisCore
import JarvisApple

let args = CommandLine.arguments
func arg(_ k: String) -> String? { args.firstIndex(of: k).map { args[$0 + 1] } }
let pd = URL(fileURLWithPath: arg("--images") ?? "pd"), out = URL(fileURLWithPath: arg("--out") ?? "cinema-output")
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let width = Int(arg("--width") ?? "") ?? 1920, height = width * 9 / 16

func images(_ sub: String) -> [URL] {
    ((try? FileManager.default.contentsOfDirectory(at: pd.appendingPathComponent(sub), includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "jpg" }.sorted { $0.path < $1.path }
}
var chosen: [URL] = []
for u in images("actors") where chosen.count < 2 {
    do {
        let t = try CloneCinemaRenderer.prepare(name: "test", photo: try ImageBridge.load(u))
        print("\(u.lastPathComponent): person found, face \(t.canSpeak ? "detected" : "NOT detected")")
        if t.canSpeak { chosen.append(u) }
    } catch { print("\(u.lastPathComponent): \(error)") }
}
guard chosen.count == 2, let plateURL = images("plates").first else { print("Not enough usable test images"); exit(1) }
let plate = try ImageBridge.load(plateURL)

let fountain = """
INT. GRAND HALL - EVENING

ELENA
(softly)
I didn't think you would come tonight.

MARA
Neither did I. But some promises are worth keeping, even when everything else in this house has changed around us.

ELENA
Then stay.
"""
let scene = CloneCinema.scenes(fountain: fountain)[0]
let voicesByName = ["ELENA": "Samantha", "MARA": "Karen"]
var cast: [String: CloneCinemaRenderer.Talent] = [:]
cast["ELENA"] = try CloneCinemaRenderer.prepare(name: "ELENA", photo: try ImageBridge.load(chosen[0]))
cast["MARA"] = try CloneCinemaRenderer.prepare(name: "MARA", photo: try ImageBridge.load(chosen[1]))

var voices: [Int: AudioClip] = [:], speech: [Double] = []
for (i, l) in scene.lines.enumerated() {
    let wav = out.appendingPathComponent("line\(i).wav")
    let say = Process(); say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    say.arguments = ["-v", voicesByName[l.speaker] ?? "Samantha", "-o", wav.path, "--file-format=WAVE", "--data-format=LEI16@48000", l.text]
    try say.run(); say.waitUntilExit()
    if say.terminationStatus != 0 { let s2 = Process(); s2.executableURL = say.executableURL; s2.arguments = ["-o", wav.path, "--file-format=WAVE", "--data-format=LEI16@48000", l.text]; try s2.run(); s2.waitUntilExit() }
    let clip = try AudioClip.wav(Data(contentsOf: wav)); voices[i] = clip; speech.append(clip.duration)
}
let plan = CloneCinema.plan(scene, speech: speech)
print("Plan: \(plan.shots.map { "\($0.kind.rawValue)[\($0.subjects.joined(separator: "+"))] \(String(format: "%.1f", $0.duration))s" }.joined(separator: " | ")), total \(String(format: "%.1f", plan.duration)) s")

var report: [[String: Any]] = []
for look in [FilmLook.prestigeDrama] {
    let r = CloneCinemaRenderer(look: look, width: width, height: height)
    let url = out.appendingPathComponent("clone-cinema-\(look.name.replacingOccurrences(of: " ", with: "-")).mp4")
    let t0 = Date()
    let ctx = CIContext()
    _ = try r.render(plan: plan, talents: cast, plate: plate, voices: voices, to: url, tap: { img, i in
        if i % 24 == 12, let cg = ctx.createCGImage(img, from: img.extent) { DebugThumbnail.print(ImageBridge.rgba(cg, maxSide: 320), label: "cinema-f\(i)", maxSide: 320) }
    })
    let secs = Date().timeIntervalSince(t0)
    let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    print("Rendered \(look.name): \(String(format: "%.1f", plan.duration)) s at \(width)x\(height) in \(String(format: "%.1f", secs)) s (\(String(format: "%.2f", secs / plan.duration))x real time), \(size / 1024) KB")
    report.append(["look": look.name, "seconds": plan.duration, "renderSeconds": secs, "bytes": size])
}
try JSONSerialization.data(withJSONObject: report, options: .prettyPrinted).write(to: out.appendingPathComponent("cinema-report.json"))
