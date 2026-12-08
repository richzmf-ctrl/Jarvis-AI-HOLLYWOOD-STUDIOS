import Foundation
import AVFoundation
import Accelerate

/// Deterministic random numbers (same seed → same sound / same particle layout on every device).
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    mutating func signed() -> Float { Float(unit() * 2 - 1) }
}

/// One-shot sound effects synthesised on-device from oscillators and filtered noise.
/// No samples, no downloads, no network: every sound is maths, so it is free to use forever.
enum SoundEffects {
    enum Effect: String, CaseIterable, Identifiable, Codable {
        case whoosh = "Whoosh", impact = "Impact", punch = "Punch", splash = "Splash", explosion = "Explosion"
        case thunder = "Thunder", magic = "Magic Shimmer", riser = "Riser", heartbeat = "Heartbeat", laser = "Laser Blast"
        case swordClash = "Sword Clash", glassBreak = "Glass Break", engine = "Engine Rev", portal = "Portal Hum"
        case crowdCheer = "Crowd Cheer", whistle = "Referee Whistle", starterBeep = "Race Start Beep", bodyFall = "Body Fall"
        var id: String { rawValue }

        var defaultSeconds: Double {
            switch self {
            case .punch, .starterBeep: return 0.6
            case .impact, .laser, .bodyFall, .whistle: return 1.0
            case .whoosh, .swordClash, .glassBreak: return 1.2
            case .splash, .magic: return 2.0
            case .explosion, .thunder, .riser, .engine, .portal: return 3.5
            case .heartbeat, .crowdCheer: return 4.0
            }
        }
        var layer: AudioLayer { self == .crowdCheer ? .crowd : .sfx }
    }

    static let sampleRate: Double = 44_100

    /// Raw mono samples in −1…1, peak-normalised to −3 dBFS.
    static func samples(_ effect: Effect, seconds: Double? = nil, seed: UInt64 = 7) -> [Float] {
        let dur = max(0.1, seconds ?? effect.defaultSeconds)
        let frames = Int(dur * sampleRate)
        var out = [Float](repeating: 0, count: frames)
        var rng = SeededRandom(seed: seed &+ UInt64(effect.rawValue.unicodeScalars.reduce(0) { $0 &+ $1.value }))
        var lp: Float = 0, lp2: Float = 0, brown: Float = 0, hpPrev: Float = 0
        var phase = 0.0, phase2 = 0.0
        // Random grain onsets for sparkle / shard style effects.
        let grains: [(Double, Double, Double)] = (0..<40).map { _ in (rng.unit() * dur * 0.8, 1800 + rng.unit() * 4200, 6 + rng.unit() * 18) }
        let sr = sampleRate
        func sine(_ f: Double, _ t: Double) -> Float { Float(sin(2 * .pi * f * t)) }

        for i in 0..<frames {
            let t = Double(i) / sr
            let p = t / dur
            let n = rng.signed()
            brown = max(-1, min(1, brown + n * 0.02)) * 0.998
            var s: Float = 0
            switch effect {
            case .whoosh:
                let env = Float(pow(sin(.pi * min(1, p * 1.05)), 2))
                let a = 0.02 + 0.35 * env
                lp += a * (n - lp)
                s = lp * env * 1.4
            case .impact:
                let f = 40 + 80 * exp(-t * 18)
                phase += f / sr
                s = Float(sin(2 * .pi * phase) * exp(-t * 4.5)) + (t < 0.025 ? n * Float(1 - t / 0.025) : 0) + brown * Float(exp(-t * 3)) * 0.6
            case .punch:
                let f = 70 + 60 * exp(-t * 30)
                phase += f / sr
                lp += 0.3 * (n - lp)
                s = Float(sin(2 * .pi * phase) * exp(-t * 14)) + lp * Float(exp(-t * 40)) * 0.9
            case .splash:
                let hp = n - hpPrev; hpPrev = n
                lp += 0.25 * (hp - lp)
                let body = Float(exp(-t * 3.2) * (t < 0.02 ? t / 0.02 : 1))
                var drops: Float = 0
                for g in grains where t > g.0 && t < g.0 + 0.08 { drops += sine(g.1 * 0.5 * (1 + (t - g.0) * 6), t) * Float(exp(-(t - g.0) * 40)) * 0.25 }
                s = lp * body * 1.3 + drops
            case .explosion:
                lp += 0.06 * (n - lp)
                let env = Float((t < 0.012 ? t / 0.012 : 1) * exp(-t * 1.3))
                s = (brown * 1.8 + lp * 1.2) * env + sine(38, t) * Float(exp(-t * 1.0)) * 0.5
            case .thunder:
                lp += 0.04 * (n - lp)
                let crack = t < 0.15 ? n * Float(1 - t / 0.15) * 0.9 : 0
                let roll = Float(0.6 + 0.4 * sin(2 * .pi * 1.3 * t) * sin(2 * .pi * 0.43 * t))
                s = crack + (brown * 2 + lp) * roll * Float(exp(-t * 0.9))
            case .magic:
                var b: Float = 0
                for g in grains where t > g.0 { b += sine(g.1, t) * Float(exp(-(t - g.0) * g.2)) }
                lp += 0.4 * (n - lp)
                s = b * 0.25 + (n - lp) * 0.04 * Float(1 - p)
            case .riser:
                let f = 180 + 1400 * p * p
                phase += f / sr
                lp += Float(0.02 + 0.5 * p) * (n - lp)
                s = (Float(sin(2 * .pi * phase)) * 0.5 + lp * 0.8) * Float(p * p)
            case .heartbeat:
                let beat = t.truncatingRemainder(dividingBy: 0.95)
                func thump(_ x: Double) -> Float { x >= 0 && x < 0.18 ? Float(sin(2 * .pi * 48 * x) * exp(-x * 26)) : 0 }
                s = thump(beat) + thump(beat - 0.27) * 0.7
            case .laser:
                let f = 2200 * exp(-t * 6) + 180
                phase += f / sr
                s = Float(sin(2 * .pi * phase)) * Float(exp(-t * 3)) + Float(sin(2 * .pi * phase * 1.5)) * 0.3 * Float(exp(-t * 5))
            case .swordClash:
                var b: Float = 0
                for (k, f) in [2093.0, 3151.0, 4417.0, 5870.0, 7240.0].enumerated() { b += sine(f, t) * Float(exp(-t * (3 + Double(k) * 1.5))) }
                s = b * 0.35 + (t < 0.01 ? n : 0)
            case .glassBreak:
                var b: Float = 0
                for g in grains where t > g.0 * 0.4 { b += sine(g.1 * 1.4, t) * Float(exp(-(t - g.0 * 0.4) * g.2 * 1.5)) }
                let hp = n - hpPrev; hpPrev = n
                s = b * 0.2 + hp * Float(exp(-t * 9)) * 0.6
            case .engine:
                let f = 38 + 90 * sin(.pi * min(1, p * 1.2))
                phase += f / sr
                let saw = Float(phase.truncatingRemainder(dividingBy: 1) * 2 - 1)
                lp += 0.08 * (saw - lp)
                lp2 += 0.02 * (n - lp2)
                s = lp * 1.4 + lp2 * 2
            case .portal:
                phase += (60 + 6 * sin(2 * .pi * 0.7 * t)) / sr
                phase2 += 90.5 / sr
                lp += 0.01 * (n - lp)
                let swell = Float(min(1, t / 0.6) * min(1, (dur - t) / 0.6))
                s = (Float(sin(2 * .pi * phase)) * 0.5 + Float(sin(2 * .pi * phase2)) * 0.3 + lp * 6) * swell
            case .crowdCheer:
                lp += 0.08 * (n - lp)
                let swell = Float(min(1, t / 0.8) * (0.7 + 0.3 * sin(2 * .pi * 0.5 * t)) * min(1, (dur - t) / 1.0))
                s = (lp * 1.6 + sine(220 + Double(lp2) * 300, t) * 0.03) * swell
                lp2 += 0.001 * (n - lp2)
            case .whistle:
                let trill = 2750 + 180 * sin(2 * .pi * 28 * t)
                phase += trill / sr
                let env = Float(min(1, t / 0.03) * min(1, (dur - t) / 0.08))
                s = Float(sin(2 * .pi * phase)) * env * 0.8 + n * 0.05 * env
            case .starterBeep:
                s = t < 0.35 ? sine(1046.5, t) * Float(min(1, (0.35 - t) / 0.02)) : 0
            case .bodyFall:
                lp += 0.05 * (n - lp)
                let thud = Float(exp(-t * 12)) * (sine(60, t) + lp * 1.5)
                let second = t > 0.18 ? Float(exp(-(t - 0.18) * 16)) * (sine(75, t) + lp) * 0.5 : 0
                s = thud + second
            }
            out[i] = s
        }
        var peak: Float = 0
        vDSP_maxmgv(out, 1, &peak, vDSP_Length(frames))
        if peak > 0 { out = vDSP.multiply(Float(pow(10, -3.0 / 20)) / peak, out) }
        // 5 ms fade-out to avoid clicks.
        let fade = min(frames, Int(0.005 * sr))
        for k in 0..<fade { out[frames - 1 - k] *= Float(k) / Float(max(1, fade)) }
        return out
    }

    static func render(_ effect: Effect, seconds: Double? = nil, seed: UInt64 = 7, to url: URL) throws {
        try writeM4A(samples(effect, seconds: seconds, seed: seed), sampleRate: sampleRate, to: url)
    }

    static func writeM4A(_ samples: [Float], sampleRate: Double, to url: URL) throws {
        let frames = samples.count
        guard frames > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return }
        buffer.frameLength = AVAudioFrameCount(frames)
        samples.withUnsafeBufferPointer { ptr in buffer.floatChannelData![0].update(from: ptr.baseAddress!, count: frames) }
        try? FileManager.default.removeItem(at: url)
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate,
                                                                 AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 160_000])
        try file.write(from: buffer)
    }

    /// Suggests effects from the words in a shot's action line (the director can change them).
    static func suggested(for text: String) -> [Effect] {
        let s = text.lowercased()
        var out: [Effect] = []
        let map: [(String, Effect)] = [("dive", .splash), ("splash", .splash), ("swim", .splash), ("punch", .punch), ("hit", .impact),
                                       ("crash", .impact), ("explo", .explosion), ("thunder", .thunder), ("storm", .thunder), ("magic", .magic),
                                       ("spell", .magic), ("portal", .portal), ("sword", .swordClash), ("glass", .glassBreak), ("car ", .engine),
                                       ("engine", .engine), ("cheer", .crowdCheer), ("crowd", .crowdCheer), ("whistle", .whistle),
                                       ("start", .starterBeep), ("heart", .heartbeat), ("laser", .laser), ("fall", .bodyFall), ("run", .whoosh), ("rush", .whoosh)]
        for (k, e) in map where s.contains(k) && !out.contains(e) { out.append(e) }
        return Array(out.prefix(3))
    }
}
