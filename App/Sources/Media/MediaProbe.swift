import AVFoundation

enum MediaProbe {
    struct Info { var duration: Double; var width: Int; var height: Int; var fps: Double; var hasAudio: Bool }

    static func info(_ url: URL) async throws -> Info {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let video = try await asset.loadTracks(withMediaType: .video).first
        let audio = try await asset.loadTracks(withMediaType: .audio)
        var w = 0, h = 0, fps = 0.0
        if let v = video {
            let (size, transform, rate) = try await v.load(.naturalSize, .preferredTransform, .nominalFrameRate)
            let r = CGRect(origin: .zero, size: size).applying(transform)
            w = Int(abs(r.width)); h = Int(abs(r.height)); fps = Double(rate)
        }
        return Info(duration: duration, width: w, height: h, fps: fps, hasAudio: !audio.isEmpty)
    }
}
