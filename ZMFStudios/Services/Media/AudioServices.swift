import Foundation
import AVFoundation
import Accelerate
import Speech

/// Procedural ambience generated on-device (no samples, no downloads).
enum ProceduralAudio {
    enum Preset: String, CaseIterable, Identifiable {
        case rain = "Rain", wind = "Wind", pool = "Swimming Pool Hall", water = "Water Lapping", room = "Room Tone"
        case crowd = "Crowd Murmur", traffic = "Traffic", footsteps = "Footsteps", door = "Door Close", christmas = "Christmas Bells"
        var id: String { rawValue }
        var layer: AudioLayer {
            switch self {
            case .footsteps, .door: return .foley
            case .crowd: return .crowd
            default: return .ambience
            }
        }
    }

    static let sampleRate: Double = 44_100

    /// Renders `seconds` of audio to an .m4a file and returns its URL.
    static func render(_ preset: Preset, seconds: Double, to url: URL) throws {
        let frames = Int(seconds * sampleRate)
        var samples = [Float](repeating: 0, count: frames)
        var rng = SystemRandomNumberGenerator()
        func white() -> Float { Float.random(in: -1...1, using: &rng) }
        var lp: Float = 0, lp2: Float = 0, brown: Float = 0
        for i in 0..<frames {
            let t = Double(i) / sampleRate
            let n = white()
            brown = max(-1, min(1, brown + n * 0.02)) * 0.998
            lp += 0.05 * (n - lp)
            lp2 += 0.005 * (n - lp2)
            var s: Float
            switch preset {
            case .rain:
                s = (n - lp) * 0.25 + (Float.random(in: 0...1, using: &rng) > 0.9993 ? white() * 0.6 : 0)
            case .wind:
                let gust = Float(0.5 + 0.5 * sin(2 * .pi * 0.08 * t) * sin(2 * .pi * 0.031 * t))
                s = lp2 * 6 * gust
            case .pool:
                // Large reverberant hall: brown-ish rumble + slow filtered splashes.
                let swell = Float(0.6 + 0.4 * sin(2 * .pi * 0.15 * t))
                s = brown * 0.35 + lp * 0.4 * swell
            case .water:
                let lap = Float(max(0, sin(2 * .pi * 0.45 * t)))
                s = lp * 0.8 * lap + brown * 0.1
            case .room:
                s = lp2 * 1.5 + brown * 0.05
            case .crowd:
                let babble = Float(sin(2 * .pi * 180 * t + Double(lp2) * 40)) * 0.05
                s = lp * 0.5 + babble * Float(0.5 + 0.5 * sin(2 * .pi * 0.7 * t))
            case .traffic:
                let pass = Float(pow(max(0, sin(2 * .pi * 0.07 * t)), 4))
                s = brown * 0.5 + lp2 * 4 * pass
            case .footsteps:
                let phase = t.truncatingRemainder(dividingBy: 0.55)
                s = phase < 0.03 ? n * Float(1 - phase / 0.03) * 0.8 : 0
            case .door:
                s = t < 0.08 ? n * Float(1 - t / 0.08) : (t < 0.6 ? lp * Float(1 - (t - 0.08) / 0.52) * 0.6 : 0)
            case .christmas:
                var b = 0.0
                for (k, f) in [1318.5, 1567.98, 1760.0, 2093.0].enumerated() {
                    let ph = (t + Double(k) * 0.37).truncatingRemainder(dividingBy: 1.6)
                    b += sin(2 * .pi * f * ph) * exp(-ph * 3)
                }
                s = Float(b) * 0.12 + lp2 * 0.5
            }
            samples[i] = s
        }
        // Normalise to -18 dBFS RMS.
        let rms = vDSP.rootMeanSquare(samples)
        if rms > 0 {
            samples = vDSP.multiply(Float(pow(10, -18.0 / 20)) / rms, samples)
        }
        samples = vDSP.clip(samples, to: -0.99...0.99)

        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return }
        buffer.frameLength = AVAudioFrameCount(frames)
        samples.withUnsafeBufferPointer { ptr in buffer.floatChannelData![0].update(from: ptr.baseAddress!, count: frames) }
        try? FileManager.default.removeItem(at: url)
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128_000])
        try file.write(from: buffer)
    }
}

/// Measures a voice sample: duration, RMS, peak, noise floor, clipping → quality score.
enum VoiceAnalyzer {
    struct Metrics { var duration: Double; var rmsDB: Double; var peakDB: Double; var noiseFloorDB: Double; var clipping: Double; var score: Double }

    static func analyze(url: URL) -> Metrics? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let count = AVAudioFrameCount(file.length)
        guard count > 0, let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { return nil }
        do { try file.read(into: buf) } catch { return nil }
        guard let data = buf.floatChannelData?[0] else { return nil }
        let n = Int(buf.frameLength)
        var rms: Float = 0, peak: Float = 0
        vDSP_rmsqv(data, 1, &rms, vDSP_Length(n))
        vDSP_maxmgv(data, 1, &peak, vDSP_Length(n))
        // Noise floor: 10th percentile of 50 ms window RMS values.
        let win = max(1, Int(format.sampleRate * 0.05))
        var windows: [Float] = []
        var i = 0
        while i + win <= n {
            var r: Float = 0
            vDSP_rmsqv(data + i, 1, &r, vDSP_Length(win))
            windows.append(r)
            i += win
        }
        windows.sort()
        let floor = windows.isEmpty ? 0 : windows[windows.count / 10]
        var clipped = 0
        for k in 0..<n where abs(data[k]) > 0.985 { clipped += 1 }
        func db(_ v: Float) -> Double { 20 * log10(Double(max(v, 1e-6))) }
        let duration = Double(n) / format.sampleRate
        let snr = db(rms) - db(floor)
        let clipRatio = Double(clipped) / Double(max(1, n))
        var score = 0.0
        score += min(1, max(0, (snr - 6) / 30)) * 0.5               // signal-to-noise
        score += (db(rms) > -35 && db(rms) < -8 ? 0.25 : 0.1)        // healthy level
        score += clipRatio < 0.001 ? 0.15 : 0                         // no clipping
        score += duration >= 3 ? 0.1 : duration / 30                  // enough material
        return Metrics(duration: duration, rmsDB: db(rms), peakDB: db(peak), noiseFloorDB: db(floor), clipping: clipRatio, score: min(1, score))
    }

    /// Trims leading/trailing silence and applies a gentle noise gate; writes a new file (non-destructive).
    static func cleanAndTrim(url: URL, gateDB: Double = -50) throws -> URL {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let count = AVAudioFrameCount(file.length)
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { return url }
        try file.read(into: buf)
        guard let data = buf.floatChannelData?[0] else { return url }
        let n = Int(buf.frameLength)
        let threshold = Float(pow(10, gateDB / 20))
        var first = 0, last = n - 1
        while first < n && abs(data[first]) < threshold * 4 { first += 1 }
        while last > first && abs(data[last]) < threshold * 4 { last -= 1 }
        first = max(0, first - Int(format.sampleRate * 0.1))
        last = min(n - 1, last + Int(format.sampleRate * 0.2))
        let len = max(1, last - first)
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(len)) else { return url }
        out.frameLength = AVAudioFrameCount(len)
        let dst = out.floatChannelData![0]
        // Simple downward expander for the noise floor.
        for k in 0..<len {
            let v = data[first + k]
            dst[k] = abs(v) < threshold ? v * 0.25 : v
        }
        let outURL = MediaStore.newURL(in: MediaStore.audio, ext: "caf")
        let writer = try AVAudioFile(forWriting: outURL, settings: format.settings)
        try writer.write(from: out)
        return outURL
    }
}

/// Microphone recording for the Voice Laboratory.
@Observable
final class VoiceRecorder: NSObject, AVAudioRecorderDelegate {
    var isRecording = false
    var level: Float = 0
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var meterTimer: Timer?
    private(set) var currentURL: URL?

    func start() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker])
        try session.setActive(true)
        let url = MediaStore.newURL(in: MediaStore.audio, ext: "caf")
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
                                       AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false]
        let r = try AVAudioRecorder(url: url, settings: settings)
        r.isMeteringEnabled = true
        r.delegate = self
        r.record()
        recorder = r
        currentURL = url
        isRecording = true
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self, let r = self.recorder else { return }
            r.updateMeters()
            self.level = max(0, (r.averagePower(forChannel: 0) + 60) / 60)
        }
    }

    func stop() -> URL? {
        recorder?.stop()
        meterTimer?.invalidate()
        isRecording = false
        level = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        return currentURL
    }
}

/// On-device-only transcription. If on-device recognition is not supported for the locale it fails instead of using Apple's servers.
enum OnDeviceTranscriber {
    static func requestAuthorization() async -> Bool {
        await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0 == .authorized) }
        }
    }

    static func transcribe(url: URL, locale: Locale = Locale(identifier: "en-US")) async throws -> String {
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition else {
            throw LanguageEngineError.unavailable("On-device speech recognition is not available for \(locale.identifier). (ZMF never falls back to server recognition.)")
        }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        let state = OnceFlag()
        return try await withCheckedThrowingContinuation { cont in
            recognizer.recognitionTask(with: request) { result, error in
                if let error { if state.claim() { cont.resume(throwing: error) }; return }
                if let result, result.isFinal, state.claim() { cont.resume(returning: result.bestTranscription.formattedString) }
            }
        }
    }
}

/// Digital table read using installed iOS voices (offline). Synthetic output is always labelled synthetic.
@Observable
final class TableReadPerformer: NSObject, AVSpeechSynthesizerDelegate {
    @ObservationIgnored private let synth = AVSpeechSynthesizer()
    var isPlaying = false
    var currentLine = ""
    @ObservationIgnored private var queue: [(String, AVSpeechUtterance)] = []

    override init() {
        super.init()
        synth.delegate = self
    }

    static func voices() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") }.sorted { $0.quality.rawValue > $1.quality.rawValue }
    }

    func utterance(_ text: String, actor: DigitalActor?) -> AVSpeechUtterance {
        var spoken = text
        if let dict = actor?.pronunciationDictionary { for (k, v) in dict { spoken = spoken.replacingOccurrences(of: k, with: v) } }
        let u = AVSpeechUtterance(string: spoken)
        if let id = actor?.systemVoiceIdentifier, let v = AVSpeechSynthesisVoice(identifier: id) { u.voice = v }
        else { u.voice = AVSpeechSynthesisVoice(language: "en-US") }
        u.rate = Float(actor?.speechRate ?? 0.5)
        u.pitchMultiplier = Float(actor?.speechPitch ?? 1.0)
        u.postUtteranceDelay = 0.25
        return u
    }

    func perform(script: String, cast: [String: DigitalActor]) {
        synth.stopSpeaking(at: .immediate)
        let doc = FountainParser.parse(script)
        var speaker: String? = nil
        for e in doc.scenes.flatMap(\.elements) {
            switch e {
            case .character(let c): speaker = c.components(separatedBy: "(").first?.trimmingCharacters(in: .whitespaces)
            case .dialogue(let d):
                let actor = speaker.flatMap { cast[$0.uppercased()] }
                if let a = actor, !ConsentGuard.check(a, for: .voice).allowed { continue }
                let u = utterance(d, actor: actor)
                queue.append(("\(speaker ?? ""): \(d)", u))
                synth.speak(u)
            case .heading(let h):
                let u = utterance(h.lowercased(), actor: nil)
                u.rate = 0.55; u.volume = 0.6
                queue.append((h, u)); synth.speak(u)
            default: break
            }
        }
        isPlaying = !queue.isEmpty
    }

    func stop() { synth.stopSpeaking(at: .immediate); queue.removeAll(); isPlaying = false }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        currentLine = queue.first(where: { $0.1 === utterance })?.0 ?? ""
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        queue.removeAll { $0.1 === utterance }
        if queue.isEmpty { isPlaying = false; currentLine = "" }
    }

    /// Renders a line of synthetic dialogue to a file for temp ADR. Marked synthetic by the caller.
    func renderToFile(_ text: String, actor: DigitalActor?) async throws -> URL {
        let url = MediaStore.newURL(in: MediaStore.audio, ext: "caf")
        let u = utterance(text, actor: actor)
        let renderer = AVSpeechSynthesizer()
        let box = FileBox()
        let state = OnceFlag()
        return try await withCheckedThrowingContinuation { cont in
            renderer.write(u) { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                if pcm.frameLength == 0 {
                    _ = renderer
                    if state.claim() { cont.resume(returning: url) }
                    return
                }
                do {
                    if box.file == nil { box.file = try AVAudioFile(forWriting: url, settings: pcm.format.settings, commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved) }
                    try box.file?.write(from: pcm)
                } catch {
                    if state.claim() { cont.resume(throwing: error) }
                }
            }
        }
    }
}

/// Thread-safe one-shot flag for resuming continuations exactly once.
final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false
    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}

final class FileBox: @unchecked Sendable {
    var file: AVAudioFile?
}
