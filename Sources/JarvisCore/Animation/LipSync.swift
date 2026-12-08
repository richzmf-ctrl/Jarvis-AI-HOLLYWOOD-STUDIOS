import Foundation

/// PCM audio in memory (mono, Float).
public struct AudioClip: Sendable {
    public var samples: [Float]
    public var sampleRate: Int
    public var duration: Double { Double(samples.count) / Double(sampleRate) }
    public init(samples: [Float], sampleRate: Int) { self.samples = samples; self.sampleRate = sampleRate }

    /// Reads RIFF/WAVE (PCM 8/16/24/32-bit or IEEE float), mixing to mono.
    public static func wav(_ data: Data) throws -> AudioClip {
        let b = [UInt8](data)
        func u32(_ o: Int) -> Int { Int(b[o]) | Int(b[o+1]) << 8 | Int(b[o+2]) << 16 | Int(b[o+3]) << 24 }
        func u16(_ o: Int) -> Int { Int(b[o]) | Int(b[o+1]) << 8 }
        guard b.count > 44, String(decoding: b[0..<4], as: UTF8.self) == "RIFF", String(decoding: b[8..<12], as: UTF8.self) == "WAVE" else { throw MediaFormatError.notWAV }
        var o = 12, fmt = 1, ch = 1, sr = 44100, bits = 16
        var pcm: ArraySlice<UInt8>?
        while o + 8 <= b.count {
            let id = String(decoding: b[o..<o+4], as: UTF8.self); var size = u32(o + 4)
            if o + 8 + size > b.count { size = b.count - o - 8 }   // streaming writers (e.g. espeak to pipe) leave 0xFFFFFFFF
            if id == "fmt " { fmt = u16(o + 8); ch = u16(o + 10); sr = u32(o + 12); bits = u16(o + 22); if fmt == 0xFFFE { fmt = u16(o + 32) } }
            if id == "data" { pcm = b[(o + 8)..<(o + 8 + size)] }
            o += 8 + size + (size & 1)
        }
        guard let p = pcm, ch > 0 else { throw MediaFormatError.notWAV }
        let bps = bits / 8, frames = p.count / (bps * ch)
        var out = [Float](repeating: 0, count: frames)
        let base = p.startIndex
        for f in 0..<frames {
            var acc: Float = 0
            for c in 0..<ch {
                let i = base + (f * ch + c) * bps
                switch (fmt, bits) {
                case (3, 32): acc += Float(bitPattern: UInt32(b[i]) | UInt32(b[i+1]) << 8 | UInt32(b[i+2]) << 16 | UInt32(b[i+3]) << 24)
                case (_, 16): acc += Float(Int16(bitPattern: UInt16(b[i]) | UInt16(b[i+1]) << 8)) / 32768
                case (_, 24): acc += Float((Int32(b[i]) << 8 | Int32(b[i+1]) << 16 | Int32(b[i+2]) << 24) >> 8) / 8_388_608
                case (_, 32): acc += Float(Int32(bitPattern: UInt32(b[i]) | UInt32(b[i+1]) << 8 | UInt32(b[i+2]) << 16 | UInt32(b[i+3]) << 24)) / 2_147_483_648
                case (_, 8): acc += (Float(b[i]) - 128) / 128
                default: break
                }
            }
            out[f] = acc / Float(ch)
        }
        return AudioClip(samples: out, sampleRate: sr)
    }

    public func resampled(to rate: Int) -> AudioClip {
        guard rate != sampleRate, !samples.isEmpty else { return self }
        let n = Int(Double(samples.count) * Double(rate) / Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let x = Double(i) * Double(sampleRate) / Double(rate); let i0 = Int(x), t = Float(x - Double(i0))
            out[i] = samples[min(i0, samples.count - 1)] * (1 - t) + samples[min(i0 + 1, samples.count - 1)] * t
        }
        return AudioClip(samples: out, sampleRate: rate)
    }
}

public enum MediaFormatError: Error, CustomStringConvertible { case notWAV
    public var description: String { "not a readable WAV file" } }

/// Preston-Blair-style mouth shapes.
public enum Viseme: String, Codable, CaseIterable, Sendable {
    case rest, AI, E, O, U, MBP, FV, L, WQ, etc, TH
    /// (jaw open 0…1, mouth width 0…1, lip rounding 0…1, teeth visible)
    public var shape: (open: Double, width: Double, round: Double, teeth: Bool) {
        switch self {
        case .rest: return (0, 0.5, 0, false)
        case .AI: return (0.9, 0.7, 0.1, true)
        case .E: return (0.45, 0.9, 0, true)
        case .O: return (0.7, 0.4, 0.85, false)
        case .U: return (0.35, 0.25, 1, false)
        case .MBP: return (0, 0.45, 0.2, false)
        case .FV: return (0.15, 0.6, 0, true)
        case .L: return (0.5, 0.6, 0.1, true)
        case .WQ: return (0.3, 0.2, 1, false)
        case .etc: return (0.35, 0.6, 0.1, true)
        case .TH: return (0.25, 0.6, 0, true)
        }
    }
}

/// Rule-based English grapheme → viseme conversion (no dictionary needed; works offline for any word).
public enum Phonemizer {
    static let digraphs: [(String, Viseme)] = [
        ("igh", .AI), ("ough", .O), ("tion", .etc), ("th", .TH), ("sh", .etc), ("ch", .etc), ("ph", .FV), ("wh", .WQ), ("ng", .etc),
        ("ee", .E), ("ea", .E), ("oo", .U), ("ou", .O), ("ow", .O), ("oa", .O), ("ai", .AI), ("ay", .E), ("oi", .O), ("oy", .O),
        ("qu", .WQ), ("ck", .etc), ("ll", .L),
    ]
    public static func visemes(for word: String) -> [Viseme] {
        let w = Array(word.lowercased().filter { $0.isLetter || $0 == "'" })
        var out: [Viseme] = [], i = 0
        while i < w.count {
            var matched = false
            for (g, v) in digraphs where i + g.count <= w.count && String(w[i..<(i + g.count)]) == g {
                out.append(v); i += g.count; matched = true; break
            }
            if matched { continue }
            let c = w[i]
            switch c {
            case "a": out.append(.AI); case "e": if !(i == w.count - 1 && w.count > 2) { out.append(.E) }   // silent final e
            case "i": out.append(.AI); case "o": out.append(.O); case "u": out.append(.U); case "y": out.append(i == 0 ? .etc : .E)
            case "m", "b", "p": out.append(.MBP); case "f", "v": out.append(.FV); case "l": out.append(.L)
            case "w", "q": out.append(.WQ); case "r": out.append(.U)
            case "'": break
            default: out.append(.etc)
            }
            i += 1
        }
        return out.isEmpty ? [.etc] : out
    }
    public static func syllables(_ word: String) -> Int {
        let w = word.lowercased().filter(\.isLetter)
        var count = 0, prevVowel = false
        for c in w { let v = "aeiouy".contains(c); if v && !prevVowel { count += 1 }; prevVowel = v }
        let chars = Array(w)
        if chars.count > 2, chars.last == "e", count > 1, !w.hasSuffix("le"), !"aeiouy".contains(chars[chars.count - 2]) { count -= 1 }
        return max(1, count)
    }
}

public struct SpeechAnalysis: Sendable {
    public var frameRate: Double            // envelope frames per second
    public var envelope: [Double]           // 0…1 normalised RMS
    public var voiced: [(start: Double, end: Double)]
    public var duration: Double

    public static func analyse(_ clip: AudioClip, frameRate: Double = 100) -> SpeechAnalysis {
        let hop = max(1, Int(Double(clip.sampleRate) / frameRate))
        let n = clip.samples.count / hop
        var env = [Double](repeating: 0, count: n)
        for f in 0..<n {
            var s: Float = 0
            for i in (f * hop)..<min(clip.samples.count, (f + 1) * hop) { s += clip.samples[i] * clip.samples[i] }
            env[f] = Double(sqrt(s / Float(hop)))
        }
        let sorted = env.sorted()
        let p95 = sorted.isEmpty ? 1 : max(1e-6, sorted[Int(Double(sorted.count - 1) * 0.95)])
        env = env.map { min(1, $0 / p95) }
        // Voice activity: hysteresis threshold, merge gaps < 80 ms, drop blips < 60 ms.
        var segs: [(Double, Double)] = []
        var on = false, start = 0
        for (i, v) in env.enumerated() {
            if !on && v > 0.12 { on = true; start = i } else if on && v < 0.06 { on = false; segs.append((Double(start) / frameRate, Double(i) / frameRate)) }
        }
        if on { segs.append((Double(start) / frameRate, Double(n) / frameRate)) }
        var merged: [(Double, Double)] = []
        for s in segs { if let l = merged.last, s.0 - l.1 < 0.08 { merged[merged.count - 1].1 = s.1 } else { merged.append(s) } }
        merged = merged.filter { $0.1 - $0.0 >= 0.06 }
        return SpeechAnalysis(frameRate: frameRate, envelope: env, voiced: merged.map { (start: $0.0, end: $0.1) }, duration: clip.duration)
    }
    public func level(at t: Double) -> Double {
        guard !envelope.isEmpty else { return 0 }
        let x = t * frameRate, i = Int(x)
        if i < 0 || i >= envelope.count - 1 { return i >= 0 && i < envelope.count ? envelope[i] : 0 }
        let f = x - Double(i); return envelope[i] * (1 - f) + envelope[i + 1] * f
    }
}

public struct MouthPose: Equatable, Sendable {
    public var viseme: Viseme; public var open: Double; public var width: Double; public var round: Double; public var teeth: Bool
    public static let rest = MouthPose(viseme: .rest, open: 0, width: 0.5, round: 0, teeth: false)
}

/// Audio-driven, text-informed lip-sync track for one line of dialogue.
public struct LipSyncTrack: Sendable {
    public struct Key: Sendable { public var time: Double; public var viseme: Viseme; public var wordStart: Bool }
    public var keys: [Key]
    public var analysis: SpeechAnalysis
    public var wordOnsets: [Double]

    public static func build(text: String, audio: AudioClip) -> LipSyncTrack {
        let a = SpeechAnalysis.analyse(audio)
        let words = text.split { !$0.isLetter && $0 != "'" }.map(String.init)
        guard !words.isEmpty else { return LipSyncTrack(keys: [], analysis: a, wordOnsets: []) }
        var segs = a.voiced.isEmpty ? [(start: 0.0, end: a.duration)] : a.voiced
        // More pauses than words: merge across the shortest gaps.
        while segs.count > words.count {
            var best = 0, gap = Double.infinity
            for i in 0..<(segs.count - 1) where segs[i + 1].start - segs[i].end < gap { gap = segs[i + 1].start - segs[i].end; best = i }
            segs[best] = (start: segs[best].start, end: segs[best + 1].end); segs.remove(at: best + 1)
        }
        let syl = words.map { Double(Phonemizer.syllables($0)) }
        // Dynamic programming: split words into contiguous groups, one per voiced segment, so each group's
        // syllable share best matches its segment's share of voiced time (pauses fall between words).
        let S = segs.count, W = words.count
        let segDur = segs.map { $0.end - $0.start }, totalDur = segDur.reduce(0, +), totalSyl = syl.reduce(0, +)
        var prefix = [0.0]; for x in syl { prefix.append(prefix.last! + x) }
        var cost = [[Double]](repeating: [Double](repeating: .infinity, count: W + 1), count: S + 1)
        var back = [[Int]](repeating: [Int](repeating: 0, count: W + 1), count: S + 1)
        cost[0][0] = 0
        for si in 1...S { for wEnd in si...W { for wStart in (si - 1)..<wEnd where cost[si - 1][wStart] < .infinity {
            let share = (prefix[wEnd] - prefix[wStart]) / totalSyl - segDur[si - 1] / totalDur
            let c = cost[si - 1][wStart] + share * share
            if c < cost[si][wEnd] { cost[si][wEnd] = c; back[si][wEnd] = wStart }
        } } }
        var groups: [Range<Int>] = [], wEnd = W
        for si in stride(from: S, through: 1, by: -1) { let ws = back[si][wEnd]; groups.insert(ws..<wEnd, at: 0); wEnd = ws }
        var keys: [Key] = [], onsets: [Double] = []
        for (gi, g) in groups.enumerated() {
            let seg = segs[gi], gSyl = g.reduce(0.0) { $0 + syl[$1] }
            var acc = 0.0
            for wi in g {
                let t0 = seg.start + (seg.end - seg.start) * acc / gSyl
                acc += syl[wi]
                let t1 = seg.start + (seg.end - seg.start) * acc / gSyl
                onsets.append(t0)
                let vis = Phonemizer.visemes(for: words[wi])
                for (k, v) in vis.enumerated() { keys.append(Key(time: t0 + (t1 - t0) * Double(k) / Double(vis.count), viseme: v, wordStart: k == 0)) }
            }
        }
        return LipSyncTrack(keys: keys, analysis: a, wordOnsets: onsets)
    }

    /// Mouth pose at time t (seconds from the start of the line). The audio envelope gates and scales the
    /// jaw so silence always closes the mouth and loud syllables open it wider.
    public func pose(at t: Double) -> MouthPose {
        let level = analysis.level(at: t)
        guard level > 0.05, let idx = keys.lastIndex(where: { $0.time <= t }) else { return .rest }
        let k = keys[idx]
        let next = idx + 1 < keys.count ? keys[idx + 1] : nil
        var s = k.viseme.shape
        if let n = next, n.time > k.time {   // coarticulation: blend toward the next shape in the last 40% of the key
            let f = (t - k.time) / (n.time - k.time)
            if f > 0.6 {
                let w = (f - 0.6) / 0.4, ns = n.viseme.shape
                s = (s.open + (ns.open - s.open) * w, s.width + (ns.width - s.width) * w, s.round + (ns.round - s.round) * w, s.teeth || ns.teeth)
            }
        }
        let gain = 0.35 + 0.65 * min(1, level * 1.2)
        let open = k.viseme == .MBP ? 0 : s.open * gain
        return MouthPose(viseme: k.viseme, open: open, width: s.width, round: s.round, teeth: s.teeth && open > 0.15)
    }
}

public enum Emotion: String, Codable, CaseIterable, Sendable {
    case neutral, happy, sad, angry, surprised, tender, nervous, determined
    /// (brow raise -1…1, brow angle -1…1 (inner up = +), smile -1…1, eye open 0.6…1.2)
    public var face: (brow: Double, browAngle: Double, smile: Double, eyes: Double) {
        switch self {
        case .neutral: return (0, 0, 0.05, 1)
        case .happy: return (0.25, 0, 0.7, 0.9)
        case .sad: return (0.1, 0.7, -0.5, 0.85)
        case .angry: return (-0.5, -0.8, -0.35, 0.95)
        case .surprised: return (0.9, 0.2, 0, 1.2)
        case .tender: return (0.2, 0.3, 0.35, 0.85)
        case .nervous: return (0.4, 0.5, -0.1, 1.05)
        case .determined: return (-0.25, -0.4, 0.1, 1)
        }
    }
}

/// Deterministic blink schedule (natural 2–6 s intervals, ~150 ms closures).
public struct BlinkSchedule: Sendable {
    public var times: [Double]
    public init(duration: Double, seed: UInt64) {
        var r = SplitMix64(seed: seed), t = 0.6 + r.unit() * 1.5, out: [Double] = []
        while t < duration { out.append(t); t += 2 + r.unit() * 4 }
        times = out
    }
    /// 0 = open, 1 = closed.
    public func closure(at t: Double) -> Double {
        for b in times where t >= b && t < b + 0.16 { let x = (t - b) / 0.16; return x < 0.4 ? x / 0.4 : 1 - (x - 0.4) / 0.6 }
        return 0
    }
}
