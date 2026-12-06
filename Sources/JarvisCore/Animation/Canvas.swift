import Foundation

public struct RGB: Codable, Equatable, Sendable {
    public var r: Float, g: Float, b: Float
    public init(_ r: Float, _ g: Float, _ b: Float) { self.r = r; self.g = g; self.b = b }
    public init(hex: UInt32) { self.init(Float((hex >> 16) & 255) / 255, Float((hex >> 8) & 255) / 255, Float(hex & 255) / 255) }
    public init(hex: String) {
        let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let v = UInt32(h, radix: 16) ?? 0
        r = Float((v >> 16) & 255) / 255; g = Float((v >> 8) & 255) / 255; b = Float(v & 255) / 255
    }
    public func scaled(_ k: Float) -> RGB { RGB(min(1, r * k), min(1, g * k), min(1, b * k)) }
    public func mix(_ o: RGB, _ t: Float) -> RGB { RGB(r + (o.r - r) * t, g + (o.g - g) * t, b + (o.b - b) * t) }
    public func tinted(_ light: RGB) -> RGB { RGB(r * light.r, g * light.g, b * light.b) }
}

public struct Point2: Codable, Equatable, Sendable { public var x: Double, y: Double; public init(_ x: Double, _ y: Double) { self.x = x; self.y = y } }

/// 2D affine transform (column-vector convention).
public struct Affine: Sendable {
    public var a = 1.0, b = 0.0, c = 0.0, d = 1.0, tx = 0.0, ty = 0.0
    public init() {}
    public init(a: Double, b: Double, c: Double, d: Double, tx: Double, ty: Double) { self.a = a; self.b = b; self.c = c; self.d = d; self.tx = tx; self.ty = ty }
    public func apply(_ p: Point2) -> Point2 { Point2(a * p.x + c * p.y + tx, b * p.x + d * p.y + ty) }
    public func concat(_ m: Affine) -> Affine {   // self ∘ m
        Affine(a: a * m.a + c * m.b, b: b * m.a + d * m.b, c: a * m.c + c * m.d, d: b * m.c + d * m.d,
               tx: a * m.tx + c * m.ty + tx, ty: b * m.tx + d * m.ty + ty)
    }
    public func translated(_ x: Double, _ y: Double) -> Affine { concat(Affine(a: 1, b: 0, c: 0, d: 1, tx: x, ty: y)) }
    public func scaled(_ sx: Double, _ sy: Double) -> Affine { concat(Affine(a: sx, b: 0, c: 0, d: sy, tx: 0, ty: 0)) }
    public func rotated(_ r: Double) -> Affine { concat(Affine(a: cos(r), b: sin(r), c: -sin(r), d: cos(r), tx: 0, ty: 0)) }
    public var scale: Double { sqrt(abs(a * d - b * c)) }
}

/// Anti-aliased scanline rasteriser over RGBAImage (4 sub-rows, analytic horizontal coverage).
public struct Canvas {
    public var image: RGBAImage
    public var transform = Affine()
    public init(width: Int, height: Int, fill: RGB = RGB(0, 0, 0)) { image = RGBAImage(width: width, height: height, fill: (fill.r, fill.g, fill.b, 1)) }
    public init(image: RGBAImage) { self.image = image }

    public mutating func fill(_ local: [Point2], _ color: RGB, alpha: Float = 1) {
        let pts = local.map { transform.apply($0) }
        guard pts.count >= 3 else { return }
        let w = image.width, h = image.height
        let minY = max(0, Int(floor(pts.map(\.y).min()!))), maxY = min(h - 1, Int(ceil(pts.map(\.y).max()!)))
        guard minY <= maxY else { return }
        var cov = [Float](repeating: 0, count: w)
        let sub = 4
        for y in minY...maxY {
            var touchedMin = w, touchedMax = -1
            for s in 0..<sub {
                let sy = Double(y) + (Double(s) + 0.5) / Double(sub)
                var xs: [Double] = []
                var j = pts.count - 1
                for i in 0..<pts.count {
                    let p = pts[i], q = pts[j]
                    if (p.y > sy) != (q.y > sy) { xs.append(p.x + (sy - p.y) / (q.y - p.y) * (q.x - p.x)) }
                    j = i
                }
                xs.sort()
                var k = 0
                while k + 1 < xs.count {
                    let x0 = max(0, xs[k]), x1 = min(Double(w), xs[k + 1]); k += 2
                    guard x1 > x0 else { continue }
                    let i0 = Int(x0), i1 = min(w - 1, Int(x1))
                    touchedMin = min(touchedMin, i0); touchedMax = max(touchedMax, i1)
                    if i0 == i1 { cov[i0] += Float(x1 - x0) / Float(sub); continue }
                    cov[i0] += Float(Double(i0 + 1) - x0) / Float(sub)
                    if i1 > i0 + 1 { for x in (i0 + 1)..<i1 { cov[x] += 1 / Float(sub) } }
                    if i1 < w { cov[i1] += Float(x1 - Double(i1)) / Float(sub) }
                }
            }
            guard touchedMax >= touchedMin else { continue }
            for x in touchedMin...touchedMax {
                let c = min(1, cov[x]) * alpha
                cov[x] = 0
                guard c > 0.001 else { continue }
                let i = image.index(x, y)
                image.pixels[i] += (color.r - image.pixels[i]) * c
                image.pixels[i + 1] += (color.g - image.pixels[i + 1]) * c
                image.pixels[i + 2] += (color.b - image.pixels[i + 2]) * c
            }
        }
    }

    public static func ellipse(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double, segments: Int = 40) -> [Point2] {
        (0..<segments).map { let t = Double($0) / Double(segments) * 2 * .pi; return Point2(cx + rx * cos(t), cy + ry * sin(t)) }
    }
    public static func roundedRect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double) -> [Point2] {
        let r = min(r, w / 2, h / 2)
        var p: [Point2] = []
        for (cx, cy, a0) in [(x + w - r, y + r, -Double.pi / 2), (x + w - r, y + h - r, 0), (x + r, y + h - r, Double.pi / 2), (x + r, y + r, Double.pi)] {
            for i in 0...6 { let t = a0 + Double(i) / 6 * .pi / 2; p.append(Point2(cx + r * cos(t), cy + r * sin(t))) }
        }
        return p
    }
    /// A capsule (thick line with round caps) from a to b.
    public static func capsule(_ a: Point2, _ b: Point2, _ r: Double) -> [Point2] {
        let ang = atan2(b.y - a.y, b.x - a.x)
        var p: [Point2] = []
        for i in 0...8 { let t = ang + .pi / 2 + Double(i) / 8 * .pi; p.append(Point2(a.x + r * cos(t), a.y + r * sin(t))) }
        for i in 0...8 { let t = ang - .pi / 2 + Double(i) / 8 * .pi; p.append(Point2(b.x + r * cos(t), b.y + r * sin(t))) }
        return p
    }
    public mutating func ellipse(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double, _ c: RGB, alpha: Float = 1) { fill(Self.ellipse(cx, cy, rx, ry), c, alpha: alpha) }
    public mutating func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ c: RGB, alpha: Float = 1) {
        fill([Point2(x, y), Point2(x + w, y), Point2(x + w, y + h), Point2(x, y + h)], c, alpha: alpha)
    }
    public mutating func line(_ a: Point2, _ b: Point2, width: Double, _ c: RGB, alpha: Float = 1) { fill(Self.capsule(a, b, width / 2), c, alpha: alpha) }

    /// Vertical gradient fill of the whole canvas.
    public mutating func verticalGradient(_ top: RGB, _ bottom: RGB, from y0: Int = 0, to y1: Int? = nil) {
        let end = y1 ?? image.height
        for y in y0..<min(end, image.height) {
            let t = Float(y - y0) / Float(max(1, end - y0 - 1)); let c = top.mix(bottom, t)
            for x in 0..<image.width { let i = image.index(x, y); image.pixels[i] = c.r; image.pixels[i + 1] = c.g; image.pixels[i + 2] = c.b }
        }
    }

    /// Multiplies a region by a light colour (used for set lighting / colour temperature).
    public mutating func grade(_ light: RGB, exposure: Float = 1) {
        for i in stride(from: 0, to: image.pixels.count, by: 4) {
            image.pixels[i] = min(1, image.pixels[i] * light.r * exposure); image.pixels[i + 1] = min(1, image.pixels[i + 1] * light.g * exposure)
            image.pixels[i + 2] = min(1, image.pixels[i + 2] * light.b * exposure)
        }
    }

    public mutating func draw(_ src: RGBAImage, scaleTo w: Int, _ h: Int, at ox: Int = 0, _ oy: Int = 0) {
        for y in 0..<h { let sy = min(src.height - 1, y * src.height / max(1, h)); guard oy + y >= 0, oy + y < image.height else { continue }
            for x in 0..<w { let sx = min(src.width - 1, x * src.width / max(1, w)); guard ox + x >= 0, ox + x < image.width else { continue }
                let s = src.index(sx, sy), d = image.index(ox + x, oy + y), a = src.pixels[s + 3]
                for c in 0..<3 { image.pixels[d + c] += (src.pixels[s + c] - image.pixels[d + c]) * a } } }
    }
}

/// Minimal 5×7 bitmap font for on-image captions (posters/titles have platform-quality text renderers;
/// this keeps the core able to label frames without any font dependency).
public enum PixelFont {
    static let glyphs: [Character: [UInt8]] = [
        "A": [14,17,17,31,17,17,17], "B": [30,17,17,30,17,17,30], "C": [14,17,16,16,16,17,14], "D": [30,17,17,17,17,17,30],
        "E": [31,16,16,30,16,16,31], "F": [31,16,16,30,16,16,16], "G": [14,17,16,23,17,17,15], "H": [17,17,17,31,17,17,17],
        "I": [14,4,4,4,4,4,14], "J": [7,2,2,2,2,18,12], "K": [17,18,20,24,20,18,17], "L": [16,16,16,16,16,16,31],
        "M": [17,27,21,21,17,17,17], "N": [17,17,25,21,19,17,17], "O": [14,17,17,17,17,17,14], "P": [30,17,17,30,16,16,16],
        "Q": [14,17,17,17,21,18,13], "R": [30,17,17,30,20,18,17], "S": [15,16,16,14,1,1,30], "T": [31,4,4,4,4,4,4],
        "U": [17,17,17,17,17,17,14], "V": [17,17,17,17,17,10,4], "W": [17,17,17,21,21,21,10], "X": [17,17,10,4,10,17,17],
        "Y": [17,17,10,4,4,4,4], "Z": [31,1,2,4,8,16,31], "0": [14,17,19,21,25,17,14], "1": [4,12,4,4,4,4,14],
        "2": [14,17,1,2,4,8,31], "3": [30,1,1,14,1,1,30], "4": [2,6,10,18,31,2,2], "5": [31,16,30,1,1,17,14],
        "6": [6,8,16,30,17,17,14], "7": [31,1,2,4,8,8,8], "8": [14,17,17,14,17,17,14], "9": [14,17,17,15,1,2,12],
        ":": [0,12,12,0,12,12,0], ".": [0,0,0,0,0,12,12], "-": [0,0,0,31,0,0,0], "+": [0,4,4,31,4,4,0], "'": [4,4,8,0,0,0,0],
        "!": [4,4,4,4,4,0,4], "?": [14,17,1,2,4,0,4], ",": [0,0,0,0,12,4,8], "&": [12,18,20,8,21,18,13], "/": [1,1,2,4,8,16,16], " ": [0,0,0,0,0,0,0],
    ]
    public static func width(_ text: String, scale: Int) -> Int { text.count * 6 * scale }
    public static func draw(_ text: String, into img: inout RGBAImage, x: Int, y: Int, scale: Int, color: RGB) {
        var cx = x
        for ch in text.uppercased() {
            let rows = glyphs[ch] ?? glyphs["?"]!
            for (ry, bits) in rows.enumerated() {
                for bx in 0..<5 where bits & (1 << (4 - bx)) != 0 {
                    for sy in 0..<scale { for sx in 0..<scale {
                        let px = cx + bx * scale + sx, py = y + ry * scale + sy
                        if px >= 0, py >= 0, px < img.width, py < img.height { img.set(px, py, (color.r, color.g, color.b, 1)) }
                    } }
                }
            }
            cx += 6 * scale
        }
    }
}
