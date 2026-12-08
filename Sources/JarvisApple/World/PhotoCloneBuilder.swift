#if canImport(SceneKit) && canImport(Vision) && canImport(AVFoundation)
import SceneKit
import Vision
import AVFoundation
import CoreGraphics
import CoreVideo
import ImageIO
import UniformTypeIdentifiers
import Foundation
import JarvisCore
#if canImport(RealityKit)
import RealityKit
#endif
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Digital Actor Clone from photos (and optional videos) of a consenting person, entirely on device:
/// person mask (Vision segmentation or plain-backdrop keying) → visual-hull body (PhotoBodyBuilder) →
/// front/back photo texture atlas → USDZ that the ScannedActor pipeline auto-rigs for 3D Worlds.
/// With 20+ photos all around the person (or a walk-around video), `photogrammetry` builds a true multi-view scan.
public enum PhotoCloneBuilder {
    public struct Photos {
        public var front: CGImage, back: CGImage?, side: CGImage?
        public init(front: CGImage, back: CGImage? = nil, side: CGImage? = nil) { self.front = front; self.back = back; self.side = side }
    }
    public struct Result: Sendable {
        public var modelURL: URL, textureURL: URL
        public var vertices: Int, triangles: Int
        public var maskMethods: [String]
        public var notes: [String]
    }
    public enum CloneError: Error, LocalizedError {
        case noPerson(String), meshFailed, exportFailed, videoUnreadable
        public var errorDescription: String? {
            switch self {
            case .noPerson(let v): return "No full-body person found in the \(v) photo. Use a head-to-toe shot, arms slightly away from the body."
            case .meshFailed: return "Could not build a body from those silhouettes."
            case .exportFailed: return "Could not save the 3D clone."
            case .videoUnreadable: return "Could not read frames from that video."
            }
        }
    }

    // MARK: masks
    struct Masked { var mask: PersonMask; var method: String; var k: Double }   // k = mask px per image px

    static func downsampled(_ cg: CGImage, maxHeight: Int) -> (RGBAImage, Double) {
        let k = min(1, Double(maxHeight) / Double(cg.height))
        let img = ImageBridge.rgba(cg, maxSide: max(Int(Double(cg.width) * k), Int(Double(cg.height) * k)))
        return (img, Double(img.height) / Double(cg.height))
    }

    /// Border colour statistics: a uniform border means a plain backdrop, where colour keying is exact.
    static func border(_ img: RGBAImage) -> (mean: [Float], spread: Float) {
        var cols: [[Float]] = []
        let w = img.width, h = img.height
        func px(_ x: Int, _ y: Int) -> [Float] { let i = (y * w + x) * 4; return [img.pixels[i], img.pixels[i + 1], img.pixels[i + 2]] }
        for x in stride(from: 0, to: w, by: 4) { cols.append(px(x, 0)); cols.append(px(x, h - 1)) }
        for y in stride(from: 0, to: h, by: 4) { cols.append(px(0, y)); cols.append(px(w - 1, y)) }
        let mean = (0..<3).map { c in cols.map { $0[c] }.reduce(0, +) / Float(cols.count) }
        let spread = cols.map { c in sqrt(zip(c, mean).map { ($0 - $1) * ($0 - $1) }.reduce(0, +)) }.reduce(0, +) / Float(cols.count)
        return (mean, spread)
    }

    static func keyed(_ img: RGBAImage, background: [Float]) -> PersonMask {
        PersonMask(width: img.width, height: img.height) { x, y in
            let i = (y * img.width + x) * 4
            let d = sqrt(pow(img.pixels[i] - background[0], 2) + pow(img.pixels[i + 1] - background[1], 2) + pow(img.pixels[i + 2] - background[2], 2))
            return d > 0.12
        }
    }

    static func segmented(_ cg: CGImage, width: Int, height: Int) -> PersonMask? {
        let req = VNGeneratePersonSegmentationRequest()
        req.qualityLevel = .accurate
        req.outputPixelFormat = kCVPixelFormatType_OneComponent8
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        guard let buf = req.results?.first?.pixelBuffer else { return nil }
        CVPixelBufferLockBaseAddress(buf, .readOnly); defer { CVPixelBufferUnlockBaseAddress(buf, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buf) else { return nil }
        let bw = CVPixelBufferGetWidth(buf), bh = CVPixelBufferGetHeight(buf), row = CVPixelBufferGetBytesPerRow(buf)
        let p = base.assumingMemoryBound(to: UInt8.self)
        return PersonMask(width: width, height: height) { x, y in
            let sx = min(bw - 1, x * bw / width), sy = min(bh - 1, y * bh / height)
            return p[sy * row + sx] > 127
        }
    }

    static func mask(_ cg: CGImage, maxHeight: Int = 640) -> Masked {
        let (img, k) = downsampled(cg, maxHeight: maxHeight)
        let b = border(img)
        if b.spread < 0.04 { return Masked(mask: keyed(img, background: b.mean).largestComponent(), method: "plain-backdrop key", k: k) }
        if let seg = segmented(cg, width: img.width, height: img.height), seg.coverage > 0.02, seg.coverage < 0.9 {
            return Masked(mask: seg.largestComponent(), method: "Vision person segmentation", k: k)
        }
        return Masked(mask: keyed(img, background: b.mean).largestComponent(), method: "background key (fallback)", k: k)
    }

    // MARK: texture atlas
    static func crop(_ cg: CGImage, _ m: Masked) -> CGImage? {
        guard let bb = m.mask.bounds else { return nil }
        let r = CGRect(x: Double(bb.x0) / m.k, y: Double(bb.y0) / m.k, width: Double(bb.x1 - bb.x0 + 1) / m.k, height: Double(bb.y1 - bb.y0 + 1) / m.k).integral
        return cg.cropping(to: r)
    }

    /// Hair colour: average of the top 4% of the silhouette.
    static func hairColour(_ cg: CGImage, _ m: Masked) -> CGColor {
        guard let bb = m.mask.bounds else { return CGColor(gray: 0.2, alpha: 1) }
        let (img, _) = downsampled(cg, maxHeight: m.mask.height)
        var acc = [0.0, 0.0, 0.0], n = 0.0
        let y1 = bb.y0 + max(2, (bb.y1 - bb.y0) / 25)
        for y in bb.y0...y1 { for x in bb.x0...bb.x1 where m.mask[x, y] && x < img.width && y < img.height {
            let i = (y * img.width + x) * 4; acc[0] += Double(img.pixels[i]); acc[1] += Double(img.pixels[i + 1]); acc[2] += Double(img.pixels[i + 2]); n += 1
        } }
        guard n > 0 else { return CGColor(gray: 0.2, alpha: 1) }
        return CGColor(srgbRed: acc[0] / n, green: acc[1] / n, blue: acc[2] / n, alpha: 1)
    }

    /// 2-panel atlas: left = front photo (silhouette box), right = back photo, or an estimate (mirrored front with
    /// the head painted in the hair colour) when no back photo was given.
    static func atlas(front: CGImage, frontMask: Masked, back: CGImage?, backMask: Masked?, size: Int = 2048) -> (CGImage, Bool)? {
        guard let fc = crop(front, frontMask),
              let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        let half = CGFloat(size / 2), S = CGFloat(size)
        ctx.draw(fc, in: CGRect(x: 0, y: 0, width: half, height: S))
        if let back, let bm = backMask, let bc = crop(back, bm) {
            ctx.draw(bc, in: CGRect(x: half, y: 0, width: half, height: S))
            return (ctx.makeImage()!, false)
        }
        ctx.saveGState()
        ctx.translateBy(x: S, y: 0); ctx.scaleBy(x: -1, y: 1)   // mirror the front into the right panel
        ctx.draw(fc, in: CGRect(x: 0, y: 0, width: half, height: S))
        ctx.restoreGState()
        ctx.setFillColor(hairColour(front, frontMask))
        ctx.fill(CGRect(x: half, y: S * (1 - 0.125), width: half, height: S * 0.125))   // back of the head
        return (ctx.makeImage()!, true)
    }

    // MARK: build
    /// Builds the clone into `outDir` (model + texture). Height in metres sets the scale.
    public static func build(_ photos: Photos, heightM: Double, outDir: URL, name: String = "clone") throws -> Result {
        let f = mask(photos.front)
        guard f.mask.bounds != nil, f.mask.coverage > 0.01 else { throw CloneError.noPerson("front") }
        var notes: [String] = []
        func valid(_ m: Masked?, _ label: String) -> Masked? {
            guard let m else { return nil }
            if m.mask.bounds == nil || m.mask.coverage < 0.01 { notes.append("No person found in the \(label) photo — it was not used."); return nil }
            return m
        }
        let b = valid(photos.back.map { mask($0) }, "back"), s = valid(photos.side.map { mask($0) }, "side")
        guard let mesh = PhotoBodyBuilder.build(front: f.mask, side: s?.mask, heightM: heightM) else { throw CloneError.meshFailed }
        guard let (tex, estimatedBack) = atlas(front: photos.front, frontMask: f, back: b == nil ? nil : photos.back, backMask: b) else { throw CloneError.meshFailed }
        if estimatedBack { notes.append("Back of the body is estimated from the front photo — add a back photo for an accurate back.") }
        if s == nil { notes.append("Body depth uses average proportions — add a side photo for your real depth.") }
        notes.append("Geometry is a silhouette (visual-hull) reconstruction: realistic outline and photo texture, approximate depth detail. 20+ photos all around give a true photogrammetry scan.")

        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let texURL = outDir.appendingPathComponent("\(name)-texture.png")
        try ImageBridge.writePNG(tex, to: texURL)
        // SceneKit archive with the texture image embedded (self-contained, survives moves). USDZ export of
        // SceneKit-generated textures is unreliable, so .scn is the primary format; USDZ is a fallback.
        var saved: URL?
        for ext in ["scn", "usdz"] {
            let scene = SCNScene()
            scene.rootNode.addChildNode(node(mesh, texture: ext == "scn" ? platformImage(tex) : texURL))
            let url = outDir.appendingPathComponent("\(name).\(ext)")
            try? FileManager.default.removeItem(at: url)
            guard scene.write(to: url, options: nil, delegate: nil, progressHandler: nil) else { continue }
            if roundTripOK(url) { saved = url; break }
        }
        guard let model = saved else { throw CloneError.exportFailed }
        return Result(modelURL: model, textureURL: texURL, vertices: mesh.positions.count, triangles: mesh.triangleCount,
                      maskMethods: [f.method, b.map { "back: \($0.method)" }, s.map { "side: \($0.method)" }].compactMap { $0 }, notes: notes)
    }

    #if canImport(UIKit)
    static func platformImage(_ cg: CGImage) -> Any { UIImage(cgImage: cg) }
    #else
    static func platformImage(_ cg: CGImage) -> Any { NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)) }
    #endif

    /// Reloads a saved clone and checks it has triangles and a texture that resolves to real image data.
    static func roundTripOK(_ url: URL) -> Bool {
        guard let back = try? SCNScene(url: url, options: nil) else { return false }
        var tris = 0, textured = false
        back.rootNode.enumerateHierarchy { n, _ in
            guard let g = n.geometry else { return }
            tris += g.elements.reduce(0) { $0 + $1.primitiveCount }
            for m in g.materials {
                switch m.diffuse.contents {
                case let u as URL: if FileManager.default.fileExists(atPath: u.path) { textured = true }
                case let p as String: if FileManager.default.fileExists(atPath: p) { textured = true }
                case .some(let c): if CFGetTypeID(c as CFTypeRef) == CGImage.typeID || !(c is URL) { textured = true }
                case .none: break
                }
            }
        }
        return tris > 0 && textured
    }

    static func node(_ m: BodyMesh, texture: Any) -> SCNNode {
        #if canImport(UIKit)
        typealias SF = Float
        #else
        typealias SF = CGFloat
        #endif
        let v = m.positions.map { SCNVector3(SF($0.x), SF($0.y), SF($0.z)) }
        let n = m.normals.map { SCNVector3(SF($0.x), SF($0.y), SF($0.z)) }
        let uv = m.uvs.map { CGPoint(x: $0.u, y: $0.v) }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: v), SCNGeometrySource(normals: n), SCNGeometrySource(textureCoordinates: uv)],
                            elements: [SCNGeometryElement(indices: m.indices, primitiveType: .triangles)])
        let mat = SCNMaterial()
        mat.diffuse.contents = texture
        mat.lightingModel = .physicallyBased
        mat.roughness.contents = 0.75
        mat.isDoubleSided = false
        g.materials = [mat]
        let node = SCNNode(geometry: g); node.name = "photo-clone"
        return node
    }

    // MARK: video
    static func generator(_ url: URL) -> (AVAssetImageGenerator, AVURLAsset) {
        let asset = AVURLAsset(url: url)
        let g = AVAssetImageGenerator(asset: asset)
        g.appliesPreferredTrackTransform = true
        g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        return (g, asset)
    }

    /// Evenly spaced frames from a video.
    public static func frames(fromVideo url: URL, count: Int) async throws -> [CGImage] {
        let (g, asset) = generator(url)
        let d = try await asset.load(.duration).seconds
        guard d > 0 else { throw CloneError.videoUnreadable }
        var out: [CGImage] = []
        for i in 0..<count {
            let t = CMTime(seconds: d * (Double(i) + 0.5) / Double(count), preferredTimescale: 600)
            if let im = try? await g.image(at: t).image { out.append(im) }
        }
        if out.isEmpty { throw CloneError.videoUnreadable }
        return out
    }

    /// From a turn-around video (the person turns slowly in place, or someone circles them), picks the best
    /// front, back and side frames by body pose.
    public static func views(fromVideo url: URL, samples: Int = 36) async throws -> (photos: Photos, picked: (front: Int, back: Int?, side: Int?)) {
        let imgs = try await frames(fromVideo: url, count: samples)
        var obs: [(index: Int, shoulderDX: Double, nose: Double)] = []
        for (i, f) in imgs.enumerated() {
            let req = VNDetectHumanBodyPoseRequest()
            try? VNImageRequestHandler(cgImage: f, options: [:]).perform([req])
            guard let o = req.results?.first, let pts = try? o.recognizedPoints(.all),
                  let l = pts[.leftShoulder], let r = pts[.rightShoulder], l.confidence > 0.1, r.confidence > 0.1 else { continue }
            obs.append((i, Double(l.location.x - r.location.x), Double(pts[.nose]?.confidence ?? 0)))
        }
        let v = PhotoBodyBuilder.chooseViews(obs)
        guard let fi = v.front else { throw CloneError.noPerson("video (no front-facing frame)") }
        return (Photos(front: imgs[fi], back: v.back.map { imgs[$0] }, side: v.side.flatMap { $0 == fi ? nil : imgs[$0] }), (fi, v.back, v.side))
    }

    /// Writes video frames as JPEGs for photogrammetry.
    public static func writeFrames(_ images: [CGImage], to dir: URL, prefix: String) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (i, im) in images.enumerated() {
            let url = dir.appendingPathComponent(String(format: "%@-%04d.jpg", prefix, i))
            guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(d, im, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
            CGImageDestinationFinalize(d)
        }
    }

    #if canImport(RealityKit)
    /// True multi-view reconstruction (Apple PhotogrammetrySession) from a folder of 20+ overlapping photos.
    public static var photogrammetrySupported: Bool { PhotogrammetrySession.isSupported }

    public static func photogrammetry(images: URL, output: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let ps = try PhotogrammetrySession(input: images, configuration: PhotogrammetrySession.Configuration())
        try ps.process(requests: [.modelFile(url: output)])
        for try await o in ps.outputs {
            switch o {
            case .requestProgress(_, let f): progress(f)
            case .requestError(_, let e): throw e
            case .processingComplete: return
            default: break
            }
        }
    }
    #endif
}
#endif
