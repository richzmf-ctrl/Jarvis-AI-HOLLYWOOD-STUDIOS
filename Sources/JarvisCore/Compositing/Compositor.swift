import Foundation

/// Linear float RGBA image (premultiplied = false). Reference implementation for compositing
/// operations; the iOS app runs equivalent Core Image / Metal kernels on the GPU.
public struct RGBAImage: Equatable, Sendable {
    public let width: Int
    public let height: Int
    public var pixels: [Float]   // r,g,b,a interleaved, 0…1

    public init(width: Int, height: Int, fill: (Float, Float, Float, Float) = (0, 0, 0, 1)) {
        self.width = width; self.height = height
        pixels = [Float](repeating: 0, count: width * height * 4)
        for i in 0..<(width * height) { pixels[i*4] = fill.0; pixels[i*4+1] = fill.1; pixels[i*4+2] = fill.2; pixels[i*4+3] = fill.3 }
    }

    @inline(__always) public func index(_ x: Int, _ y: Int) -> Int { (y * width + x) * 4 }
    public func pixel(_ x: Int, _ y: Int) -> (Float, Float, Float, Float) {
        let i = index(x, y); return (pixels[i], pixels[i+1], pixels[i+2], pixels[i+3])
    }
    public mutating func set(_ x: Int, _ y: Int, _ p: (Float, Float, Float, Float)) {
        let i = index(x, y); pixels[i] = p.0; pixels[i+1] = p.1; pixels[i+2] = p.2; pixels[i+3] = p.3
    }

    /// Binary PPM (P6), 8-bit — dependency-free interchange for tests and the companion.
    public func ppm() -> Data {
        var d = Data("P6\n\(width) \(height)\n255\n".utf8)
        d.reserveCapacity(d.count + width * height * 3)
        for i in 0..<(width * height) {
            for c in 0..<3 { d.append(UInt8(max(0, min(255, (pixels[i*4+c] * 255).rounded())))) }
        }
        return d
    }

    public static func fromPPM(_ data: Data) throws -> RGBAImage {
        let bytes = [UInt8](data)
        var fields: [String] = [], pos = 0, cur = ""
        while fields.count < 4 && pos < bytes.count {
            let ch = Character(UnicodeScalar(bytes[pos]))
            if ch == "#" { while pos < bytes.count && bytes[pos] != 10 { pos += 1 } }
            else if ch.isWhitespace { if !cur.isEmpty { fields.append(cur); cur = "" } }
            else { cur.append(ch) }
            pos += 1
        }
        guard fields.count == 4, fields[0] == "P6", let w = Int(fields[1]), let h = Int(fields[2]), fields[3] == "255",
              bytes.count - pos >= w * h * 3 else { throw ZipError.corrupt("ppm") }
        var img = RGBAImage(width: w, height: h)
        for i in 0..<(w * h) {
            img.pixels[i*4] = Float(bytes[pos + i*3]) / 255
            img.pixels[i*4+1] = Float(bytes[pos + i*3 + 1]) / 255
            img.pixels[i*4+2] = Float(bytes[pos + i*3 + 2]) / 255
            img.pixels[i*4+3] = 1
        }
        return img
    }
}

/// Single-channel matte, 0 = background, 1 = subject.
public struct Matte: Equatable, Sendable {
    public let width: Int, height: Int
    public var values: [Float]
    public init(width: Int, height: Int, values: [Float]? = nil) {
        self.width = width; self.height = height; self.values = values ?? [Float](repeating: 0, count: width * height)
    }
    public subscript(x: Int, y: Int) -> Float { get { values[y * width + x] } set { values[y * width + x] = newValue } }
    public var coverage: Double { Double(values.reduce(0, +)) / Double(max(1, values.count)) }

    /// Bounding box of pixels above threshold (x, y, w, h) or nil.
    public func bounds(threshold: Float = 0.5) -> (Int, Int, Int, Int)? {
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height { for x in 0..<width where self[x, y] > threshold { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) } }
        return maxX < 0 ? nil : (minX, minY, maxX - minX + 1, maxY - minY + 1)
    }
}

public enum Compositor {
    // MARK: Segmentation (chroma) — the camera-independent fallback to Vision person segmentation.

    /// Keys out a backing colour (green/blue screen). Distance in YCbCr chroma plane with a soft edge.
    public static func chromaKey(_ img: RGBAImage, key: (Float, Float, Float) = (0, 1, 0), tolerance: Float = 0.18, softness: Float = 0.10) -> Matte {
        func cbcr(_ r: Float, _ g: Float, _ b: Float) -> (Float, Float) { (-0.1687 * r - 0.3313 * g + 0.5 * b, 0.5 * r - 0.4187 * g - 0.0813 * b) }
        let k = cbcr(key.0, key.1, key.2)
        var m = Matte(width: img.width, height: img.height)
        for i in 0..<(img.width * img.height) {
            let c = cbcr(img.pixels[i*4], img.pixels[i*4+1], img.pixels[i*4+2])
            let d = ((c.0 - k.0) * (c.0 - k.0) + (c.1 - k.1) * (c.1 - k.1)).squareRoot()
            m.values[i] = max(0, min(1, (d - tolerance) / max(softness, 1e-4)))
        }
        return m
    }

    /// Removes key-colour spill from the foreground edges.
    public static func despill(_ img: RGBAImage, green: Bool = true) -> RGBAImage {
        var out = img
        for i in 0..<(img.width * img.height) {
            let r = img.pixels[i*4], g = img.pixels[i*4+1], b = img.pixels[i*4+2]
            if green { out.pixels[i*4+1] = min(g, (r + b) / 2 + 0.02) } else { out.pixels[i*4+2] = min(b, (r + g) / 2 + 0.02) }
        }
        return out
    }

    /// Separable box blur used to feather matte edges and soften shadows.
    public static func blur(_ m: Matte, radius: Int) -> Matte {
        guard radius > 0 else { return m }
        var tmp = m, out = m
        let w = m.width, h = m.height
        for y in 0..<h {
            var acc: Float = 0
            for x in -radius...radius { acc += m[min(max(x, 0), w - 1), y] }
            for x in 0..<w {
                tmp[x, y] = acc / Float(2 * radius + 1)
                acc += m[min(x + radius + 1, w - 1), y] - m[max(x - radius, 0), y]
            }
        }
        for x in 0..<w {
            var acc: Float = 0
            for y in -radius...radius { acc += tmp[x, min(max(y, 0), h - 1)] }
            for y in 0..<h {
                out[x, y] = acc / Float(2 * radius + 1)
                acc += tmp[x, min(y + radius + 1, h - 1)] - tmp[x, max(y - radius, 0)]
            }
        }
        return out
    }

    /// Erode (negative) or dilate (positive) the matte by `pixels`, then feather.
    public static func refine(_ m: Matte, shrink: Int = 1, feather: Int = 1) -> Matte {
        var out = m
        if shrink > 0 {
            for y in 0..<m.height { for x in 0..<m.width {
                var v: Float = 1
                for dy in -shrink...shrink { for dx in -shrink...shrink {
                    v = min(v, m[min(max(x + dx, 0), m.width - 1), min(max(y + dy, 0), m.height - 1)])
                } }
                out[x, y] = v
            } }
        }
        return blur(out, radius: feather)
    }

    // MARK: Look matching

    /// Mean colour of the pixels selected by a matte (or the whole image).
    public static func meanColor(_ img: RGBAImage, matte: Matte? = nil, invert: Bool = false) -> (Float, Float, Float) {
        var r: Double = 0, g: Double = 0, b: Double = 0, n: Double = 0
        for i in 0..<(img.width * img.height) {
            var w: Float = matte.map { $0.values[i] } ?? 1
            if invert { w = 1 - w }
            r += Double(img.pixels[i*4] * w); g += Double(img.pixels[i*4+1] * w); b += Double(img.pixels[i*4+2] * w); n += Double(w)
        }
        guard n > 0 else { return (0, 0, 0) }
        return (Float(r / n), Float(g / n), Float(b / n))
    }

    /// Matches the foreground's white balance and exposure toward the plate (gray-world transfer, partial strength).
    public static func matchLook(foreground: RGBAImage, foregroundMatte: Matte, plate: RGBAImage, strength: Float = 0.6) -> RGBAImage {
        let f = meanColor(foreground, matte: foregroundMatte)
        let p = meanColor(plate)
        let fl = max(1e-4, (f.0 + f.1 + f.2) / 3), pl = max(1e-4, (p.0 + p.1 + p.2) / 3)
        // channel gains: correct cast (ratio of chromaticities) and a damped luminance correction
        let gains: [Float] = [p.0 / pl / max(1e-4, f.0 / fl), p.1 / pl / max(1e-4, f.1 / fl), p.2 / pl / max(1e-4, f.2 / fl)]
        let lum = powf(pl / fl, 0.5)
        var out = foreground
        for i in 0..<(foreground.width * foreground.height) {
            for c in 0..<3 {
                let v = foreground.pixels[i*4+c]
                let target = v * gains[c] * lum
                out.pixels[i*4+c] = max(0, min(1, v + (target - v) * strength))
            }
        }
        return out
    }

    // MARK: Composite

    public struct Placement: Equatable, Sendable {
        public var x: Int, y: Int            // top-left of the scaled foreground on the plate
        public var scale: Double
        public init(x: Int, y: Int, scale: Double) { self.x = x; self.y = y; self.scale = scale }
    }

    /// Places a subject (with matte) onto a plate, with optional contact shadow and occlusion matte
    /// (pixels of the plate that must stay in front of the subject, e.g. a doorframe or a table).
    public static func composite(foreground: RGBAImage, matte: Matte, plate: RGBAImage, placement: Placement,
                                 shadow: (offsetX: Int, offsetY: Int, opacity: Float, blur: Int)? = (6, 4, 0.45, 4),
                                 occlusion: Matte? = nil) -> RGBAImage {
        var out = plate
        let sw = max(1, Int(Double(foreground.width) * placement.scale)), sh = max(1, Int(Double(foreground.height) * placement.scale))
        // Resample foreground + matte (bilinear).
        func sample(_ x: Double, _ y: Double) -> ((Float, Float, Float), Float) {
            let fx = min(max(x, 0), Double(foreground.width - 1)), fy = min(max(y, 0), Double(foreground.height - 1))
            let x0 = Int(fx), y0 = Int(fy), x1 = min(x0 + 1, foreground.width - 1), y1 = min(y0 + 1, foreground.height - 1)
            let tx = Float(fx - Double(x0)), ty = Float(fy - Double(y0))
            func lerp(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
            var rgb: [Float] = [0, 0, 0]
            for c in 0..<3 {
                let a = lerp(foreground.pixels[foreground.index(x0, y0) + c], foreground.pixels[foreground.index(x1, y0) + c], tx)
                let b = lerp(foreground.pixels[foreground.index(x0, y1) + c], foreground.pixels[foreground.index(x1, y1) + c], tx)
                rgb[c] = lerp(a, b, ty)
            }
            let ma = lerp(lerp(matte[x0, y0], matte[x1, y0], tx), lerp(matte[x0, y1], matte[x1, y1], tx), ty)
            return ((rgb[0], rgb[1], rgb[2]), ma)
        }
        var placedMatte = Matte(width: plate.width, height: plate.height)
        var placedRGB = [Float](repeating: 0, count: plate.width * plate.height * 3)
        for y in 0..<sh {
            let py = placement.y + y
            guard py >= 0 && py < plate.height else { continue }
            for x in 0..<sw {
                let px = placement.x + x
                guard px >= 0 && px < plate.width else { continue }
                let (rgb, a) = sample(Double(x) / placement.scale, Double(y) / placement.scale)
                placedMatte[px, py] = a
                let i = (py * plate.width + px) * 3
                placedRGB[i] = rgb.0; placedRGB[i+1] = rgb.1; placedRGB[i+2] = rgb.2
            }
        }
        if let s = shadow {
            var sm = Matte(width: plate.width, height: plate.height)
            for y in 0..<plate.height { for x in 0..<plate.width {
                let sx = x - s.offsetX, sy = y - s.offsetY
                if sx >= 0 && sy >= 0 && sx < plate.width && sy < plate.height { sm[x, y] = placedMatte[sx, sy] }
            } }
            sm = blur(sm, radius: s.blur)
            for i in 0..<(plate.width * plate.height) {
                let k = 1 - sm.values[i] * s.opacity * (1 - (occlusion?.values[i] ?? 0))
                for c in 0..<3 { out.pixels[i*4+c] *= k }
            }
        }
        for i in 0..<(plate.width * plate.height) {
            let a = placedMatte.values[i] * (1 - (occlusion?.values[i] ?? 0))
            guard a > 0 else { continue }
            for c in 0..<3 { out.pixels[i*4+c] = placedRGB[i*3+c] * a + out.pixels[i*4+c] * (1 - a) }
        }
        return out
    }

    /// Procedural snowfall layer (deterministic for a seed) — a real environmental effect, restricted by a region matte.
    public static func snow(_ img: RGBAImage, flakes: Int, seed: UInt64, frame: Int = 0, region: Matte? = nil) -> RGBAImage {
        var out = img
        var rng = SplitMix64(seed: seed)
        for _ in 0..<flakes {
            let x0 = Double(rng.next() % UInt64(img.width)), y0 = Double(rng.next() % UInt64(img.height))
            let speed = 1 + Double(rng.next() % 300) / 100, drift = (Double(rng.next() % 200) - 100) / 100
            let r = 1 + Int(rng.next() % 2)
            let x = Int((x0 + drift * Double(frame)).truncatingRemainder(dividingBy: Double(img.width)) + Double(img.width)) % img.width
            let y = Int(y0 + speed * Double(frame)) % img.height
            for dy in -r...r { for dx in -r...r where dx*dx + dy*dy <= r*r {
                let px = x + dx, py = y + dy
                guard px >= 0, py >= 0, px < img.width, py < img.height else { continue }
                let a: Float = 0.85 * (region?[px, py] ?? 1)
                let i = out.index(px, py)
                for c in 0..<3 { out.pixels[i+c] = out.pixels[i+c] * (1 - a) + 0.97 * a }
            } }
        }
        return out
    }
}

/// Small deterministic PRNG so effects are reproducible across renders.
public struct SplitMix64 {
    var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

extension SplitMix64 {
    public mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    public mutating func int(_ range: ClosedRange<Int>) -> Int { range.lowerBound + Int(next() % UInt64(range.count)) }
    public mutating func pick<T>(_ a: [T]) -> T { a[Int(next() % UInt64(a.count))] }
    public mutating func chance(_ p: Double) -> Bool { unit() < p }
}
