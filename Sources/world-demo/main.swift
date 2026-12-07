// Renders J.A.R.V.I.S.-planned 3D worlds (full-body actors, VFX, SFX, cinematic camera) to MP4 on Apple hardware.
import Foundation
import JarvisCore
import JarvisApple
import SceneKit
import AppKit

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

// MARK: digital double — synthetic stand-in scan (no real person) through the full scan → auto-rig → perform pipeline.
func standInBody() -> SCNNode {
    let body = SCNNode()
    func m(_ r: Double, _ g: Double, _ b: Double) -> SCNMaterial { let x = SCNMaterial(); x.diffuse.contents = CGColor(srgbRed: r, green: g, blue: b, alpha: 1); return x }
    let skin = m(0.78, 0.6, 0.48), shirt = m(0.15, 0.3, 0.6), pants = m(0.12, 0.12, 0.14), dark = m(0.05, 0.05, 0.05)
    func add(_ g: SCNGeometry, _ mat: SCNMaterial, _ p: (Double, Double, Double), rotZ: Double = 0, scale: (Double, Double, Double) = (1, 1, 1)) {
        g.materials = [mat]; let n = SCNNode(geometry: g)
        n.position = SCNVector3(CGFloat(p.0), CGFloat(p.1), CGFloat(p.2)); n.eulerAngles.z = CGFloat(rotZ)
        n.scale = SCNVector3(CGFloat(scale.0), CGFloat(scale.1), CGFloat(scale.2)); body.addChildNode(n)
    }
    let H = 1.75, a = 35.0 * .pi / 180
    add(SCNSphere(radius: 0.1), skin, (0, 1.62, 0), scale: (0.9, 1.1, 0.95))                 // head
    for x in [-0.035, 0.035] { add(SCNSphere(radius: 0.012), dark, (x, 1.65, 0.085)) }        // eyes
    add(SCNSphere(radius: 0.018), skin, (0, 1.62, 0.1))                                        // nose
    add(SCNCylinder(radius: 0.045, height: 0.1), skin, (0, 1.49, 0))                           // neck
    add(SCNCapsule(capRadius: 0.17, height: 0.62), shirt, (0, 1.2, 0), scale: (1.05, 1, 0.6))  // torso
    add(SCNCapsule(capRadius: 0.14, height: 0.32), pants, (0, 0.92, 0), scale: (1.1, 1, 0.7))  // pelvis
    for side in [1.0, -1.0] {
        let sh = (side * 0.2, 1.42), up = 0.3, lo = 0.27
        let elbow = (sh.0 + side * sin(a) * up, sh.1 - cos(a) * up), wrist = (elbow.0 + side * sin(a) * lo, elbow.1 - cos(a) * lo)
        add(SCNCapsule(capRadius: 0.05, height: up + 0.08), shirt, ((sh.0 + elbow.0) / 2, (sh.1 + elbow.1) / 2, 0), rotZ: side * a)
        add(SCNCapsule(capRadius: 0.04, height: lo + 0.06), skin, ((elbow.0 + wrist.0) / 2, (elbow.1 + wrist.1) / 2, 0), rotZ: side * a)
        add(SCNSphere(radius: 0.05), skin, (wrist.0 + side * sin(a) * 0.06, wrist.1 - cos(a) * 0.06, 0))
        add(SCNCapsule(capRadius: 0.075, height: 0.46), pants, (side * 0.1, 0.66, 0))
        add(SCNCapsule(capRadius: 0.06, height: 0.44), pants, (side * 0.1, 0.27, 0))
        add(SCNBox(width: 0.1, height: 0.07, length: 0.25, chamferRadius: 0.02), dark, (side * 0.1, 0.035, 0.05))
    }
    _ = H
    add(SCNBox(width: 0.3, height: 0.05, length: 0.02, chamferRadius: 0), m(0.85, 0.12, 0.1), (0, 1.25, 0.11))    // red chest stripe (front)
    add(SCNBox(width: 0.26, height: 0.32, length: 0.06, chamferRadius: 0.03), m(0.1, 0.55, 0.2), (0, 1.2, -0.12))  // green backpack (back)
    return body
}
func standInScan(to dir: URL) -> URL? {
    let s = SCNScene(), body = standInBody()
    body.eulerAngles.y = .pi / 2   // the "scan" faces +x: the pipeline must find the front itself
    s.rootNode.addChildNode(body)
    for ext in ["usdz", "scn"] {
        let url = dir.appendingPathComponent("stand-in-double.\(ext)")
        if s.write(to: url, options: nil, delegate: nil, progressHandler: nil), FileManager.default.fileExists(atPath: url.path) { return url }
        print("Scan export as .\(ext) failed")
    }
    return nil
}
if let scan = standInScan(to: out) {
    print("Stand-in scan written: \(scan.lastPathComponent)")
    let direct = try ScannedActor(url: scan, heightM: 1.75)
    print("Scan analysis: \(direct.report)")
    var doubleReport: [[String: Any]] = []
    for (k, p) in ["A lone hero walks down a rainy city street at night", "Two warriors fight on a snowy mountain at sunset"].enumerated() {
        var recipe = WorldDirector.plan(prompt: p)
        recipe.duration = min(recipe.duration, 6); recipe.characters[0].scanFile = scan.path; recipe.sanitise()
        let h = width * 9 / 16
        let world = WorldScene(recipe: recipe)
        if let e = world.scanErrors[0] { print("Double \(k + 1): scan failed — \(e)"); exit(1) }
        let url = out.appendingPathComponent("double-\(k + 1).mp4")
        let sink = TappingSink(try AVFrameSink(url: url, width: width, height: h, fps: 24), label: "double\(k + 1)", every: 24)
        let r0 = Date()
        _ = try world.render(to: sink, width: width, height: h, fps: 24) { _ in }
        let secs = Date().timeIntervalSince(r0)
        print("Double \(k + 1) '\(p)': scan actor \(world.scanReports[0].map { "\($0.vertices) verts, skeleton \($0.skeletonSource)" } ?? "missing"), rendered in \(String(format: "%.1f", secs)) s")
        doubleReport.append(["prompt": p, "renderSeconds": secs, "skeleton": world.scanReports[0]?.skeletonSource ?? "none"])
    }
    try JSONSerialization.data(withJSONObject: doubleReport, options: .prettyPrinted).write(to: out.appendingPathComponent("double-report.json"))
} else { print("Could not export a stand-in scan"); exit(1) }


// MARK: Digital Actor Clone from photos + turn-around video of the stand-in (no real person).
func photoStudio(_ body: SCNNode) -> (SCNScene, SCNNode, SCNRenderer) {
    let sc = SCNScene(); sc.background.contents = NSColor(white: 0.86, alpha: 1)
    sc.rootNode.addChildNode(body)
    let amb = SCNNode(); amb.light = SCNLight(); amb.light!.type = .ambient; amb.light!.intensity = 500; sc.rootNode.addChildNode(amb)
    let key = SCNNode(); key.light = SCNLight(); key.light!.type = .directional; key.light!.intensity = 800; key.eulerAngles = SCNVector3(-0.4, 0.5, 0); sc.rootNode.addChildNode(key)
    let fill = SCNNode(); fill.light = SCNLight(); fill.light!.type = .directional; fill.light!.intensity = 400; fill.eulerAngles = SCNVector3(-0.3, 3.4, 0); sc.rootNode.addChildNode(fill)
    let cam = SCNNode(); cam.camera = SCNCamera(); cam.camera!.fieldOfView = 22; cam.camera!.zFar = 50
    sc.rootNode.addChildNode(cam)
    let r = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil); r.scene = sc; r.pointOfView = cam
    return (sc, cam, r)
}
func shoot(_ r: SCNRenderer, _ cam: SCNNode, from p: SCNVector3) -> CGImage {
    // A dedicated camera per shot (moving one camera between snapshots is not always picked up by the renderer).
    let c = SCNNode(); c.camera = cam.camera; c.position = p; c.look(at: SCNVector3(0, 0.9, 0))
    r.scene!.rootNode.addChildNode(c); r.pointOfView = c
    defer { c.removeFromParentNode() }
    let im = r.snapshot(atTime: 0, with: CGSize(width: 720, height: 1280), antialiasingMode: .multisampling4X)
    return im.cgImage(forProposedRect: nil, context: nil, hints: nil)!
}
func renderCloneWorld(_ model: URL, label: String) throws {
    var recipe = WorldDirector.plan(prompt: "Two warriors fight on a snowy mountain at sunset")
    recipe.duration = 5; recipe.characters[0].scanFile = model.path; recipe.sanitise()
    let world = WorldScene(recipe: recipe)
    if let e = world.scanErrors[0] { print("\(label): rig failed — \(e)"); exit(1) }
    print("\(label) rig: \(world.scanReports[0]!)")
    let h = width * 9 / 16
    let sink = TappingSink(try AVFrameSink(url: out.appendingPathComponent("\(label).mp4"), width: width, height: h, fps: 24), label: label, every: 30)
    _ = try world.render(to: sink, width: width, height: h, fps: 24) { _ in }
}
do {
    let body = standInBody()
    let (_, cam, r) = photoStudio(body)
    let front = shoot(r, cam, from: SCNVector3(0, 0.9, 9.5)), back = shoot(r, cam, from: SCNVector3(0, 0.9, -9.5)), side = shoot(r, cam, from: SCNVector3(9.5, 0.9, 0))
    for (n, im) in [("photo-front", front), ("photo-back", back), ("photo-side", side)] { DebugThumbnail.print(ImageBridge.rgba(im, maxSide: 240), label: n, maxSide: 240) }
    let c0 = Date()
    let res = try PhotoCloneBuilder.build(.init(front: front, back: back, side: side), heightM: 1.75, outDir: out.appendingPathComponent("clone-photos"))
    print("Photo clone: \(res.vertices) verts, \(res.triangles) tris, model \(res.modelURL.lastPathComponent), masks \(res.maskMethods), built in \(String(format: "%.1f", Date().timeIntervalSince(c0))) s")
    res.notes.forEach { print("  note: \($0)") }
    DebugThumbnail.print(ImageBridge.rgba(try ImageBridge.load(res.textureURL), maxSide: 240), label: "clone-atlas", maxSide: 240)
    // Store in a clone library, delete the build folder, and render from the library copy (relocation test).
    let lib = CloneLibrary(root: out.appendingPathComponent("Clones"))
    let stored = try lib.add(name: "Stand-in", heightM: 1.75, consent: .isMe, consentNote: "", method: .photos, modelAt: res.modelURL, notes: res.notes)
    try FileManager.default.removeItem(at: out.appendingPathComponent("clone-photos"))
    try renderCloneWorld(lib.modelURL(stored), label: "clone-photos")

    // Turn-around video: the stand-in turns 360° in 3 s.
    let videoURL = out.appendingPathComponent("turnaround.mp4")
    let vs = try AVFrameSink(url: videoURL, width: 720, height: 1280, fps: 24)
    for f in 0..<72 {
        body.eulerAngles.y = CGFloat(Double(f) / 72 * 2 * .pi)
        try vs.append(ImageBridge.rgba(shoot(r, cam, from: SCNVector3(0, 0.9, 9.5))), index: f)
    }
    _ = try vs.finish(audio: nil)
    let v = try await PhotoCloneBuilder.views(fromVideo: videoURL, samples: 36)
    print("Turn-around video: picked front frame \(v.picked.front), back \(v.picked.back.map(String.init) ?? "none"), side \(v.picked.side.map(String.init) ?? "none") of 36")
    let res2 = try PhotoCloneBuilder.build(v.photos, heightM: 1.75, outDir: out.appendingPathComponent("clone-video"))
    print("Video clone: \(res2.vertices) verts, masks \(res2.maskMethods)")
    try renderCloneWorld(res2.modelURL, label: "clone-video")
    print("Photogrammetry (20+ photo true scan) supported on this machine: \(PhotoCloneBuilder.photogrammetrySupported)")
} catch { print("Photo clone failed: \(error)"); exit(1) }
