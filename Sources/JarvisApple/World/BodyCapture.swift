#if canImport(Vision) && canImport(AVFoundation)
import Vision
import AVFoundation
import CoreGraphics
import JarvisCore

/// Markerless full-body motion capture from a video of a performer, on device, using Vision's 3D body pose.
@available(iOS 17.0, macOS 14.0, *)
public enum BodyCapture {
    public enum CaptureError: Error, CustomStringConvertible {
        case noFrames, noBody
        public var description: String { self == .noFrames ? "Could not read frames from the video." : "No full body was detected — film the whole body, head to feet." }
    }

    static let map: [(CaptureJoint, VNHumanBodyPose3DObservation.JointName)] = [
        (.root, .root), (.spine, .spine), (.neck, .centerShoulder), (.head, .centerHead),
        (.leftShoulder, .leftShoulder), (.leftElbow, .leftElbow), (.leftWrist, .leftWrist),
        (.rightShoulder, .rightShoulder), (.rightElbow, .rightElbow), (.rightWrist, .rightWrist),
        (.leftHip, .leftHip), (.leftKnee, .leftKnee), (.leftAnkle, .leftAnkle),
        (.rightHip, .rightHip), (.rightKnee, .rightKnee), (.rightAnkle, .rightAnkle)]

    public static func extract(video url: URL, fps: Double = 12, maxSeconds: Double = 30, progress: (Double) -> Void = { _ in }) async throws -> MocapClip {
        let asset = AVURLAsset(url: url)
        let duration = min(maxSeconds, try await asset.load(.duration).seconds)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 60); gen.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 60)
        gen.maximumSize = CGSize(width: 960, height: 960)
        var frames: [[CaptureJoint: Vec3]] = []
        let n = max(1, Int(duration * fps))
        var last: [CaptureJoint: Vec3]?
        for i in 0..<n {
            let t = CMTime(seconds: Double(i) / fps, preferredTimescale: 600)
            guard let cg = try? await gen.image(at: t).image else { continue }
            let req = VNDetectHumanBodyPose3DRequest()
            try VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
            if let obs = req.results?.first {
                var f: [CaptureJoint: Vec3] = [:]
                for (ours, theirs) in map {
                    if let p = try? obs.recognizedPoint(theirs) {
                        let c = p.position.columns.3
                        f[ours] = Vec3(Double(c.x), Double(c.y), Double(c.z))
                    }
                }
                if f.count >= 12 { frames.append(f); last = f } else if let l = last { frames.append(l) }
            } else if let l = last { frames.append(l) }
            progress(Double(i + 1) / Double(n))
        }
        if frames.isEmpty { throw last == nil ? CaptureError.noBody : CaptureError.noFrames }
        return MocapClip(fps: fps, frames: frames, source: url.lastPathComponent)
    }
}
#endif
