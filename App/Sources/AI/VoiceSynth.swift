import AVFoundation

/// Temp-dialogue / rehearsal voices using on-device system voices. Writes real audio files for the timeline.
final class VoiceSynth: NSObject {
    static let shared = VoiceSynth()
    private let synth = AVSpeechSynthesizer()

    func speak(_ text: String, rate: Float = 0.5, pitch: Float = 1.0) {
        let u = AVSpeechUtterance(string: text); u.rate = rate; u.pitchMultiplier = pitch
        synth.speak(u)
    }

    /// Renders an utterance to a CAF file entirely on device.
    func render(_ text: String, to url: URL, pitch: Float = 1.0, completion: @escaping (Result<URL, Error>) -> Void) {
        let u = AVSpeechUtterance(string: text); u.pitchMultiplier = pitch
        var file: AVAudioFile?
        synth.write(u) { buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer else { return }
            if pcm.frameLength == 0 {
                completion(file != nil ? .success(url) : .failure(NSError(domain: "VoiceSynth", code: 1, userInfo: [NSLocalizedDescriptionKey: "no audio produced"])))
                return
            }
            do {
                if file == nil { file = try AVAudioFile(forWriting: url, settings: pcm.format.settings, commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved) }
                try file?.write(from: pcm)
            } catch { completion(.failure(error)) }
        }
    }
}
