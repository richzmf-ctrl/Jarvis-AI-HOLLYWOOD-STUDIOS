import Speech
import AVFoundation

/// Voice commands with on-device recognition only. If the device cannot recognise offline, it refuses.
@MainActor
final class SpeechInput: ObservableObject {
    @Published var transcript = ""
    @Published var isListening = false
    @Published var error: String?
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    func start() {
        SFSpeechRecognizer.requestAuthorization { status in
            Task { @MainActor in
                guard status == .authorized else { self.error = "Speech recognition not authorised."; return }
                guard let r = self.recognizer, r.supportsOnDeviceRecognition else {
                    self.error = "On-device speech recognition is unavailable for this language; JARVIS will not send audio to a server."; return
                }
                do { try self.begin(r) } catch { self.error = "\(error)" }
            }
        }
    }

    private func begin(_ r: SFSpeechRecognizer) throws {
        transcript = ""
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try session.setActive(true, options: .notifyOthersOnDeactivation)
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.requiresOnDeviceRecognition = true      // never server-side
        req.shouldReportPartialResults = true
        request = req
        let input = engine.inputNode
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in req.append(buffer) }
        engine.prepare(); try engine.start()
        isListening = true
        task = r.recognitionTask(with: req) { result, err in
            Task { @MainActor in
                if let result { self.transcript = result.bestTranscription.formattedString }
                if err != nil || (result?.isFinal ?? false) { self.stop() }
            }
        }
    }

    func stop() {
        engine.stop(); engine.inputNode.removeTap(onBus: 0)
        request?.endAudio(); task?.cancel(); isListening = false
    }
}
