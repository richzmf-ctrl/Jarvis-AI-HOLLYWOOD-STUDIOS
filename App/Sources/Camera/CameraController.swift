import AVFoundation
import UIKit

/// Production camera: 24/25/30 fps capture, manual exposure bias, tap/locked focus, audio level metering.
final class CameraController: NSObject, ObservableObject, AVCaptureFileOutputRecordingDelegate {
    let session = AVCaptureSession()
    private let movieOutput = AVCaptureMovieFileOutput()
    private var device: AVCaptureDevice?
    private let sessionQueue = DispatchQueue(label: "jarvis.camera")
    private var meterTimer: Timer?
    private var completion: ((Result<URL, Error>) -> Void)?

    @Published var isRecording = false
    @Published var audioLevel: Float = -160       // dBFS
    @Published var exposureBias: Float = 0
    @Published var focusLocked = false
    @Published var error: String?
    @Published var configured = false

    func configure(frameRate: Double = 24) {
        AVCaptureDevice.requestAccess(for: .video) { videoOK in
            AVCaptureDevice.requestAccess(for: .audio) { audioOK in
                guard videoOK, audioOK else { DispatchQueue.main.async { self.error = "Camera and microphone access are required to record takes." }; return }
                self.sessionQueue.async { self.setup(frameRate: frameRate) }
            }
        }
    }

    private func setup(frameRate: Double) {
        session.beginConfiguration()
        session.sessionPreset = .high
        do {
            guard let cam = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else { throw MediaError(description: "no back camera") }
            let input = try AVCaptureDeviceInput(device: cam)
            if session.canAddInput(input) { session.addInput(input) }
            if let mic = AVCaptureDevice.default(for: .audio) {
                let ai = try AVCaptureDeviceInput(device: mic)
                if session.canAddInput(ai) { session.addInput(ai) }
            }
            if session.canAddOutput(movieOutput) { session.addOutput(movieOutput) }
            try cam.lockForConfiguration()
            let duration = CMTime(value: 1000, timescale: CMTimeScale(frameRate * 1000))
            if cam.activeFormat.videoSupportedFrameRateRanges.contains(where: { $0.minFrameRate <= frameRate && frameRate <= $0.maxFrameRate }) {
                cam.activeVideoMinFrameDuration = duration; cam.activeVideoMaxFrameDuration = duration
            }
            if cam.isFocusModeSupported(.continuousAutoFocus) { cam.focusMode = .continuousAutoFocus }
            cam.unlockForConfiguration()
            device = cam
            if let conn = movieOutput.connection(with: .video), conn.isVideoStabilizationSupported { conn.preferredVideoStabilizationMode = .standard }
            session.commitConfiguration()
            session.startRunning()
            DispatchQueue.main.async { self.configured = true; self.startMetering() }
        } catch {
            session.commitConfiguration()
            DispatchQueue.main.async { self.error = "\(error)" }
        }
    }

    private func startMetering() {
        meterTimer?.invalidate()
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self, let ch = self.movieOutput.connection(with: .audio)?.audioChannels.first else { return }
            self.audioLevel = ch.averagePowerLevel
        }
    }

    func setExposureBias(_ bias: Float) {
        sessionQueue.async {
            guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
            let b = max(d.minExposureTargetBias, min(d.maxExposureTargetBias, bias))
            d.setExposureTargetBias(b) { _ in }
            d.unlockForConfiguration()
            DispatchQueue.main.async { self.exposureBias = b }
        }
    }

    /// Focus/expose at a normalised point (0…1 in device coordinates); optionally lock for the take.
    func focus(at point: CGPoint, lock: Bool) {
        sessionQueue.async {
            guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
            if d.isFocusPointOfInterestSupported { d.focusPointOfInterest = point; d.focusMode = lock ? .autoFocus : .continuousAutoFocus }
            if d.isExposurePointOfInterestSupported { d.exposurePointOfInterest = point; d.exposureMode = .continuousAutoExposure }
            d.unlockForConfiguration()
            DispatchQueue.main.async { self.focusLocked = lock }
        }
    }

    func start(completion: @escaping (Result<URL, Error>) -> Void) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("take-\(UUID().uuidString).mov")
        self.completion = completion
        sessionQueue.async {
            if let conn = self.movieOutput.connection(with: .video), conn.isVideoRotationAngleSupported(0) {
                let landscape = UIDevice.current.orientation.isLandscape
                conn.videoRotationAngle = landscape ? (UIDevice.current.orientation == .landscapeLeft ? 0 : 180) : 90
            }
            self.movieOutput.startRecording(to: url, recordingDelegate: self)
            DispatchQueue.main.async { self.isRecording = true }
        }
    }

    func stop() { sessionQueue.async { self.movieOutput.stopRecording() } }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        DispatchQueue.main.async {
            self.isRecording = false
            if let error, (error as NSError).userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool != true { self.completion?(.failure(error)) }
            else { self.completion?(.success(outputFileURL)) }
            self.completion = nil
        }
    }

    func shutdown() { meterTimer?.invalidate(); sessionQueue.async { self.session.stopRunning() } }
}
