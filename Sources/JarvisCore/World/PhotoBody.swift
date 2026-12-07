import Foundation

/// Binary person mask (row 0 = top of the image).
public struct PersonMask: Equatable, Sendable {
    public var width: Int, height: Int
    public var bits: [Bool]
    public init(width: Int, height: Int, bits: [Bool]) { self.width = width; self.height = height; self.bits = bits }
    public init(width: Int, height: Int, _ inside: (Int, Int) -> Bool) {
        self.width = width; self.height = height
        bits = (0..<(width * height)).map { inside($0 % width, $0 / width) }
    }
    public subscript(x: Int, y: Int) -> Bool { x >= 0 && y >= 0 && x < width && y < height && bits[y * width + x] }

    /// Bounding box of the set pixels (x0, y0, x1, y1) inclusive, or nil if empty.
    public var bounds: (x0: Int, y0: Int, x1: Int, y1: Int)? {
        var x0 = width, y0 = height, x1 = -1, y1 = -1
        for y in 0..<height { for x in 0..<width where bits[y * width + x] { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        return x1 < 0 ? nil : (x0, y0, x1, y1)
    }

    /// Keeps only the largest 4-connected region (removes background specks a segmenter leaves behind).
    public func largestComponent() -> PersonMask {
        var label = [Int32](repeating: -1, count: bits.count), best = (id: Int32(-1), size: 0), next: Int32 = 0
        var stack: [Int] = []
        for start in 0..<bits.count where bits[start] && label[start] < 0 {
            var size = 0; stack.append(start); label[start] = next
            while let i = stack.popLast() {
                size += 1
                let x = i % width, y = i / width
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                    let nx = x + dx, ny = y + dy
                    guard nx >= 0, ny >= 0, nx < width, ny < height else { continue }
                    let j = ny * width + nx
                    if bits[j] && label[j] < 0 { label[j] = next; stack.append(j) }
                }
            }
            if size > best.size { best = (next, size) }
            next += 1
        }
        return PersonMask(width: width, height: height, bits: label.map { $0 == best.id && best.id >= 0 })
    }

    /// Fraction of the image covered.
    public var coverage: Double { Double(bits.lazy.filter { $0 }.count) / Double(max(1, bits.count)) }
}

/// Textured body mesh. UVs address a 2-panel atlas: front photo in u∈[0,0.5], back photo (or estimate) in u∈[0.5,1].
public struct BodyMesh: Sendable {
    public var positions: [Vec3]
    public var normals: [Vec3]
    public var uvs: [(u: Double, v: Double)]
    public var indices: [UInt32]
    public var triangleCount: Int { indices.count / 3 }
}

/// Reconstructs a 3D body from photos of a consenting person: a visual hull carved from the front silhouette (and
/// the side silhouette when given), with anatomical cross-sections, surface-nets extraction, smoothing and a
/// front/back projected texture. Approximate geometry — a real multi-view scan (photogrammetry) is more accurate.
public enum PhotoBodyBuilder {
    struct Run { var a: Double; var b: Double }   // world x interval

    /// Silhouette runs per world row: for each of `rows` heights (bottom → top), the x-intervals in metres.
    static func runs(_ m: PersonMask, rows: Int, height H: Double) -> (rows: [[Run]], scale: Double, centerX: Double)? {
        guard let bb = m.bounds else { return nil }
        let pxH = Double(bb.y1 - bb.y0 + 1), scale = H / pxH, cx = Double(bb.x0 + bb.x1 + 1) / 2
        var out: [[Run]] = []
        for r in 0..<rows {
            let y = Int((Double(bb.y1) + 0.5 - (Double(r) + 0.5) / Double(rows) * pxH).rounded(.down))
            var row: [Run] = [], start: Int? = nil
            for x in bb.x0...(bb.x1 + 1) {
                let on = x <= bb.x1 && m[x, y]
                if on && start == nil { start = x }
                if !on, let s = start { row.append(Run(a: (Double(s) - cx) * scale, b: (Double(x) - cx) * scale)); start = nil }
            }
            out.append(row)
        }
        return (out, scale, cx)
    }

    /// Depth profile from a side silhouette: per row the (centre z, half depth) of the widest run.
    static func depthProfile(_ side: PersonMask?, rows: Int, height H: Double) -> [(c: Double, half: Double)?] {
        guard let side, let (sr, _, _) = runs(side, rows: rows, height: H) else { return Array(repeating: nil, count: rows) }
        // In a side view (subject facing image-left or right) image x is world z up to sign; the sign only mirrors
        // depth, which is symmetric enough for a hull. Centre each row on the torso.
        return sr.map { row in row.max { ($0.b - $0.a) < ($1.b - $1.a) }.map { (c: ($0.a + $0.b) / 2, half: ($0.b - $0.a) / 2) } }
    }

    /// Default depth/width ratio of a cross-section at relative height h (0 = feet, 1 = top of head).
    static func depthRatio(_ h: Double, isCentral: Bool) -> Double {
        guard isCentral else { return 1.0 }          // limbs: roughly round
        if h > 0.87 { return 1.15 }                  // head
        if h > 0.82 { return 1.0 }                   // neck
        if h > 0.52 { return 0.62 }                  // torso
        return 0.75                                  // pelvis
    }

    public static func build(front: PersonMask, side: PersonMask? = nil, heightM H: Double, voxel s: Double = 0.015, smoothing: Int = 3) -> BodyMesh? {
        let ny = Int((H / s).rounded()) + 1
        guard let (rows, _, _) = runs(front, rows: ny, height: H) else { return nil }
        let depth = depthProfile(side, rows: ny, height: H)
        let minX = rows.flatMap { $0.map(\.a) }.min() ?? -0.5, maxX = rows.flatMap { $0.map(\.b) }.max() ?? 0.5
        let maxHalfDepth = max(0.2, depth.compactMap { $0?.half }.max() ?? 0, rows.flatMap { $0.map { ($0.b - $0.a) / 2 * 1.2 } }.max() ?? 0)
        let pad = 2
        let ox = minX - Double(pad) * s, oy = -Double(pad) * s, oz = -maxHalfDepth - Double(pad) * s
        let gx = Int(((maxX - minX) / s).rounded(.up)) + 2 * pad + 1, gy = ny + 2 * pad, gz = Int((2 * maxHalfDepth / s).rounded(.up)) + 2 * pad + 1

        // Scalar field: > 0 inside an elliptical cross-section of the run containing x.
        var field = [Float](repeating: -1, count: gx * gy * gz)
        @inline(__always) func fi(_ i: Int, _ j: Int, _ k: Int) -> Int { (k * gy + j) * gx + i }
        for j in 0..<gy {
            let r = j - pad
            guard r >= 0, r < ny else { continue }
            let h = Double(r) / Double(max(1, ny - 1))
            let row = rows[r]
            guard !row.isEmpty else { continue }
            let central = row.min { abs(($0.a + $0.b) / 2) < abs(($1.a + $1.b) / 2) }
            for run in row {
                let cx = (run.a + run.b) / 2, a = max(s * 0.5, (run.b - run.a) / 2)
                let isCentral = central.map { $0.a == run.a && $0.b == run.b } ?? false
                var b = a * depthRatio(h, isCentral: isCentral), cz = 0.0
                if isCentral, let d = depth[r] { b = max(s, d.half); cz = 0 }   // side photo gives the real depth
                let i0 = max(0, Int(((run.a - ox) / s).rounded(.down)) - 1), i1 = min(gx - 1, Int(((run.b - ox) / s).rounded(.up)) + 1)
                for i in i0...i1 {
                    let x = ox + Double(i) * s, u = (x - cx) / a
                    guard abs(u) <= 1.3 else { continue }
                    for k in 0..<gz {
                        let z = oz + Double(k) * s, w = (z - cz) / b
                        let f = Float(1 - u * u - w * w)
                        let idx = fi(i, j, k)
                        if f > field[idx] { field[idx] = f }
                    }
                }
            }
        }

        // Surface nets: one vertex per sign-changing cell, quads across sign-changing edges.
        var cellVertex = [Int32](repeating: -1, count: gx * gy * gz)
        var positions: [Vec3] = []
        let corners = [(0, 0, 0), (1, 0, 0), (0, 1, 0), (1, 1, 0), (0, 0, 1), (1, 0, 1), (0, 1, 1), (1, 1, 1)]
        let edges = [(0, 1), (2, 3), (4, 5), (6, 7), (0, 2), (1, 3), (4, 6), (5, 7), (0, 4), (1, 5), (2, 6), (3, 7)]
        for k in 0..<(gz - 1) { for j in 0..<(gy - 1) { for i in 0..<(gx - 1) {
            var v = [Float](repeating: 0, count: 8), inside = 0
            for (c, o) in corners.enumerated() { v[c] = field[fi(i + o.0, j + o.1, k + o.2)]; if v[c] > 0 { inside += 1 } }
            guard inside > 0 && inside < 8 else { continue }
            var acc = Vec3(0, 0, 0), n = 0.0
            for (e0, e1) in edges where (v[e0] > 0) != (v[e1] > 0) {
                let t = Double(v[e0] / (v[e0] - v[e1]))
                let p0 = corners[e0], p1 = corners[e1]
                acc = acc + Vec3(Double(p0.0) + t * Double(p1.0 - p0.0), Double(p0.1) + t * Double(p1.1 - p0.1), Double(p0.2) + t * Double(p1.2 - p0.2))
                n += 1
            }
            let local = acc * (1 / n)
            cellVertex[fi(i, j, k)] = Int32(positions.count)
            positions.append(Vec3(ox + (Double(i) + local.x) * s, oy + (Double(j) + local.y) * s, oz + (Double(k) + local.z) * s))
        } } }
        var tris: [UInt32] = []
        func quad(_ a: Int, _ b: Int, _ c: Int, _ d: Int, flip: Bool) {
            let q = [cellVertex[a], cellVertex[b], cellVertex[c], cellVertex[d]]
            guard q.allSatisfy({ $0 >= 0 }) else { return }
            let u = q.map { UInt32($0) }
            tris += flip ? [u[0], u[2], u[1], u[0], u[3], u[2]] : [u[0], u[1], u[2], u[0], u[2], u[3]]
        }
        for k in 1..<(gz - 1) { for j in 1..<(gy - 1) { for i in 1..<(gx - 1) {
            let here = field[fi(i, j, k)] > 0
            // x-edge (i,j,k)→(i+1,j,k): shared by cells (i, j-1..j, k-1..k)
            if i < gx - 1, here != (field[fi(i + 1, j, k)] > 0) { quad(fi(i, j - 1, k - 1), fi(i, j, k - 1), fi(i, j, k), fi(i, j - 1, k), flip: !here) }
            if j < gy - 1, here != (field[fi(i, j + 1, k)] > 0) { quad(fi(i - 1, j, k - 1), fi(i - 1, j, k), fi(i, j, k), fi(i, j, k - 1), flip: !here) }
            if k < gz - 1, here != (field[fi(i, j, k + 1)] > 0) { quad(fi(i - 1, j - 1, k), fi(i, j - 1, k), fi(i, j, k), fi(i - 1, j, k), flip: !here) }
        } } }
        guard !tris.isEmpty else { return nil }

        // Laplacian smoothing (keeps feet on the ground).
        var nbr = [[Int]](repeating: [], count: positions.count)
        for t in stride(from: 0, to: tris.count, by: 3) {
            let a = Int(tris[t]), b = Int(tris[t + 1]), c = Int(tris[t + 2])
            nbr[a] += [b, c]; nbr[b] += [a, c]; nbr[c] += [a, b]
        }
        for _ in 0..<smoothing {
            positions = positions.indices.map { i in
                guard !nbr[i].isEmpty else { return positions[i] }
                var m = Vec3(0, 0, 0); for j in nbr[i] { m = m + positions[j] }
                let avg = m * (1 / Double(nbr[i].count)), p = positions[i]
                return p + (avg - p) * 0.5
            }
        }
        return texture(positions: positions, triangles: tris, frontRows: rows, minX: minX, maxX: maxX, height: H)
    }

    static func vertexNormals(_ p: [Vec3], _ t: [UInt32]) -> [Vec3] {
        var n = [Vec3](repeating: Vec3(0, 0, 0), count: p.count)
        for i in stride(from: 0, to: t.count, by: 3) {
            let a = Int(t[i]), b = Int(t[i + 1]), c = Int(t[i + 2])
            let fn = (p[b] - p[a]).cross(p[c] - p[a])
            n[a] = n[a] + fn; n[b] = n[b] + fn; n[c] = n[c] + fn
        }
        return n.map { $0.normalized }
    }

    /// Splits triangles into front-facing and back-facing panels (duplicating seam vertices) and assigns projected UVs.
    static func texture(positions p: [Vec3], triangles t: [UInt32], frontRows: [[Run]], minX: Double, maxX: Double, height H: Double) -> BodyMesh {
        let n = vertexNormals(p, t)
        var outP: [Vec3] = [], outN: [Vec3] = [], outUV: [(u: Double, v: Double)] = [], outI: [UInt32] = []
        var remap: [Int: UInt32] = [:]   // key = vertex * 2 + side
        let w = max(1e-6, maxX - minX)
        for i in stride(from: 0, to: t.count, by: 3) {
            let a = Int(t[i]), b = Int(t[i + 1]), c = Int(t[i + 2])
            let fz = (p[b] - p[a]).cross(p[c] - p[a]).z
            let back = fz < 0 ? 1 : 0
            for v in [a, b, c] {
                let key = v * 2 + back
                if let e = remap[key] { outI.append(e); continue }
                let u = (p[v].x - minX) / w, vv = 1 - p[v].y / H
                // Seen from behind, image x runs the other way.
                let uv = back == 0 ? (u: u * 0.5, v: vv) : (u: 0.5 + (1 - u) * 0.5, v: vv)
                let id = UInt32(outP.count)
                outP.append(p[v]); outN.append(n[v]); outUV.append(uv); remap[key] = id; outI.append(id)
            }
        }
        return BodyMesh(positions: outP, normals: outN, uvs: outUV, indices: outI)
    }

    /// Picks the best front, back and side frames from body-pose observations of a turn-around video.
    /// Each sample: shoulder separation (image units, signed: subject-left minus subject-right x) and nose confidence.
    public static func chooseViews(_ samples: [(index: Int, shoulderDX: Double, nose: Double)]) -> (front: Int?, back: Int?, side: Int?) {
        let front = samples.filter { $0.nose > 0.3 && $0.shoulderDX > 0 }.max { $0.shoulderDX < $1.shoulderDX }?.index
        let back = samples.filter { $0.nose < 0.1 && $0.shoulderDX < 0 }.max { -$0.shoulderDX < -$1.shoulderDX }?.index
        let side = samples.min { abs($0.shoulderDX) < abs($1.shoulderDX) }?.index
        return (front, back, side)
    }
}
