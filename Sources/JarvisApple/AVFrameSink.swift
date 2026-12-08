#if canImport(AVFoundation)
import AVFoundation
import CoreVideo
import CoreImage
import JarvisCore

/// Writes rendered frames to H.264 with AVAssetWriter, then muxes the dialogue audio (AAC).
public final class AVFrameSink: FrameSink {
    let url: URL, fps: Double, width: Int, height: Int
    let writer: AVAssetWriter
    let input: AVAssetWriterInput
    let adaptor: AVAssetWriterInputPixelBufferAdaptor

    public init(url: URL, width: Int, height: Int, fps: Double) throws {
        self.url = url; self.fps = fps; self.width = width; self.height = height
        try? FileManager.default.removeItem(at: url)
        let silent = url.deletingPathExtension().appendingPathExtension("video-only.mp4")
        try? FileManager.default.removeItem(at: silent)
        writer = try AVAssetWriter(outputURL: silent, fileType: .mp4)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
                                                                         AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: width * height * 6]])
        input.expectsMediaDataInRealTime = false
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
    }

    public func append(_ frame: RGBAImage, index: Int) throws {
        while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.002) }
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
        guard let buf = pb else { throw CocoaError(.fileWriteUnknown) }
        CVPixelBufferLockBaseAddress(buf, [])
        let base = CVPixelBufferGetBaseAddress(buf)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(buf)
        for y in 0..<height {
            for x in 0..<width {
                let s = frame.index(min(x, frame.width - 1), min(y, frame.height - 1)), d = y * row + x * 4
                base[d] = UInt8(max(0, min(255, frame.pixels[s + 2] * 255))); base[d + 1] = UInt8(max(0, min(255, frame.pixels[s + 1] * 255)))
                base[d + 2] = UInt8(max(0, min(255, frame.pixels[s] * 255))); base[d + 3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(buf, [])
        guard adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps.rounded()))) else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    /// GPU path: renders a Core Image frame straight into the encoder's pixel buffer.
    public func append(_ image: CIImage, index: Int, context: CIContext) throws {
        while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.002) }
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
        guard let buf = pb else { throw CocoaError(.fileWriteUnknown) }
        // Core Image's origin is bottom-left; the pixel buffer is rendered upright by CIContext.
        context.render(image, to: buf, bounds: CGRect(x: 0, y: 0, width: width, height: height), colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        guard adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps.rounded()))) else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    public func finish(audio: AudioClip?) throws -> URL {
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        guard let audio else { try FileManager.default.moveItem(at: writer.outputURL, to: url); return url }
        // Mux: write the dialogue as WAV, then combine with the video track.
        let wavURL = url.deletingPathExtension().appendingPathExtension("wav")
        try audio.wavData().write(to: wavURL)
        let comp = AVMutableComposition()
        let v = AVURLAsset(url: writer.outputURL), a = AVURLAsset(url: wavURL)
        let vt = try blockingLoad { try await v.loadTracks(withMediaType: .video).first }
        let at = try blockingLoad { try await a.loadTracks(withMediaType: .audio).first }
        let vd = try blockingLoad { try await v.load(.duration) }
        if let vt, let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try cv.insertTimeRange(CMTimeRange(start: .zero, duration: vd), of: vt, at: .zero)
        }
        if let at, let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let ad = try blockingLoad { try await a.load(.duration) }
            try ca.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(ad, vd)), of: at, at: .zero)
        }
        guard let ex = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else { throw CocoaError(.fileWriteUnknown) }
        ex.outputURL = url; ex.outputFileType = .mp4
        let s2 = DispatchSemaphore(value: 0)
        ex.exportAsynchronously { s2.signal() }
        s2.wait()
        if ex.status != .completed { throw ex.error ?? CocoaError(.fileWriteUnknown) }
        try? FileManager.default.removeItem(at: writer.outputURL); try? FileManager.default.removeItem(at: wavURL)
        return url
    }
}

final class LoadBox<T>: @unchecked Sendable { var r: Result<T, Error>?; init() {} }
func blockingLoad<T>(_ body: @escaping @Sendable () async throws -> T) throws -> T {
    let box = LoadBox<T>(), s = DispatchSemaphore(value: 0)
    Task.detached { do { box.r = .success(try await body()) } catch { box.r = .failure(error) }; s.signal() }
    s.wait(); return try box.r!.get()
}
#endif
