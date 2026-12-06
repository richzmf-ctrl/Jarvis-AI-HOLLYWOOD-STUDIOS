import Foundation

/// Procedural sound design: footsteps on the right surface, rain, wind, fire crackle, explosions, magic, portal hum,
/// thunder and ambience, mixed to the recipe's timeline. All synthesised on device — no samples required.
public enum SFXSynth {
    public static let rate = 44100

    struct Noise { var s: UInt64; mutating func next() -> Float { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Float(Int64(bitPattern: s) % 1_000_000) / 1_000_000 } }

    static func add(_ buf: inout [Float], at t: Double, _ samples: [Float], gain: Float) {
        let o = Int(t * Double(rate))
        for (k, v) in samples.enumerated() where o + k >= 0 && o + k < buf.count { buf[o + k] += v * gain }
    }

    /// Short filtered-noise thump with a surface-dependent brightness.
    public static func footstep(surface: WorldRecipe.Terrain, run: Bool, seed: UInt64) -> [Float] {
        var n = Noise(s: seed | 1), lp: Float = 0
        let len = Int(0.16 * Double(rate))
        let bright: Float = surface == .snowfield ? 0.5 : (surface == .city || surface == .interior ? 0.35 : (surface == .desert || surface == .beach ? 0.6 : 0.25))
        return (0..<len).map { k in
            let tt = Float(k) / Float(rate)
            lp += (n.next() - lp) * bright
            let thump = sin(2 * .pi * 70 * tt) * exp(-tt * 40)
            return (lp * 0.9 + thump * 0.8) * exp(-tt * (run ? 30 : 22)) * (run ? 1.2 : 0.8)
        }
    }

    public static func explosion(seed: UInt64) -> [Float] {
        var n = Noise(s: seed | 3), lp: Float = 0, lp2: Float = 0
        let len = Int(3.2 * Double(rate))
        return (0..<len).map { k in
            let tt = Float(k) / Float(rate)
            let cut = max(0.01, 0.35 * exp(-tt * 1.6))
            lp += (n.next() - lp) * cut; lp2 += (lp - lp2) * cut
            let boom = sin(2 * .pi * (48 - tt * 10) * tt) * exp(-tt * 2.2)
            return (lp2 * 2.4 + boom * 1.1) * min(1, tt * 200) * exp(-tt * 0.9)
        }
    }

    public static func thunder(seed: UInt64) -> [Float] {
        var n = Noise(s: seed | 5), lp: Float = 0
        let len = Int(4.0 * Double(rate))
        return (0..<len).map { k in
            let tt = Float(k) / Float(rate)
            lp += (n.next() - lp) * 0.04
            let rumble = 1 + 0.6 * sin(2 * .pi * 3.1 * tt) * sin(2 * .pi * 0.7 * tt)
            return lp * 3.2 * rumble * min(1, tt * 30) * exp(-tt * 0.8)
        }
    }

    public static func whoosh(seed: UInt64, duration: Double = 0.6) -> [Float] {
        var n = Noise(s: seed | 7), bp: Float = 0, lp: Float = 0
        let len = Int(duration * Double(rate))
        return (0..<len).map { k in
            let u = Float(k) / Float(len)
            let c = 0.05 + 0.4 * sin(.pi * u)
            lp += (n.next() - lp) * c; bp = lp - bp * 0.3
            return bp * sin(.pi * u) * 0.9
        }
    }

    /// Renders the full soundtrack (effects + ambience + footsteps) for a recipe.
    public static func render(_ r: WorldRecipe) -> AudioClip {
        let n = Int(r.duration * Double(rate))
        var out = [Float](repeating: 0, count: n)
        var noise = Noise(s: r.seed | 9)
        // Continuous beds
        var lpWind: Float = 0, lpRain: Float = 0, lpFire: Float = 0
        let hasRain = r.effects.contains { $0.kind == .rain }, rainI = Float(r.effects.first { $0.kind == .rain }?.intensity ?? 0)
        let wind: Float = r.terrain == .mountains || r.terrain == .snowfield || r.weather == .storm ? 0.22 : (r.terrain == .desert || r.terrain == .beach ? 0.14 : 0.06)
        let fires = r.effects.filter { $0.kind == .fire }
        let magic = r.effects.filter { $0.kind == .magic || $0.kind == .portal || $0.kind == .energyBeam }
        let night = r.time == .night
        for k in 0..<n {
            let t = Double(k) / Double(rate), tf = Float(t)
            var s: Float = 0
            let w = noise.next()
            lpWind += (w - lpWind) * (0.004 + 0.003 * sin(tf * 0.4))
            s += lpWind * wind * (1.6 + 0.6 * sin(tf * 0.3))
            if r.water || r.terrain == .beach { s += lpWind * 0.12 * (1 + sin(tf * 0.5 * 2 * .pi / 6)) }
            if hasRain { lpRain += (noise.next() - lpRain) * 0.55; s += (noise.next() - lpRain) * 0.07 * rainI }
            for f in fires where t >= f.start && t <= f.end {
                lpFire += (noise.next() - lpFire) * 0.08
                s += lpFire * 0.18 * Float(f.intensity)
                if noise.next() > 0.9994 { s += (noise.next() > 0 ? 0.6 : -0.6) * Float(f.intensity) }   // crackle
            }
            for m in magic where t >= m.start && t <= m.end {
                let base: Float = m.kind == .portal ? 55 : (m.kind == .energyBeam ? 220 : 660)
                s += 0.05 * Float(m.intensity) * (sin(2 * .pi * base * tf) + 0.5 * sin(2 * .pi * base * 1.5 * tf + sin(tf * 3)) + 0.3 * sin(2 * .pi * base * 2.01 * tf))
            }
            if night && !hasRain && r.terrain != .city && r.terrain != .interior {   // crickets
                let chirp = sin(2 * .pi * 4300 * tf) * max(0, sin(2 * .pi * 18 * tf)) * (sin(tf * 2 * .pi * 0.8) > 0.3 ? 1 : 0)
                s += chirp * 0.012
            }
            if r.terrain == .city { s += lpWind * 0.15 + sin(2 * .pi * 60 * tf) * 0.004 }
            out[k] = s
        }
        // One-shots
        for e in r.effects {
            switch e.kind {
            case .explosion: add(&out, at: e.start, explosion(seed: r.seed), gain: Float(e.intensity) * 0.9)
            case .lightning: var t = e.start + 2; while t < min(r.duration, e.end) { add(&out, at: t + 0.4, thunder(seed: UInt64(t * 100)), gain: 0.6); t += 5.5 }
            case .magic, .portal: add(&out, at: e.start, whoosh(seed: r.seed &+ 11, duration: 1.2), gain: 0.6)
            default: break
            }
        }
        let ch = Choreographer(recipe: r)
        for i in r.characters.indices {
            for (k, step) in ch.footsteps(i).enumerated() { add(&out, at: step.time, footstep(surface: r.terrain, run: step.run, seed: UInt64(i * 1000 + k + 1)), gain: 0.5) }
        }
        for c in r.camera where c.shot == .orbit || c.shot == .crane { add(&out, at: c.start, whoosh(seed: UInt64(c.start * 10) + 1), gain: 0.25) }
        // Normalise to -1 dBFS peak with a soft limiter.
        let peak = out.map { abs($0) }.max() ?? 1
        let g: Float = peak > 0 ? 0.89 / peak : 1
        return AudioClip(samples: out.map { tanh($0 * g * 1.1) / tanh(1.1) }, sampleRate: rate)
    }
}
