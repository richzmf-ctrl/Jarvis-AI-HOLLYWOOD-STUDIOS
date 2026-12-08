#if canImport(SceneKit) && canImport(Vision)
import SceneKit
import Vision
import Metal
import CoreGraphics
import Foundation
import simd
import JarvisCore
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// A 3D scan of a real, consenting person (the owner's digital double), e.g. from Object Capture, Polycam or
/// Scaniverse, turned into a skinned SceneKit actor that performs with the same 15-joint rig as every J.A.R.V.I.S.
/// 3D actor. All processing is local: load USDZ → flatten → upright + facing detection (Vision 2D body pose on an
/// orthographic render) → normalise to the person's height → skeleton → skin weights → SCNSkinner.
public final class ScannedActor {
    public struct Report: Codable, Sendable {
        public var vertices: Int, triangles: Int, materials: Int
        /// "vision-2d-keypoints" when joints came from body detection on the scan, else "proportional".
        public var skeletonSource: String
        public var facingYawDegrees: Double
        public var detectedJoints: Int
        public var heightM: Double
    }

    struct Part { var indices: [UInt32]; var material: SCNMaterial }
    public let skeleton: BindSkeleton
    public let report: Report
    let positions: [Vec3], normals: [Vec3]?, uvs: [CGPoint]?, parts: [Part]
    let boneIndices: [[Int]], boneWeights: [[Double]]

    public enum ScanError: Error, LocalizedError {
        case unreadable(String), noTriangles, tooLarge(Int)
        public var errorDescription: String? {
            switch self {
            case .unreadable(let s): return "Could not read the scan: \(s)"
            case .noTriangles: return "The scan has no triangle mesh."
            case .tooLarge(let n): return "The scan has \(n) vertices; export it at reduced/medium detail (≤ 400k vertices)."
            }
        }
    }

    // MARK: cache (analysis is reused across preview and render scenes)
    nonisolated(unsafe) static var cache: [String: ScannedActor] = [:]
    static let lock = NSLock()
    public static func load(_ url: URL, heightM: Double) throws -> ScannedActor {
        let key = "\(url.path)|\(heightM)|\((try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
        lock.lock(); if let a = cache[key] { lock.unlock(); return a }; lock.unlock()
        let a = try ScannedActor(url: url, heightM: heightM)
        lock.lock(); cache[key] = a; lock.unlock()
        return a
    }

    public init(url: URL, heightM: Double) throws {
        let scn: SCNScene
        do { scn = try SCNScene(url: url, options: [.checkConsistency: false]) } catch { throw ScanError.unreadable(error.localizedDescription) }
        var raw = Self.flatten(scn.rootNode, modelDir: url.deletingLastPathComponent())
        guard !raw.parts.isEmpty else { throw ScanError.noTriangles }
        guard raw.positions.count <= 400_000 else { throw ScanError.tooLarge(raw.positions.count) }
        Self.makeUpright(&raw)

        // Facing: try four yaw rotations, keep the one where a person is detected facing the camera.
        var best: (yaw: Double, score: Double, keypoints: [CaptureJoint: (x: Double, y: Double)])? = nil
        for yaw in [0.0, .pi / 2, .pi, 3 * .pi / 2] {
            let pos = Self.normalised(raw.positions.map { Self.rotY($0, yaw) }, height: heightM)
            let nor = raw.normals?.map { Self.rotY($0, yaw) }
            if let (score, kp) = Self.detectFront(positions: pos, normals: nor, uvs: raw.uvs, parts: raw.parts, height: heightM), score > (best?.score ?? 0.15) {
                best = (yaw, score, kp)
            }
        }
        let yaw = best?.yaw ?? 0
        positions = Self.normalised(raw.positions.map { Self.rotY($0, yaw) }, height: heightM)
        normals = raw.normals?.map { Self.rotY($0, yaw).normalized }
        uvs = raw.uvs; parts = raw.parts
        if let b = best, b.keypoints.count >= 8 {
            let pts = positions
            skeleton = BindSkeleton.fromKeypoints(b.keypoints, height: heightM) { x, y in Self.midDepth(pts, x: x, y: y, radius: 0.035 * heightM) }
        } else {
            skeleton = BindSkeleton.proportional(height: heightM, armAngleDeg: Self.estimateArmAngle(positions, height: heightM))
        }
        (boneIndices, boneWeights) = AutoRig.weights(vertices: positions, skeleton: skeleton)
        report = Report(vertices: positions.count, triangles: parts.reduce(0) { $0 + $1.indices.count / 3 }, materials: parts.count,
                        skeletonSource: (best?.keypoints.count ?? 0) >= 8 ? "vision-2d-keypoints" : "proportional",
                        facingYawDegrees: yaw * 180 / .pi, detectedJoints: best?.keypoints.count ?? 0, heightM: heightM)
    }

    // MARK: rig
    /// Builds the skinned actor. Joint nodes use the same names/semantics as WorldScene's primitive actors, so
    /// `WorldScene.apply(_:to:)` animates it unchanged (zero angles = arms hanging, legs straight).
    public func makeRig() -> (root: SCNNode, hips: SCNNode, joints: [JarvisCore.Joint: SCNNode], legLength: Double) {
        let frames = AutoRig.bindFrames(skeleton)
        let root = SCNNode(); root.name = "digital-double"
        var nodes: [JarvisCore.Joint: SCNNode] = [:]
        for j in BindSkeleton.order {
            let f = frames[j]!, n = SCNNode(); n.name = j.rawValue
            n.simdPosition = SIMD3<Float>(Float(f.localPosition.x), Float(f.localPosition.y), Float(f.localPosition.z))
            n.simdOrientation = simd_quatf(ix: Float(f.localRotation.x), iy: Float(f.localRotation.y), iz: Float(f.localRotation.z), r: Float(f.localRotation.w))
            if let p = BindSkeleton.parent[j] { nodes[p]!.addChildNode(n) } else { root.addChildNode(n) }
            nodes[j] = n
        }
        // Inverse bind transforms (bone space relative to the skeleton root) in the bind pose.
        let bones = BindSkeleton.order.map { nodes[$0]! }
        let inv: [NSValue] = bones.map { NSValue(scnMatrix4: SCNMatrix4(simd_inverse($0.simdConvertTransform(matrix_identity_float4x4, to: root)))) }

        let verts = positions.map { SCNVector3(SF($0.x), SF($0.y), SF($0.z)) }
        var sources = [SCNGeometrySource(vertices: verts)]
        if let normals { sources.append(SCNGeometrySource(normals: normals.map { SCNVector3(SF($0.x), SF($0.y), SF($0.z)) })) }
        if let uvs { sources.append(SCNGeometrySource(textureCoordinates: uvs)) }
        let geo = SCNGeometry(sources: sources, elements: parts.map { SCNGeometryElement(indices: $0.indices, primitiveType: .triangles) })
        geo.materials = parts.map(\.material)

        var w = [Float](), idx = [UInt16]()
        w.reserveCapacity(positions.count * 4); idx.reserveCapacity(positions.count * 4)
        for v in 0..<positions.count {
            for k in 0..<4 {
                let has = k < boneIndices[v].count
                idx.append(UInt16(has ? boneIndices[v][k] : 0)); w.append(Float(has ? boneWeights[v][k] : 0))
            }
        }
        let wSrc = SCNGeometrySource(data: w.withUnsafeBufferPointer { Data(buffer: $0) }, semantic: .boneWeights, vectorCount: positions.count,
                                     usesFloatComponents: true, componentsPerVector: 4, bytesPerComponent: 4, dataOffset: 0, dataStride: 16)
        let iSrc = SCNGeometrySource(data: idx.withUnsafeBufferPointer { Data(buffer: $0) }, semantic: .boneIndices, vectorCount: positions.count,
                                     usesFloatComponents: false, componentsPerVector: 4, bytesPerComponent: 2, dataOffset: 0, dataStride: 8)
        let skinner = SCNSkinner(baseGeometry: geo, bones: bones, boneInverseBindTransforms: inv, boneWeights: wSrc, boneIndices: iSrc)
        skinner.skeleton = root
        let mesh = SCNNode(geometry: geo); mesh.name = "scan-mesh"; mesh.skinner = skinner; mesh.castsShadow = true
        root.addChildNode(mesh)
        return (root, nodes[.hips]!, nodes, skeleton.joints[.hips]!.y)
    }

    // MARK: geometry helpers
    #if canImport(UIKit)
    typealias SF = Float
    #else
    typealias SF = CGFloat
    #endif
    struct Raw { var positions: [Vec3]; var normals: [Vec3]?; var uvs: [CGPoint]?; var parts: [Part] }

    static func readVectors(_ s: SCNGeometrySource, components: Int) -> [[Double]] {
        let n = s.vectorCount, bpc = s.bytesPerComponent, stride = s.dataStride > 0 ? s.dataStride : s.componentsPerVector * bpc
        let c = min(components, s.componentsPerVector)
        var out = [[Double]](); out.reserveCapacity(n)
        s.data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for i in 0..<n {
                var v = [Double](repeating: 0, count: components)
                for k in 0..<c {
                    let o = s.dataOffset + i * stride + k * bpc
                    guard o + bpc <= raw.count else { continue }
                    if s.usesFloatComponents { v[k] = bpc == 8 ? raw.loadUnaligned(fromByteOffset: o, as: Double.self) : Double(raw.loadUnaligned(fromByteOffset: o, as: Float.self)) }
                    else { v[k] = bpc == 2 ? Double(raw.loadUnaligned(fromByteOffset: o, as: Int16.self)) : Double(raw.loadUnaligned(fromByteOffset: o, as: Int32.self)) }
                }
                out.append(v)
            }
        }
        return out
    }

    static func readIndex(_ raw: UnsafeRawBufferPointer, _ i: Int, _ bpi: Int) -> UInt32 {
        switch bpi {
        case 1: return UInt32(raw[i])
        case 2: return UInt32(raw.loadUnaligned(fromByteOffset: i * 2, as: UInt16.self))
        default: return raw.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self)
        }
    }

    /// Triangle indices of an element (triangles, strips and polygons are supported).
    static func triangles(_ e: SCNGeometryElement) -> [UInt32] {
        var out = [UInt32](); let bpi = e.bytesPerIndex
        e.data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let total = raw.count / max(1, bpi)
            switch e.primitiveType {
            case .triangles:
                for i in 0..<min(total, e.primitiveCount * 3) { out.append(readIndex(raw, i, bpi)) }
            case .triangleStrip:
                for i in 0..<max(0, min(total, e.primitiveCount + 2) - 2) {
                    let a = readIndex(raw, i, bpi), b = readIndex(raw, i + 1, bpi), c = readIndex(raw, i + 2, bpi)
                    out += i % 2 == 0 ? [a, b, c] : [b, a, c]
                }
            case .polygon:
                // Layout: primitiveCount vertex counts, then the indices.
                var cursor = e.primitiveCount
                for p in 0..<e.primitiveCount {
                    let n = Int(readIndex(raw, p, bpi))
                    guard n >= 3, cursor + n <= total else { cursor += n; continue }
                    let first = readIndex(raw, cursor, bpi)
                    for k in 1..<(n - 1) { out += [first, readIndex(raw, cursor + k, bpi), readIndex(raw, cursor + k + 1, bpi)] }
                    cursor += n
                }
            default: break
            }
        }
        return out
    }

    static func flatten(_ root: SCNNode, modelDir: URL? = nil) -> Raw {
        var r = Raw(positions: [], normals: [], uvs: [], parts: [])
        var allNormals = true, allUVs = true
        root.enumerateHierarchy { node, _ in
            guard let g = node.geometry, let vs = g.sources(for: .vertex).first else { return }
            let m = node.simdWorldTransform
            let nm = simd_transpose(simd_inverse(simd_float3x3(SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z),
                                                               SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
                                                               SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z))))
            let base = UInt32(r.positions.count)
            let pos = readVectors(vs, components: 3)
            for p in pos { let w = m * SIMD4<Float>(Float(p[0]), Float(p[1]), Float(p[2]), 1); r.positions.append(Vec3(Double(w.x), Double(w.y), Double(w.z))) }
            if let ns = g.sources(for: .normal).first, ns.vectorCount == pos.count {
                for n in readVectors(ns, components: 3) { let w = nm * SIMD3<Float>(Float(n[0]), Float(n[1]), Float(n[2])); r.normals?.append(Vec3(Double(w.x), Double(w.y), Double(w.z)).normalized) }
            } else { allNormals = false }
            if let ts = g.sources(for: .texcoord).first, ts.vectorCount == pos.count {
                for t in readVectors(ts, components: 2) { r.uvs?.append(CGPoint(x: t[0], y: t[1])) }
            } else { allUVs = false; r.uvs?.append(contentsOf: Array(repeating: .zero, count: pos.count)) }
            for (ei, e) in g.elements.enumerated() {
                let tri = triangles(e)
                guard !tri.isEmpty else { continue }
                let mat = g.materials.isEmpty ? SCNMaterial() : g.materials[ei % g.materials.count]
                let m2 = mat.copy() as! SCNMaterial; relink(m2, modelDir)
                r.parts.append(Part(indices: tri.map { $0 + base }, material: m2))
            }
        }
        if !allNormals { r.normals = nil }
        if !allUVs && (r.uvs?.allSatisfy { $0 == .zero } ?? true) { r.uvs = nil }
        return r
    }

    /// Texture references that no longer resolve (model moved) are re-pointed to a same-named file beside the model.
    static func relink(_ m: SCNMaterial, _ dir: URL?) {
        guard let dir else { return }
        for p in [m.diffuse, m.normal, m.roughness, m.metalness, m.ambientOcclusion] {
            let url: URL? = (p.contents as? URL) ?? (p.contents as? String).map { URL(fileURLWithPath: $0) }
            guard let u = url, u.isFileURL, !FileManager.default.fileExists(atPath: u.path) else { continue }
            let local = dir.appendingPathComponent(u.lastPathComponent)
            if FileManager.default.fileExists(atPath: local.path) { p.contents = local }
        }
    }

    /// Scans from some apps are Z-up; rotate so the longest axis (a standing person's height) is +Y.
    static func makeUpright(_ r: inout Raw) {
        guard let f = r.positions.first else { return }
        var lo = f, hi = f
        for v in r.positions { lo = Vec3(min(lo.x, v.x), min(lo.y, v.y), min(lo.z, v.z)); hi = Vec3(max(hi.x, v.x), max(hi.y, v.y), max(hi.z, v.z)) }
        let ex = hi - lo
        if ex.z > ex.y * 1.4 && ex.z > ex.x {   // Z-up → Y-up
            r.positions = r.positions.map { Vec3($0.x, $0.z, -$0.y) }; r.normals = r.normals?.map { Vec3($0.x, $0.z, -$0.y) }
        } else if ex.x > ex.y * 1.4 && ex.x > ex.z {   // lying on its side
            r.positions = r.positions.map { Vec3(-$0.y, $0.x, $0.z) }; r.normals = r.normals?.map { Vec3(-$0.y, $0.x, $0.z) }
        }
    }

    static func rotY(_ v: Vec3, _ a: Double) -> Vec3 { Vec3(v.x * cos(a) + v.z * sin(a), v.y, -v.x * sin(a) + v.z * cos(a)) }

    static func normalised(_ p: [Vec3], height: Double) -> [Vec3] {
        let n = AutoRig.normalisation(vertices: p, targetHeight: height)
        return p.map { $0 * n.scale + n.offset }
    }

    static func midDepth(_ p: [Vec3], x: Double, y: Double, radius: Double) -> Double {
        var lo = Double.infinity, hi = -Double.infinity
        for v in p where abs(v.x - x) < radius && abs(v.y - y) < radius { lo = min(lo, v.z); hi = max(hi, v.z) }
        return lo.isFinite ? (lo + hi) / 2 : 0
    }

    /// Arm abduction for the proportional fallback: the widest point at wrist height vs shoulder width.
    static func estimateArmAngle(_ p: [Vec3], height H: Double) -> Double {
        let band = p.filter { abs($0.y - 0.52 * H) < 0.04 * H }
        guard let maxX = band.map({ abs($0.x) }).max() else { return 10 }
        let reach = maxX - 0.13 * H   // horizontal distance from shoulder to wrist
        return max(5, min(80, asin(max(0, min(1, reach / (0.32 * H)))) * 180 / .pi))
    }

    // MARK: front-view body detection
    static func detectFront(positions: [Vec3], normals: [Vec3]?, uvs: [CGPoint]?, parts: [Part], height H: Double) -> (Double, [CaptureJoint: (x: Double, y: Double)])? {
        let scene = SCNScene()
        #if canImport(UIKit)
        scene.background.contents = UIColor(white: 0.55, alpha: 1)
        #else
        scene.background.contents = NSColor(white: 0.55, alpha: 1)
        #endif
        var sources = [SCNGeometrySource(vertices: positions.map { SCNVector3(SF($0.x), SF($0.y), SF($0.z)) })]
        if let normals { sources.append(SCNGeometrySource(normals: normals.map { SCNVector3(SF($0.x), SF($0.y), SF($0.z)) })) }
        if let uvs { sources.append(SCNGeometrySource(textureCoordinates: uvs)) }
        let geo = SCNGeometry(sources: sources, elements: parts.map { SCNGeometryElement(indices: $0.indices, primitiveType: .triangles) })
        geo.materials = parts.map(\.material)
        scene.rootNode.addChildNode(SCNNode(geometry: geo))
        let amb = SCNNode(); amb.light = SCNLight(); amb.light!.type = .ambient; amb.light!.intensity = 700; scene.rootNode.addChildNode(amb)
        let key = SCNNode(); key.light = SCNLight(); key.light!.type = .directional; key.light!.intensity = 900
        key.eulerAngles = SCNVector3(SF(-0.3), SF(0.3), 0); scene.rootNode.addChildNode(key)
        let half = 0.55 * H
        let cam = SCNNode(); cam.camera = SCNCamera(); cam.camera!.usesOrthographicProjection = true; cam.camera!.orthographicScale = half
        cam.camera!.zNear = 0.01; cam.camera!.zFar = 50; cam.position = SCNVector3(0, SF(H / 2), SF(10)); scene.rootNode.addChildNode(cam)
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let r = SCNRenderer(device: device, options: nil); r.scene = scene; r.pointOfView = cam
        let size = 512
        let img = r.snapshot(atTime: 0, with: CGSize(width: size, height: size), antialiasingMode: .multisampling4X)
        #if canImport(UIKit)
        guard let cg = img.cgImage else { return nil }
        #else
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        #endif
        let req = VNDetectHumanBodyPoseRequest()
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        guard let obs = req.results?.first, let pts = try? obs.recognizedPoints(.all) else { return nil }
        let map: [(VNHumanBodyPoseObservation.JointName, CaptureJoint)] = [
            (.neck, .neck), (.leftShoulder, .leftShoulder), (.rightShoulder, .rightShoulder), (.leftElbow, .leftElbow), (.rightElbow, .rightElbow),
            (.leftWrist, .leftWrist), (.rightWrist, .rightWrist), (.leftHip, .leftHip), (.rightHip, .rightHip), (.leftKnee, .leftKnee),
            (.rightKnee, .rightKnee), (.leftAnkle, .leftAnkle), (.rightAnkle, .rightAnkle)]
        var out: [CaptureJoint: (x: Double, y: Double)] = [:]
        // Vision: normalised, origin bottom-left. Camera looks down -z, so image right = world +x = the subject's left.
        for (vn, cj) in map { if let p = pts[vn], p.confidence > 0.2 { out[cj] = (x: (Double(p.location.x) - 0.5) * 2 * half, y: H / 2 + (Double(p.location.y) - 0.5) * 2 * half) } }
        let nose = Double(pts[.nose]?.confidence ?? 0)
        let ls = out[.leftShoulder], rs = out[.rightShoulder]
        guard let ls, let rs, ls.x > rs.x else { return nil }   // facing the camera: their left is on image right
        let score = nose + Double(obs.confidence) + Double(out.count) / 13
        return (score, out)
    }
}
#endif
