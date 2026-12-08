import Foundation
import AVFoundation
#if canImport(SherpaOnnx)
import SherpaOnnx
#endif

enum VoiceCloneError: LocalizedError {
    case modelMissing, engineUnavailable, consent(String), noReference, emptyOutput, io(String)
    var errorDescription: String? {
        switch self {
        case .modelMissing: return "The voice-cloning model is not inside this build."
        case .engineUnavailable: return "The sherpa-onnx engine could not be loaded on this device."
        case .consent(let r): return "Voice synthesis blocked: \(r)"
        case .noReference: return "No authorised human voice sample (3–30 s) and no built-in demo voice for this actor."
        case .emptyOutput: return "The model produced no audio for this line."
        case .io(let m): return m
        }
    }
}

/// The reference recording a cloned voice is conditioned on.
struct VoiceReference: Sendable {
    let samples: [Float]
    let sampleRate: Int
    let label: String

    /// Picks the best authorised human sample, else the actor's bundled fictional demo voice.
    /// Synthetic samples are never used as a reference.
    static func best(for actor: DigitalActor) -> (url: URL, label: String)? {
        let candidates = actor.voiceSamples
            .filter { !$0.isSynthetic && $0.approved && $0.duration >= 3 && $0.duration <= 30 }
            .sorted { $0.qualityScore > $1.qualityScore }
        if let s = candidates.first, let url = MediaStore.url(s.fileName), FileManager.default.fileExists(atPath: url.path) {
            return (url, "\(s.category) sample (\(String(format: "%.0f", s.duration)) s)")
        }
        if let res = actor.demoVoiceResource, let url = Bundle.main.url(forResource: res, withExtension: "wav") {
            return (url, "Built-in fictional demo voice")
        }
        return nil
    }

    static func load(url: URL, label: String, maxSeconds: Double = 15) throws -> VoiceReference {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let frames = AVAudioFrameCount(min(Double(file.length), maxSeconds * format.sampleRate))
        guard frames > 0, let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { throw VoiceCloneError.noReference }
        try file.read(into: buf, frameCount: frames)
        guard let ch = buf.floatChannelData else { throw VoiceCloneError.io("Unsupported reference audio format.") }
        let samples = Array(UnsafeBufferPointer(start: ch[0], count: Int(buf.frameLength)))
        return VoiceReference(samples: samples, sampleRate: Int(format.sampleRate), label: label)
    }
}

struct ClonedLine: Sendable {
    let url: URL
    let duration: Double
    let seconds: Double
    let trimmedRunaway: Bool
}

/// Free, offline, reference-conditioned speech (zero-shot voice cloning) with Kyutai Pocket TTS via sherpa-onnx.
/// Runs on the CPU. Never contacts a server. Output is always synthetic and labelled as such by callers.
actor VoiceCloneEngine {
    static let shared = VoiceCloneEngine()

    #if canImport(SherpaOnnx)
    private var tts: SherpaOnnxOfflineTtsWrapper?
    #endif
    private var loadedFolder: URL?

    static var isCompiledIn: Bool {
        #if canImport(SherpaOnnx)
        return true
        #else
        return false
        #endif
    }

    func load(folder: URL) throws {
        guard BundledModels.pocketIsComplete(folder) else { throw VoiceCloneError.modelMissing }
        if loadedFolder == folder { return }
        #if canImport(SherpaOnnx)
        func p(_ n: String) -> String { folder.appendingPathComponent(n).path }
        let pocket = sherpaOnnxOfflineTtsPocketModelConfig(
            lmFlow: p("lm_flow.int8.onnx"), lmMain: p("lm_main.int8.onnx"), encoder: p("encoder.onnx"),
            decoder: p("decoder.int8.onnx"), textConditioner: p("text_conditioner.onnx"),
            vocabJson: p("vocab.json"), tokenScoresJson: p("token_scores.json"))
        let threads = max(2, min(4, ProcessInfo.processInfo.activeProcessorCount - 2))
        let model = sherpaOnnxOfflineTtsModelConfig(numThreads: threads, pocket: pocket)
        var config = sherpaOnnxOfflineTtsConfig(model: model)
        let wrapper = SherpaOnnxOfflineTtsWrapper(config: &config)
        guard wrapper.tts != nil else { throw VoiceCloneError.engineUnavailable }
        tts = wrapper
        loadedFolder = folder
        #else
        throw VoiceCloneError.engineUnavailable
        #endif
    }

    func unload() {
        #if canImport(SherpaOnnx)
        tts = nil
        #endif
        loadedFolder = nil
    }

    /// Expected upper bound for a line, used to stop a runaway generation (a known failure mode of autoregressive TTS).
    static func maxSeconds(for text: String, speed: Float) -> Double {
        Double(max(1, TextUtils.wordCount(text))) * 0.75 / Double(max(speed, 0.5)) + 3
    }

    func synthesize(text: String, reference: VoiceReference, speed: Float = 1.0, seed: Int = 42) throws -> (samples: [Float], sampleRate: Int, trimmed: Bool) {
        #if canImport(SherpaOnnx)
        guard let tts else { throw VoiceCloneError.engineUnavailable }
        var out: [Float] = []
        var rate = Int(tts.sampleRate)
        var trimmed = false
        let sentences = TextUtils.sentences(text).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        for (i, sentence) in (sentences.isEmpty ? [text] : sentences).enumerated() {
            var g = SherpaOnnxGenerationConfigSwift()
            g.speed = speed
            g.referenceAudio = reference.samples
            g.referenceSampleRate = reference.sampleRate
            g.numSteps = 5
            g.extra = ["max_reference_audio_len": 15.0, "seed": String(seed + i)]
            let audio = tts.generateWithConfig(text: sentence, config: g, callback: nil, arg: nil)
            var s = audio.samples
            rate = Int(audio.sampleRate)
            let cap = Int(Self.maxSeconds(for: sentence, speed: speed) * Double(rate))
            if s.count > cap { s = Array(s.prefix(cap)); trimmed = true }
            out += s
            out += [Float](repeating: 0, count: rate / 6)
        }
        guard out.contains(where: { abs($0) > 0.001 }) else { throw VoiceCloneError.emptyOutput }
        return (out, rate, trimmed)
        #else
        throw VoiceCloneError.engineUnavailable
        #endif
    }

    static func writeWAV(_ samples: [Float], sampleRate: Int, to url: URL) throws {
        guard let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(sampleRate), channels: 1, interleaved: false),
              let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(samples.count)) else {
            throw VoiceCloneError.io("Could not allocate audio buffer.")
        }
        buf.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in buf.floatChannelData![0].update(from: src.baseAddress!, count: samples.count) }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1,
                                       AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buf)
    }
}

/// Main-actor façade used by views: consent check, reference selection, synthesis, labelled file output.
@MainActor
enum VoiceDirector {
    static func modelFolder(_ registry: ModelRegistry) -> URL? {
        registry.voiceCloneModel.flatMap { registry.folder(for: $0) }
    }

    /// Renders one line in the actor's cloned voice. The returned file is synthetic and must be stored with isSynthetic = true.
    static func render(_ text: String, actor: DigitalActor, registry: ModelRegistry) async throws -> ClonedLine {
        let decision = ConsentGuard.check(actor, for: .voice)
        guard decision.allowed else { throw VoiceCloneError.consent(decision.reason) }
        guard let folder = modelFolder(registry) else { throw VoiceCloneError.modelMissing }
        guard let ref = VoiceReference.best(for: actor) else { throw VoiceCloneError.noReference }
        var spoken = text
        for (k, v) in actor.pronunciationDictionary { spoken = spoken.replacingOccurrences(of: k, with: v) }
        let speed = Float(0.8 + (actor.speechRate - 0.3) / 0.35 * 0.4) // map the 0.3–0.65 UI rate onto 0.8–1.2×
        let seed = actor.visualSeed
        let url = MediaStore.newURL(in: MediaStore.audio, ext: "wav")
        let refURL = ref.url, refLabel = ref.label
        let start = Date()
        let result = try await Task.detached(priority: .userInitiated) { () throws -> (Double, Bool) in
            let reference = try VoiceReference.load(url: refURL, label: refLabel)
            try await VoiceCloneEngine.shared.load(folder: folder)
            let r = try await VoiceCloneEngine.shared.synthesize(text: spoken, reference: reference, speed: speed, seed: seed)
            try VoiceCloneEngine.writeWAV(r.samples, sampleRate: r.sampleRate, to: url)
            return (Double(r.samples.count) / Double(r.sampleRate), r.trimmed)
        }.value
        return ClonedLine(url: url, duration: result.0, seconds: Date().timeIntervalSince(start), trimmedRunaway: result.1)
    }
}

/// Table read in cloned voices: lines are rendered ahead and played in order. Every voice heard is synthetic.
@Observable
@MainActor
final class ClonedTableRead: NSObject, AVAudioPlayerDelegate {
    var isRunning = false
    var currentLine = ""
    var status = ""
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var task: Task<Void, Never>?

    func perform(script: String, cast: [String: DigitalActor], registry: ModelRegistry) {
        stop()
        let doc = FountainParser.parse(script)
        var lines: [(String, String)] = []
        var speaker: String?
        for e in doc.scenes.flatMap(\.elements) {
            switch e {
            case .character(let c): speaker = c.components(separatedBy: "(").first?.trimmingCharacters(in: .whitespaces)
            case .dialogue(let d): if let s = speaker { lines.append((s.uppercased(), d)) }
            default: break
            }
        }
        isRunning = true
        task = Task { [weak self] in
            for (character, text) in lines {
                guard let self, !Task.isCancelled else { return }
                guard let actor = cast[character] else { continue }
                self.status = "Rendering \(character)…"
                do {
                    let line = try await VoiceDirector.render(text, actor: actor, registry: registry)
                    guard !Task.isCancelled else { return }
                    self.currentLine = "\(character): \(text)"
                    self.status = "Synthetic voice · \(character)"
                    await self.play(line.url)
                } catch {
                    self.status = "\(character): \(error.localizedDescription)"
                }
            }
            self?.isRunning = false
            self?.currentLine = ""
        }
    }

    private var finish: CheckedContinuation<Void, Never>?

    private func play(_ url: URL) async {
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        guard let p = try? AVAudioPlayer(contentsOf: url) else { return }
        player = p
        p.delegate = self
        await withCheckedContinuation { c in finish = c; p.play() }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.finish?.resume(); self.finish = nil }
    }

    func stop() {
        task?.cancel(); task = nil
        player?.stop(); player = nil
        finish?.resume(); finish = nil
        isRunning = false; currentLine = ""
    }
}
