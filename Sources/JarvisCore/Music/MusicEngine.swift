import Foundation

/// Local, deterministic music composition and synthesis. Produces real WAV audio and Standard MIDI files.
/// Everything is generated from scratch (no samples), so the output is original to the project.
public enum MusicMood: String, Codable, CaseIterable, Sendable {
    case romantic, christmas, horror, fantasy, superhero, action, ambient, openingTheme, closingCredits, mystery, sciFi, summer
}

public enum Instrument: String, Codable, CaseIterable, Sendable {
    case piano, strings, celesta, bass, choir, brass, drone, pluck, synthPad, kick, snare, hat, jingle, timpani
    var isPercussion: Bool { [.kick, .snare, .hat, .jingle, .timpani].contains(self) }
    /// General MIDI program (0-based) used in MIDI export.
    var gmProgram: UInt8 {
        switch self {
        case .piano: return 0; case .strings: return 48; case .celesta: return 8; case .bass: return 32; case .choir: return 52
        case .brass: return 61; case .drone: return 95; case .pluck: return 45; case .synthPad: return 88
        default: return 0
        }
    }
    var gmDrum: UInt8 { switch self { case .kick: return 36; case .snare: return 38; case .hat: return 42; case .jingle: return 83; case .timpani: return 41; default: return 0 } }
}

public struct Note: Codable, Equatable, Sendable {
    public var pitch: Int          // MIDI note number
    public var start: Double       // beats
    public var length: Double      // beats
    public var velocity: Double    // 0…1
}

public struct ScoreTrack: Codable, Equatable, Sendable {
    public var name: String
    public var instrument: Instrument
    public var notes: [Note]
    public var gain: Double
    public var pan: Double         // -1 … 1
    public var muted: Bool = false
}

public struct Score: Codable, Equatable, Sendable {
    public var title: String
    public var mood: MusicMood
    public var tempo: Double
    public var beatsPerBar: Int
    public var keyRoot: Int
    public var scaleName: String
    public var tracks: [ScoreTrack]
    public var sections: [String]
    public var leitmotif: [Int]    // scale-degree motif, reusable for a character
    public var lengthBeats: Double
    public var seconds: Double { lengthBeats * 60 / tempo }
}

public struct CompositionRequest: Codable, Equatable, Sendable {
    public var title: String
    public var mood: MusicMood
    public var durationSeconds: Double
    public var seed: UInt64
    public var tempo: Double?
    public var instruments: [Instrument]?
    public var leitmotif: [Int]?          // pass a character's motif to reuse it
    public var loopable: Bool
    public init(title: String, mood: MusicMood, durationSeconds: Double, seed: UInt64 = 1, tempo: Double? = nil,
                instruments: [Instrument]? = nil, leitmotif: [Int]? = nil, loopable: Bool = false) {
        self.title = title; self.mood = mood; self.durationSeconds = durationSeconds; self.seed = seed; self.tempo = tempo
        self.instruments = instruments; self.leitmotif = leitmotif; self.loopable = loopable
    }
}

public enum Composer {
    struct Style { var tempo: Double; var root: Int; var scale: [Int]; var scaleName: String; var progression: [Int]; var lead: Instrument
        var harmony: Instrument; var bass: Instrument; var perc: [Instrument]; var arpeggio: Bool; var leadDensity: Double }

    static let major = [0, 2, 4, 5, 7, 9, 11], minor = [0, 2, 3, 5, 7, 8, 10], harmonicMinor = [0, 2, 3, 5, 7, 8, 11],
               dorian = [0, 2, 3, 5, 7, 9, 10], phrygian = [0, 1, 3, 5, 7, 8, 10], lydian = [0, 2, 4, 6, 7, 9, 11], mixolydian = [0, 2, 4, 5, 7, 9, 10]

    static func style(_ m: MusicMood) -> Style {
        switch m {
        case .romantic: return Style(tempo: 72, root: 62, scale: major, scaleName: "D major", progression: [0, 5, 3, 4], lead: .piano, harmony: .strings, bass: .bass, perc: [], arpeggio: true, leadDensity: 0.55)
        case .christmas: return Style(tempo: 104, root: 67, scale: major, scaleName: "G major", progression: [0, 3, 4, 0, 5, 1, 4, 0], lead: .celesta, harmony: .strings, bass: .pluck, perc: [.jingle], arpeggio: true, leadDensity: 0.7)
        case .horror: return Style(tempo: 60, root: 50, scale: phrygian, scaleName: "D phrygian", progression: [0, 1, 0, 5], lead: .strings, harmony: .drone, bass: .drone, perc: [.timpani], arpeggio: false, leadDensity: 0.25)
        case .fantasy: return Style(tempo: 88, root: 64, scale: lydian, scaleName: "E lydian", progression: [0, 1, 4, 3], lead: .celesta, harmony: .choir, bass: .strings, perc: [], arpeggio: true, leadDensity: 0.6)
        case .superhero: return Style(tempo: 120, root: 60, scale: mixolydian, scaleName: "C mixolydian", progression: [0, 6, 3, 4], lead: .brass, harmony: .strings, bass: .bass, perc: [.kick, .snare, .timpani], arpeggio: false, leadDensity: 0.65)
        case .action: return Style(tempo: 140, root: 57, scale: harmonicMinor, scaleName: "A harmonic minor", progression: [0, 5, 6, 4], lead: .strings, harmony: .brass, bass: .bass, perc: [.kick, .snare, .hat], arpeggio: true, leadDensity: 0.7)
        case .ambient: return Style(tempo: 66, root: 60, scale: major, scaleName: "C major", progression: [0, 3, 5, 3], lead: .synthPad, harmony: .synthPad, bass: .bass, perc: [], arpeggio: false, leadDensity: 0.2)
        case .openingTheme: return Style(tempo: 96, root: 65, scale: major, scaleName: "F major", progression: [0, 4, 5, 3], lead: .brass, harmony: .strings, bass: .bass, perc: [.timpani, .snare], arpeggio: true, leadDensity: 0.6)
        case .closingCredits: return Style(tempo: 80, root: 63, scale: major, scaleName: "E♭ major", progression: [0, 5, 3, 4, 0, 3, 4, 4], lead: .piano, harmony: .strings, bass: .bass, perc: [], arpeggio: true, leadDensity: 0.5)
        case .mystery: return Style(tempo: 84, root: 57, scale: dorian, scaleName: "A dorian", progression: [0, 3, 0, 6], lead: .pluck, harmony: .synthPad, bass: .bass, perc: [.hat], arpeggio: true, leadDensity: 0.45)
        case .sciFi: return Style(tempo: 100, root: 62, scale: lydian, scaleName: "D lydian", progression: [0, 1, 5, 4], lead: .synthPad, harmony: .synthPad, bass: .bass, perc: [.kick, .hat], arpeggio: true, leadDensity: 0.5)
        case .summer: return Style(tempo: 112, root: 64, scale: major, scaleName: "E major", progression: [0, 4, 5, 3], lead: .pluck, harmony: .piano, bass: .bass, perc: [.kick, .hat], arpeggio: true, leadDensity: 0.65)
        }
    }

    /// A stable leitmotif for a character name (same name → same motif in every production).
    public static func leitmotif(for name: String) -> [Int] {
        var h: UInt64 = 1469598103934665603
        for b in name.uppercased().utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        var r = SplitMix64(seed: h)
        var m = [0]
        for _ in 0..<5 { m.append(max(-3, min(7, m.last! + r.pick([-2, -1, 1, 2, 3, -3, 4])))) }
        return m
    }

    public static func compose(_ req: CompositionRequest) -> Score {
        var st = style(req.mood)
        if let t = req.tempo { st.tempo = t }
        if let ins = req.instruments, !ins.isEmpty {
            let melodic = ins.filter { !$0.isPercussion }
            if let f = melodic.first { st.lead = f }
            if melodic.count > 1 { st.harmony = melodic[1] }
            if melodic.count > 2 { st.bass = melodic[2] }
            st.perc = ins.filter(\.isPercussion)
        }
        var rng = SplitMix64(seed: req.seed &+ UInt64(MusicMood.allCases.firstIndex(of: req.mood)!) &* 7919)
        let bpb = 4
        let secPerBar = Double(bpb) * 60 / st.tempo
        let bars = max(4, Int((req.durationSeconds / secPerBar).rounded()))
        let motif = req.leitmotif ?? leitmotif(for: req.title)
        func pitch(degree: Int, octave: Int = 0) -> Int {
            let n = st.scale.count
            let o = Int((Double(degree) / Double(n)).rounded(.down))
            let d = ((degree % n) + n) % n
            return st.root + st.scale[d] + 12 * (o + octave)
        }
        var lead = ScoreTrack(name: "Lead — \(st.lead.rawValue)", instrument: st.lead, notes: [], gain: 0.55, pan: 0.1)
        var harm = ScoreTrack(name: "Harmony — \(st.harmony.rawValue)", instrument: st.harmony, notes: [], gain: 0.32, pan: -0.25)
        var bass = ScoreTrack(name: "Bass — \(st.bass.rawValue)", instrument: st.bass, notes: [], gain: 0.5, pan: 0)
        var arp = ScoreTrack(name: "Arpeggio", instrument: st.lead == .piano ? .celesta : .pluck, notes: [], gain: 0.22, pan: 0.35)
        var perc: [Instrument: ScoreTrack] = [:]
        for p in st.perc { perc[p] = ScoreTrack(name: p.rawValue.capitalized, instrument: p, notes: [], gain: p == .hat ? 0.18 : 0.42, pan: p == .hat ? 0.3 : 0) }
        // Sections: intro (2 bars), A, B, A', outro (2 bars)
        let edge = bars >= 10 ? 2 : 1          // intro/outro bars; short cues still get a melody
        let body = max(2, bars - 2 * edge)
        var sections = ["Intro"]
        let sectionPlan: [(String, Int)] = [("A", body / 3 + body % 3), ("B", body / 3), ("A'", body / 3)]
        for (name, n) in sectionPlan where n > 0 { sections.append(name) }
        sections.append("Outro")
        var bar = 0
        func addBars(_ count: Int, section: String) {
            for _ in 0..<count {
                let chord = st.progression[bar % st.progression.count]
                let t0 = Double(bar * bpb)
                let intensity: Double = section == "Intro" || section == "Outro" ? 0.55 : (section == "B" ? 1.0 : 0.85)
                // Harmony: triad voicing held for the bar
                for d in [0, 2, 4] { harm.notes.append(Note(pitch: pitch(degree: chord + d, octave: -1), start: t0, length: Double(bpb) * 0.98, velocity: 0.55 * intensity)) }
                // Bass: root (and fifth on beat 3 for busier moods)
                bass.notes.append(Note(pitch: pitch(degree: chord, octave: -2), start: t0, length: st.tempo > 100 ? 1.8 : 3.8, velocity: 0.8 * intensity))
                if st.tempo > 100 { bass.notes.append(Note(pitch: pitch(degree: chord + 4, octave: -2), start: t0 + 2, length: 1.8, velocity: 0.7 * intensity)) }
                if st.arpeggio && section != "Intro" {
                    let step = st.tempo > 110 ? 0.5 : 1.0
                    var b = 0.0, i = 0
                    while b < Double(bpb) { arp.notes.append(Note(pitch: pitch(degree: chord + [0, 2, 4, 7][i % 4]), start: t0 + b, length: step * 0.9, velocity: 0.45 * intensity)); b += step; i += 1 }
                }
                if section != "Intro" && section != "Outro" {
                    // Melody: motif fragment aligned to the chord, with rhythmic variation
                    let useMotif = section != "B" || rng.chance(0.4)
                    var b = 0.0, k = 0
                    while b < Double(bpb) {
                        let len = rng.pick(section == "B" ? [0.5, 1, 1, 1.5] : [1, 1, 2, 0.5])
                        if rng.unit() < st.leadDensity || k == 0 {
                            let base = useMotif ? motif[(bar * 2 + k) % motif.count] : rng.int(-2...6)
                            let deg = chord + base + (section == "B" ? 2 : 0)
                            lead.notes.append(Note(pitch: pitch(degree: deg, octave: 1), start: t0 + b, length: min(len, Double(bpb) - b) * 0.95, velocity: (0.6 + rng.unit() * 0.3) * intensity))
                        }
                        b += len; k += 1
                    }
                }
                for (p, var tr) in perc {
                    switch p {
                    case .kick: for beat in stride(from: 0.0, to: Double(bpb), by: 2) { tr.notes.append(Note(pitch: 36, start: t0 + beat, length: 0.5, velocity: 0.9 * intensity)) }
                    case .snare: for beat in [1.0, 3.0] { tr.notes.append(Note(pitch: 38, start: t0 + beat, length: 0.3, velocity: 0.75 * intensity)) }
                    case .hat: for beat in stride(from: 0.0, to: Double(bpb), by: 0.5) { tr.notes.append(Note(pitch: 42, start: t0 + beat, length: 0.1, velocity: (beat.truncatingRemainder(dividingBy: 1) == 0 ? 0.6 : 0.4) * intensity)) }
                    case .jingle: for beat in stride(from: 0.0, to: Double(bpb), by: 1) { tr.notes.append(Note(pitch: 83, start: t0 + beat + 0.5, length: 0.25, velocity: 0.5 * intensity)) }
                    case .timpani: if bar % 2 == 0 || section == "Outro" { tr.notes.append(Note(pitch: pitch(degree: chord, octave: -2), start: t0, length: 1.5, velocity: 0.8 * intensity)) }
                    default: break
                    }
                    perc[p] = tr
                }
                bar += 1
            }
        }
        addBars(edge, section: "Intro")
        for (name, n) in sectionPlan where n > 0 { addBars(n, section: name) }
        addBars(max(edge, bars - bar), section: "Outro")
        // Final cadence: tonic chord
        let end = Double(bar * bpb)
        for d in [0, 2, 4] { harm.notes.append(Note(pitch: pitch(degree: d, octave: -1), start: end, length: 4, velocity: 0.5)) }
        bass.notes.append(Note(pitch: pitch(degree: 0, octave: -2), start: end, length: 4, velocity: 0.6))
        let tracks = [lead, harm, bass] + (arp.notes.isEmpty ? [] : [arp]) + perc.values.sorted { $0.name < $1.name }
        return Score(title: req.title, mood: req.mood, tempo: st.tempo, beatsPerBar: bpb, keyRoot: st.root, scaleName: st.scaleName,
                     tracks: tracks, sections: sections, leitmotif: motif, lengthBeats: end + 4)
    }
}

/// Additive/FM wavetable synthesiser with ADSR envelopes, panning, Schroeder reverb and fades.
public enum Synthesizer {
    public static let sampleRate = 44_100
    static let table: [Float] = (0..<4096).map { Float(sin(2 * Double.pi * Double($0) / 4096)) }
    @inline(__always) static func sine(_ phase: Double) -> Float { table[Int((phase - phase.rounded(.down)) * 4096) & 4095] }

    public struct Rendered: Sendable { public var left: [Float]; public var right: [Float]; public var peak: Float; public var rms: Float
        public var seconds: Double { Double(left.count) / Double(Synthesizer.sampleRate) } }

    public static func render(_ score: Score, fadeIn: Double = 0.5, fadeOut: Double = 2.0, reverb: Double = 0.22, loopable: Bool = false) -> Rendered {
        let sr = Double(sampleRate)
        let total = Int((score.seconds + 2.5) * sr)
        var L = [Float](repeating: 0, count: total), R = [Float](repeating: 0, count: total)
        var noise = SplitMix64(seed: 99)
        for tr in score.tracks where !tr.muted {
            let gl = Float(tr.gain * (1 - max(0, tr.pan)) ), gr = Float(tr.gain * (1 + min(0, tr.pan)))
            for n in tr.notes {
                let start = Int(n.start * 60 / score.tempo * sr)
                let durS = n.length * 60 / score.tempo
                let (a, d, s, rel, harmonics, fm) = voice(tr.instrument)
                let len = Int((durS + rel) * sr)
                let f = 440 * pow(2, Double(n.pitch - 69) / 12)
                var phase = 0.0
                let inc = f / sr
                var lp: Float = 0
                for i in 0..<len {
                    let idx = start + i
                    if idx >= total { break }
                    let t = Double(i) / sr
                    var env: Double
                    if t < a { env = t / a } else if t < a + d { env = 1 - (1 - s) * (t - a) / d } else if t < durS { env = s } else { env = s * max(0, 1 - (t - durS) / rel) }
                    if tr.instrument == .piano || tr.instrument == .celesta || tr.instrument == .pluck { env *= exp(-t * (tr.instrument == .pluck ? 4 : 1.6)) }
                    var v: Float = 0
                    switch tr.instrument {
                    case .kick:
                        let fk = 120 * exp(-t * 25) + 45; phase += fk / sr; v = sine(phase) * Float(exp(-t * 9))
                    case .snare:
                        let nz = Float(noise.unit() * 2 - 1); v = (nz * 0.7 + sine(phase) * 0.3) * Float(exp(-t * 18)); phase += 190 / sr
                    case .hat:
                        let nz = Float(noise.unit() * 2 - 1); lp = lp * 0.2 + nz * 0.8; v = (nz - lp) * Float(exp(-t * 60))
                    case .jingle:
                        let nz = Float(noise.unit() * 2 - 1); lp = lp * 0.5 + nz * 0.5
                        v = ((nz - lp) * 0.6 + sine(phase * 7.3) * 0.2 + sine(phase * 11.1) * 0.15) * Float(exp(-t * 14)); phase += 1200 / sr
                    case .timpani:
                        phase += inc; v = (sine(phase) + 0.5 * sine(phase * 1.5) + 0.25 * sine(phase * 1.98)) * Float(exp(-t * 3)) * 0.7
                    default:
                        let vib = (tr.instrument == .strings || tr.instrument == .choir) ? 1 + 0.004 * sin(2 * .pi * 5.5 * t) : 1
                        phase += inc * vib
                        if let fm {
                            let mod = Double(sine(phase * fm.ratio)) * fm.index * exp(-t * 2)
                            v = sine(phase + mod)
                        } else {
                            for (h, amp) in harmonics.enumerated() where amp > 0 { v += sine(phase * Double(h + 1)) * amp }
                            if tr.instrument == .choir || tr.instrument == .synthPad || tr.instrument == .drone {
                                v = v * 0.6 + sine(phase * 1.006) * 0.4   // chorus detune
                            }
                            if tr.instrument == .drone { v += Float(noise.unit() * 2 - 1) * 0.04 }
                        }
                    }
                    let sample = v * Float(env * n.velocity)
                    L[idx] += sample * gl; R[idx] += sample * gr
                }
            }
        }
        if reverb > 0 { schroeder(&L, wet: Float(reverb), seedOffset: 0); schroeder(&R, wet: Float(reverb), seedOffset: 23) }
        if loopable {   // crossfade the tail into the head so the cue loops without a click
            let x = min(Int(1.0 * sr), total / 4), endIdx = Int(score.seconds * sr)
            for i in 0..<x where endIdx + i < total { let w = Float(i) / Float(x); L[i] = L[i] * w + L[endIdx + i] * (1 - w); R[i] = R[i] * w + R[endIdx + i] * (1 - w) }
            L = Array(L[0..<min(endIdx, total)]); R = Array(R[0..<min(endIdx, total)])
        } else {
            applyFades(&L, &R, fadeIn: fadeIn, fadeOut: fadeOut)
        }
        let peak = max(L.map(abs).max() ?? 0, R.map(abs).max() ?? 0)
        if peak > 0 { let g = 0.89 / peak; for i in 0..<L.count { L[i] *= g; R[i] *= g } }   // normalise to −1 dBFS
        let rms = sqrt(L.reduce(0) { $0 + $1 * $1 } / Float(max(1, L.count)))
        return Rendered(left: L, right: R, peak: peak > 0 ? 0.89 : 0, rms: rms)
    }

    static func voice(_ i: Instrument) -> (Double, Double, Double, Double, [Float], (ratio: Double, index: Double)?) {
        switch i {
        case .piano: return (0.005, 0.3, 0.5, 0.4, [1, 0.5, 0.25, 0.12, 0.06], nil)
        case .strings: return (0.25, 0.3, 0.8, 0.6, [1, 0.55, 0.38, 0.27, 0.2, 0.15, 0.1], nil)
        case .celesta: return (0.002, 0.4, 0.3, 0.8, [], (3.5, 1.2))
        case .bass: return (0.01, 0.2, 0.7, 0.2, [1, 0.45, 0.12], nil)
        case .choir: return (0.4, 0.5, 0.8, 0.8, [1, 0.2, 0.3, 0.05], nil)
        case .brass: return (0.06, 0.2, 0.75, 0.25, [1, 0.8, 0.6, 0.45, 0.32, 0.22, 0.15], nil)
        case .drone: return (1.2, 1.0, 0.9, 1.5, [1, 0.3, 0.2, 0.1], nil)
        case .pluck: return (0.002, 0.15, 0.2, 0.2, [1, 0.6, 0.3, 0.15, 0.08], nil)
        case .synthPad: return (0.6, 0.6, 0.8, 1.2, [1, 0.25, 0.15, 0.08], nil)
        default: return (0.001, 0.1, 0.5, 0.1, [1], nil)
        }
    }

    static func schroeder(_ x: inout [Float], wet: Float, seedOffset: Int) {
        let combs = [1557, 1617, 1491, 1422].map { $0 + seedOffset }, aps = [225, 556]
        var out = [Float](repeating: 0, count: x.count)
        for d in combs {
            var buf = [Float](repeating: 0, count: d), j = 0
            for i in 0..<x.count { let y = buf[j]; buf[j] = x[i] + y * 0.8; out[i] += y; j = (j + 1) % d }
        }
        for d in aps {
            var buf = [Float](repeating: 0, count: d), j = 0
            for i in 0..<out.count { let b = buf[j]; let y = -out[i] + b; buf[j] = out[i] + b * 0.5; out[i] = y; j = (j + 1) % d }
        }
        for i in 0..<x.count { x[i] = x[i] * (1 - wet * 0.5) + out[i] * wet * 0.25 }
    }

    public static func applyFades(_ L: inout [Float], _ R: inout [Float], fadeIn: Double, fadeOut: Double) {
        let sr = Double(sampleRate), n = L.count
        let fi = min(n, Int(fadeIn * sr)), fo = min(n, Int(fadeOut * sr))
        for i in 0..<fi { let g = Float(i) / Float(max(1, fi)); L[i] *= g; R[i] *= g }
        for i in 0..<fo { let g = Float(i) / Float(max(1, fo)); L[n - 1 - i] *= g; R[n - 1 - i] *= g }
    }

    /// 16-bit PCM stereo WAV.
    public static func wav(_ r: Rendered) -> Data { wav(left: r.left, right: r.right) }
    public static func wav(left: [Float], right: [Float]?, sampleRate: Int = Synthesizer.sampleRate) -> Data {
        let ch = right == nil ? 1 : 2
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        let frames = left.count, dataBytes = frames * ch * 2
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + dataBytes)); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(UInt16(ch)); u32(UInt32(sampleRate)); u32(UInt32(sampleRate * ch * 2)); u16(UInt16(ch * 2)); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(dataBytes))
        d.reserveCapacity(d.count + dataBytes)
        for i in 0..<frames {
            u16(UInt16(bitPattern: Int16(max(-1, min(1, left[i])) * 32767)))
            if let r = right { u16(UInt16(bitPattern: Int16(max(-1, min(1, r[i])) * 32767))) }
        }
        return d
    }
}

/// Standard MIDI File (type 1) export for editing in any DAW.
public enum MIDIWriter {
    public static func smf(_ score: Score, ticksPerBeat: Int = 480) -> Data {
        var out = Data("MThd".utf8)
        func be32(_ v: UInt32, _ d: inout Data) { d.append(contentsOf: [UInt8(v >> 24), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)]) }
        func be16(_ v: UInt16, _ d: inout Data) { d.append(contentsOf: [UInt8(v >> 8), UInt8(v & 255)]) }
        func vlq(_ v: Int, _ d: inout Data) {
            var buf = [UInt8(v & 0x7F)], x = v >> 7
            while x > 0 { buf.insert(UInt8(x & 0x7F) | 0x80, at: 0); x >>= 7 }
            d.append(contentsOf: buf)
        }
        be32(6, &out); be16(1, &out); be16(UInt16(score.tracks.count + 1), &out); be16(UInt16(ticksPerBeat), &out)
        func chunk(_ body: Data) { out.append(contentsOf: Array("MTrk".utf8)); be32(UInt32(body.count), &out); out.append(body) }
        var tempo = Data()
        let us = UInt32(60_000_000 / score.tempo)
        vlq(0, &tempo); tempo.append(contentsOf: [0xFF, 0x51, 0x03, UInt8(us >> 16), UInt8(us >> 8 & 255), UInt8(us & 255)])
        let title = Array(score.title.utf8.prefix(120))
        vlq(0, &tempo); tempo.append(contentsOf: [0xFF, 0x03, UInt8(title.count)] + title)
        vlq(0, &tempo); tempo.append(contentsOf: [0xFF, 0x2F, 0x00]); chunk(tempo)
        var melodicChannel: UInt8 = 0
        for tr in score.tracks {
            let ch: UInt8 = tr.instrument.isPercussion ? 9 : { defer { melodicChannel = (melodicChannel + 1) % 9 }; return melodicChannel }()
            var events: [(Int, [UInt8])] = []
            for n in tr.notes {
                let p = tr.instrument.isPercussion ? tr.instrument.gmDrum : UInt8(max(0, min(127, n.pitch)))
                let v = UInt8(max(1, min(127, Int(n.velocity * 127))))
                events.append((Int(n.start * Double(ticksPerBeat)), [0x90 | ch, p, v]))
                events.append((Int((n.start + n.length) * Double(ticksPerBeat)), [0x80 | ch, p, 0]))
            }
            events.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1[0] < $1.1[0] }
            var body = Data()
            let name = Array(tr.name.utf8.prefix(100))
            vlq(0, &body); body.append(contentsOf: [0xFF, 0x03, UInt8(name.count)] + name)
            if !tr.instrument.isPercussion { vlq(0, &body); body.append(contentsOf: [0xC0 | ch, tr.instrument.gmProgram]) }
            var last = 0
            for (t, e) in events { vlq(t - last, &body); body.append(contentsOf: e); last = t }
            vlq(0, &body); body.append(contentsOf: [0xFF, 0x2F, 0x00]); chunk(body)
        }
        return out
    }
}

/// Scene-timed soundtrack: one cue per scene/segment, rendered and placed on a single stereo bed.
public struct SoundtrackCue: Codable, Equatable, Sendable {
    public var label: String; public var start: Double; public var duration: Double; public var mood: MusicMood; public var seed: UInt64
    public init(label: String, start: Double, duration: Double, mood: MusicMood, seed: UInt64 = 1) { self.label = label; self.start = start; self.duration = duration; self.mood = mood; self.seed = seed }
}

public enum SoundtrackBuilder {
    public static func render(cues: [SoundtrackCue], title: String, motif: [Int]? = nil) -> Synthesizer.Rendered {
        let sr = Double(Synthesizer.sampleRate)
        let total = Int(((cues.map { $0.start + $0.duration }.max() ?? 0) + 1) * sr)
        var L = [Float](repeating: 0, count: total), R = L
        for c in cues {
            let s = Composer.compose(CompositionRequest(title: title, mood: c.mood, durationSeconds: c.duration, seed: c.seed, leitmotif: motif))
            var r = Synthesizer.render(s, fadeIn: 0.8, fadeOut: 1.2)
            let keep = min(r.left.count, Int(c.duration * sr))
            r.left = Array(r.left[0..<keep]); r.right = Array(r.right[0..<keep])
            Synthesizer.applyFades(&r.left, &r.right, fadeIn: 0.8, fadeOut: 1.2)
            let off = Int(c.start * sr)
            for i in 0..<keep where off + i < total { L[off + i] += r.left[i] * 0.9; R[off + i] += r.right[i] * 0.9 }
        }
        let peak = max(L.map(abs).max() ?? 0, R.map(abs).max() ?? 0)
        if peak > 0.89 { let g = 0.89 / peak; for i in 0..<total { L[i] *= g; R[i] *= g } }
        let rms = sqrt(L.reduce(0) { $0 + $1 * $1 } / Float(max(1, total)))
        return Synthesizer.Rendered(left: L, right: R, peak: min(peak, 0.89), rms: rms)
    }
}
