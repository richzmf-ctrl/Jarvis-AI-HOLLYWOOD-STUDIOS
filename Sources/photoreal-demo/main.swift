// Photoreal digital-actor test: generates two ORIGINAL actors with on-device Core ML Stable Diffusion, finds their
// faces with Vision, voices four lines with the system synthesiser, and renders lip-synced MP4s with PhotorealPerformer.
// Runs on Apple hardware (GitHub macOS runner) with the same model files the iPhone's Model Center downloads.
import Foundation
import CoreML
import JarvisCore
import JarvisApple
import ImageIO
import UniformTypeIdentifiers
import CoreGraphics

let args = CommandLine.arguments
func arg(_ name: String) -> String? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
guard let res = arg("--resources"), let outDir = arg("--out") else { print("usage: photoreal-demo --resources DIR --out DIR [--steps N]"); exit(2) }
let out = URL(fileURLWithPath: outDir); try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let steps = Int(arg("--steps") ?? "") ?? 25
var report: [String: Any] = ["resources": res]

func log(_ s: String) { print(s); fflush(stdout) }
/// Prints image statistics and a small JPEG thumbnail (base64) to the log for remote inspection.
func dumpThumbnail(_ img: CGImage, label: String) {
    let r = ImageBridge.rgba(img, maxSide: 160)
    var mean: [Float] = [0, 0, 0], n: Float = 0
    for i in stride(from: 0, to: r.pixels.count, by: 4) { mean[0] += r.pixels[i]; mean[1] += r.pixels[i + 1]; mean[2] += r.pixels[i + 2]; n += 1 }
    log("  \(label): \(img.width)x\(img.height) mean rgb \(mean.map { String(format: "%.2f", $0 / n) })")
    let data = NSMutableData()
    if let d = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) {
        CGImageDestinationAddImage(d, ImageBridge.cgImage(r), [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
        CGImageDestinationFinalize(d)
        log("THUMB-BEGIN \(label)\n" + (data as Data).base64EncodedString() + "\nTHUMB-END")
    }
}
func correlation(_ a: [Double], _ b: [Double]) -> Double {
    let n = Double(min(a.count, b.count)); guard n > 2 else { return 0 }
    let ma = a.prefix(Int(n)).reduce(0, +) / n, mb = b.prefix(Int(n)).reduce(0, +) / n
    var num = 0.0, da = 0.0, db = 0.0
    for i in 0..<Int(n) { num += (a[i] - ma) * (b[i] - mb); da += pow(a[i] - ma, 2); db += pow(b[i] - mb, 2) }
    return num / max(1e-9, sqrt(da * db))
}

let t0 = Date()
let units: MLComputeUnits = ["gpu": .cpuAndGPU, "ane": .cpuAndNeuralEngine, "all": .all][arg("--compute") ?? ""] ?? .cpuOnly
log("Compute units: \(arg("--compute") ?? "cpu")")
let gen = try PortraitGenerator(resources: URL(fileURLWithPath: res), computeUnits: units)
log("Loaded \(gen.isXL ? "SDXL" : "SD") pipeline in \(String(format: "%.1f", Date().timeIntervalSince(t0))) s")
report["pipeline"] = gen.isXL ? "SDXL" : "SD"

struct Cast { let name: String; let age: String; let gender: String; let look: String; let wardrobe: String; let voice: String; let lines: [(String, Emotion)] }
let cast = [
    Cast(name: "Nova Reyes", age: "25-year-old", gender: "woman", look: "dark hair slicked back into a low ponytail, winged eyeliner, small gold earrings",
         wardrobe: "black embroidered lace evening dress", voice: "Samantha",
         lines: [("I didn't think you would actually come tonight.", .tender), ("Then tell me why you're still standing here.", .determined)]),
    Cast(name: "Kai Brooks", age: "27-year-old", gender: "man", look: "short dark curly hair, light stubble, warm brown eyes",
         wardrobe: "charcoal suit with an open collar white shirt", voice: "Daniel",
         lines: [("I almost didn't. But I owed you an answer.", .nervous), ("Because the answer is yes. It was always yes.", .happy)]),
]
var castReport: [[String: Any]] = []
for (ci, c) in cast.enumerated() {
    let (prompt, negative) = PortraitPrompt.make(age: c.age, gender: c.gender, look: c.look, wardrobe: c.wardrobe, setting: "wood-panelled wedding reception hall")
    if let refusal = LikenessGuard.check(prompt) { fatalError(refusal) }
    var portrait: CGImage?, landmarks: FaceLandmarks?, seedUsed: UInt32 = 0, genSeconds = 0.0
    for attempt in 0..<(Int(arg("--attempts") ?? "") ?? 3) where landmarks == nil {
        let seed = UInt32(1000 + ci * 97 + attempt * 13)
        let g0 = Date()
        let diagnose = CommandLine.arguments.contains("--diagnose")
        let img = try gen.generate(prompt: prompt, negative: negative, seed: seed, steps: steps, pndm: arg("--scheduler") == "pndm", checkBlank: !diagnose,
                                   intermediate: diagnose ? { s, im in if s % 4 == 0 { log("  step \(s) decoded: \(PortraitGenerator.stats(im))") } } : nil) { s, n in
            if s % 5 == 0 { log("  \(c.name): step \(s)/\(n)") }; return true
        }
        log("  final: \(PortraitGenerator.stats(img))")
        if diagnose && PortraitGenerator.isBlank(img) { log("DIAGNOSE: blank final image"); exit(2) }
        genSeconds = Date().timeIntervalSince(g0)
        try ImageBridge.writePNG(img, to: out.appendingPathComponent("\(ci + 1)-\(c.name.replacingOccurrences(of: " ", with: "-"))-seed\(seed).png"))
        dumpThumbnail(img, label: "\(c.name.replacingOccurrences(of: " ", with: "_"))-seed\(seed)")
        do { landmarks = try FaceLandmarkDetector.detect(img); portrait = img; seedUsed = seed } catch { log("  seed \(seed): \(error) — retrying") }
    }
    guard let portrait, let landmarks else { log("No usable face for \(c.name) after 3 attempts"); exit(1) }
    log("\(c.name): generated in \(String(format: "%.0f", genSeconds)) s, face \(landmarks.faceBox.map { Int($0) })")
    let rgba = ImageBridge.rgba(portrait)
    let performer = PhotorealPerformer(portrait: rgba, landmarks: landmarks)
    var clips: [[String: Any]] = []
    for (li, (text, emo)) in c.lines.enumerated() {
        let wav = out.appendingPathComponent("line-\(ci + 1)-\(li + 1).wav")
        let say = Process(); say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-v", c.voice, "-o", wav.path, "--file-format=WAVE", "--data-format=LEI16@22050", text]
        try say.run(); say.waitUntilExit()
        if say.terminationStatus != 0 {   // voice missing: fall back to default voice
            let s2 = Process(); s2.executableURL = say.executableURL; s2.arguments = ["-o", wav.path, "--file-format=WAVE", "--data-format=LEI16@22050", text]
            try s2.run(); s2.waitUntilExit()
        }
        let audio = try AudioClip.wav(Data(contentsOf: wav))
        let mp4 = out.appendingPathComponent("\(ci + 1)-\(c.name.replacingOccurrences(of: " ", with: "-"))-line\(li + 1).mp4")
        let r0 = Date()
        let sink = try AVFrameSink(url: mp4, width: rgba.width, height: rgba.height, fps: 24)
        _ = try performer.render(text: text, audio: audio, fps: 24, emotion: emo, seed: UInt64(ci * 10 + li + 1), sink: sink)
        let renderSeconds = Date().timeIntervalSince(r0)
        // Lip-sync check: mouth opening per frame vs speech energy per frame.
        let track = LipSyncTrack.build(text: text, audio: audio)
        let frames = Int(audio.duration * 24)
        let openings = (0..<frames).map { track.pose(at: Double($0) / 24).open }
        let energy = (0..<frames).map { track.analysis.level(at: Double($0) / 24) }
        let r = correlation(openings, energy)
        log("  line \(li + 1): \(String(format: "%.2f", audio.duration)) s audio, rendered in \(String(format: "%.1f", renderSeconds)) s, lip-sync r=\(String(format: "%.2f", r))")
        clips.append(["file": mp4.lastPathComponent, "text": text, "seconds": audio.duration, "renderSeconds": renderSeconds, "lipSyncCorrelation": r])
    }
    castReport.append(["name": c.name, "prompt": prompt, "seed": seedUsed, "generationSeconds": genSeconds, "faceBox": landmarks.faceBox, "clips": clips,
                       "voice": "macOS system TTS (\(c.voice)) — not a voice clone"])
}
report["cast"] = castReport
report["totalSeconds"] = Date().timeIntervalSince(t0)
report["note"] = "Original synthetic actors. Performance is a 2.5D facial warp of a generated still (head-and-shoulders); not full-body motion."
let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
try data.write(to: out.appendingPathComponent("photoreal-report.json"))
log(String(decoding: data, as: UTF8.self))
