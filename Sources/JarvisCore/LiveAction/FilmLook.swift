import Foundation

/// A cinematic grade ("look") as colour maths that runs everywhere: exposure, white balance, filmic contrast,
/// black lift, highlight roll-off, split toning and skin-protected saturation — baked into a 3D LUT for the GPU —
/// plus the optical finishing parameters (halation, bloom, grain, vignette, letterbox, background defocus).
public struct FilmLook: Codable, Equatable, Sendable {
    public var name: String
    public var exposure: Double = 0          // stops
    public var warmth: Double = 0            // -1 (cool) … +1 (warm)
    public var contrast: Double = 1          // filmic S-curve strength (1 = gentle)
    public var pivot: Double = 0.42
    public var fade: Double = 0              // black lift 0…0.1
    public var shoulder: Double = 0.85       // highlight roll-off start
    public var saturation: Double = 1
    public var skinProtect: Double = 0.7     // 0…1, keeps skin hues near natural saturation
    public var shadowTint: [Double] = [0, 0, 0]     // added in shadows (RGB offsets)
    public var highlightTint: [Double] = [0, 0, 0]  // added in highlights
    public var halation: Double = 0          // red-orange glow around highlights 0…1
    public var bloom: Double = 0
    public var grain: Double = 0             // 0…1
    public var vignette: Double = 0          // 0…1
    public var aspect: Double = 2.39         // letterbox target (0 = none)
    public var defocus: Double = 0.6         // background blur for composited plates 0…1

    public init(name: String) { self.name = name }

    public static let natural: FilmLook = { var l = FilmLook(name: "Natural"); l.aspect = 0; l.defocus = 0.3; return l }()

    /// Prestige streaming drama: warm golden highlights, soft lifted blacks, gentle teal shadows, rich skin.
    public static let prestigeDrama: FilmLook = {
        var l = FilmLook(name: "Prestige Drama")
        l.warmth = 0.35; l.contrast = 1.25; l.fade = 0.035; l.saturation = 0.92; l.skinProtect = 0.8
        l.shadowTint = [-0.025, 0.01, 0.035]; l.highlightTint = [0.035, 0.015, -0.03]
        l.halation = 0.35; l.bloom = 0.2; l.grain = 0.25; l.vignette = 0.35; l.defocus = 0.75
        return l
    }()

    public static let goldenHour: FilmLook = {
        var l = FilmLook(name: "Golden Hour")
        l.warmth = 0.7; l.exposure = 0.1; l.contrast = 1.15; l.fade = 0.03; l.saturation = 1.0
        l.shadowTint = [0.0, -0.005, 0.02]; l.highlightTint = [0.05, 0.025, -0.04]
        l.halation = 0.5; l.bloom = 0.35; l.grain = 0.2; l.vignette = 0.3; l.defocus = 0.8
        return l
    }()

    public static let nightNoir: FilmLook = {
        var l = FilmLook(name: "Night Noir")
        l.warmth = -0.3; l.exposure = -0.2; l.contrast = 1.45; l.fade = 0.02; l.saturation = 0.75
        l.shadowTint = [-0.03, 0.005, 0.05]; l.highlightTint = [0.03, 0.01, -0.01]
        l.halation = 0.45; l.bloom = 0.25; l.grain = 0.35; l.vignette = 0.5; l.defocus = 0.8
        return l
    }()

    public static let presets: [FilmLook] = [.prestigeDrama, .goldenHour, .nightNoir, .natural]

    // MARK: colour maths (display-referred Rec.709/sRGB values 0…1)
    static func toLinear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    static func toDisplay(_ v: Double) -> Double { v <= 0.0031308 ? v * 12.92 : 1.055 * pow(max(0, v), 1 / 2.4) - 0.055 }
    static func luma(_ c: [Double]) -> Double { 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2] }

    /// Filmic S-curve with fixed end points (0→0, 1→1).
    func curve(_ x: Double) -> Double {
        let k = 4 * contrast
        func s(_ v: Double) -> Double { 1 / (1 + exp(-k * (v - pivot))) }
        let lo = s(0), hi = s(1)
        var y = (s(x) - lo) / (hi - lo)
        if y > shoulder { let room = 1 - shoulder, over = (y - shoulder) / room; y = shoulder + room * (1 - exp(-1.5 * over)) / (1 - exp(-1.5)) }
        return min(1, max(0, y))
    }

    /// Hue in degrees and a 0…1 weight for skin hues (≈ 5°–45°, moderate saturation).
    static func skinWeight(_ c: [Double]) -> Double {
        let mx = c.max()!, mn = c.min()!, d = mx - mn
        guard d > 1e-4, mx > 0.08 else { return 0 }
        var h: Double
        if mx == c[0] { h = 60 * (((c[1] - c[2]) / d).truncatingRemainder(dividingBy: 6)) }
        else if mx == c[1] { h = 60 * ((c[2] - c[0]) / d + 2) }
        else { h = 60 * ((c[0] - c[1]) / d + 4) }
        if h < 0 { h += 360 }
        let s = d / mx
        let hueW = max(0, 1 - abs(h - 25) / 22), satW = s > 0.12 && s < 0.75 ? 1.0 : 0.3
        return hueW * satW
    }

    public func apply(_ rgb: (Double, Double, Double)) -> (Double, Double, Double) {
        var c = [rgb.0, rgb.1, rgb.2].map { Self.toLinear(min(1, max(0, $0))) * pow(2, exposure) }
        c[0] *= 1 + warmth * 0.08; c[2] *= 1 - warmth * 0.08; c[1] *= 1 + warmth * 0.015
        c = c.map { Self.toDisplay(min(1, $0)) }
        // Contrast on luminance, preserving chroma ratios (avoids hue shifts in saturated colours).
        let L = Self.luma(c), L2 = curve(L)
        c = L > 1e-5 ? c.map { min(1, $0 * L2 / L) } : [L2, L2, L2]
        // Split toning.
        let ws = pow(1 - L2, 2), wh = pow(L2, 2)
        for i in 0..<3 { c[i] += shadowTint[i] * ws + highlightTint[i] * wh }
        // Saturation with skin protection.
        let sk = Self.skinWeight(c) * skinProtect
        let sat = saturation * (1 - sk) + max(saturation, 1.0) * sk
        let Ls = Self.luma(c)
        c = c.map { Ls + ($0 - Ls) * sat }
        // Black lift.
        c = c.map { fade + $0 * (1 - fade) }
        return (min(1, max(0, c[0])), min(1, max(0, c[1])), min(1, max(0, c[2])))
    }

    /// RGBA float cube (red fastest, then green, then blue) for Core Image's CIColorCube.
    public func lut(size n: Int = 33) -> [Float] {
        var out = [Float](); out.reserveCapacity(n * n * n * 4)
        let d = Double(n - 1)
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            let o = apply((Double(r) / d, Double(g) / d, Double(b) / d))
            out += [Float(o.0), Float(o.1), Float(o.2), 1]
        } } }
        return out
    }
}
