import Foundation
import AVFoundation
import Accelerate
import CoreImage
import UIKit
import Vision

/// A cast member prepared for the virtual stage: their approved reference image, matted out of its background with
/// on-device person segmentation, plus the mouth position found by Vision face landmarks.
struct PerformerPlate {
    var image: CIImage      // alpha-matted, extent starts at the origin
    var size: CGSize
    var mouth: CGRect?      // Core Image coordinates (origin bottom-left) inside the plate
    var face: CGRect?
    var segmented: Bool
}

enum PerformerCutout {
    static func make(from cg: CGImage) -> PerformerPlate {
        let base = CIImage(cgImage: cg)
        let e = base.extent
        var face: CGRect?
        var mouth: CGRect?
        let landmarks = VNDetectFaceLandmarksRequest()
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([landmarks])
        if let obs = landmarks.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }) {
            let bb = obs.boundingBox
            let fr = CGRect(x: bb.minX * e.width, y: bb.minY * e.height, width: bb.width * e.width, height: bb.height * e.height)
            face = fr
            if let lips = obs.landmarks?.outerLips, lips.pointCount > 2 {
                let pts = lips.normalizedPoints.map { CGPoint(x: fr.minX + CGFloat($0.x) * fr.width, y: fr.minY + CGFloat($0.y) * fr.height) }
                let xs = pts.map(\.x), ys = pts.map(\.y)
                mouth = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: max(2, ys.max()! - ys.min()!))
            } else {
                mouth = CGRect(x: fr.midX - fr.width * 0.18, y: fr.minY + fr.height * 0.16, width: fr.width * 0.36, height: fr.height * 0.1)
            }
        }
        var matte = FootageVFX.personMask(for: base, quality: .accurate)
        let segmented = matte != nil
        if matte == nil {
            // No person found by segmentation: soft oval vignette (clearly a fallback; still keeps the actor's real image).
            let r = min(e.width, e.height)
            matte = VFXLibrary.radial(center: CGPoint(x: e.midX, y: e.height * 0.48), radius: r * 0.55,
                                      color: CIColor(red: 1, green: 1, blue: 1, alpha: 1), extent: e)
                .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 2.2])
                .composited(over: CIImage(color: .black).cropped(to: e))
        }
        // Fade the bottom edge so cropped shoulders/waist melt into the set instead of ending in a hard line.
        let fade = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 0, y: e.height * 0.16),
            "inputColor0": CIColor(red: 0, green: 0, blue: 0), "inputColor1": CIColor(red: 1, green: 1, blue: 1)])?.outputImage?.cropped(to: e)
        var mask = matte!
        if let fade { mask = mask.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: fade]) }
        let clear = CIImage(color: .clear).cropped(to: e)
        let cut = base.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear, kCIInputMaskImageKey: mask]).cropped(to: e)
        return PerformerPlate(image: cut, size: e.size, mouth: mouth, face: face, segmented: segmented)
    }

    /// Lip flap: opens the jaw by `openness` (0…1). A 2.5D puppet animation driven by the dialogue's loudness —
    /// it moves in time with the line, but it is not photoreal lip-sync.
    static func animateMouth(_ plate: PerformerPlate, openness: Double) -> CIImage {
        guard openness > 0.03, let m = plate.mouth else { return plate.image }
        let e = plate.image.extent
        let drop = m.height * 0.6 * openness
        // Dark mouth interior.
        let rx = m.width * 0.42
        let sy = max(0.05, (drop * 1.15 + m.height * 0.15) / (rx * 2))
        let interior = VFXLibrary.radial(center: .zero, radius: rx, color: CIColor(red: 0.13, green: 0.03, blue: 0.04, alpha: 0.95),
                                         extent: CGRect(x: -rx, y: -rx, width: rx * 2, height: rx * 2))
            .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.8])
            .transformed(by: CGAffineTransform(scaleX: 1, y: sy).concatenating(CGAffineTransform(translationX: m.midX, y: m.midY - drop * 0.45)))
        // Lower lip + chin moved down.
        let jawRect = CGRect(x: m.minX - m.width * 0.35, y: m.minY - m.height * 1.8, width: m.width * 1.7, height: m.midY - (m.minY - m.height * 1.8))
        let jaw = plate.image.cropped(to: jawRect).transformed(by: CGAffineTransform(translationX: 0, y: -drop))
        let featherR = jawRect.width * 0.5
        let feather = VFXLibrary.radial(center: .zero, radius: featherR, color: CIColor(red: 1, green: 1, blue: 1, alpha: 1),
                                        extent: CGRect(x: -featherR, y: -featherR, width: featherR * 2, height: featherR * 2))
            .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.6])
            .transformed(by: CGAffineTransform(scaleX: 1, y: jawRect.height / jawRect.width).concatenating(CGAffineTransform(translationX: jawRect.midX, y: jawRect.midY - drop)))
        let softJaw = jaw.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: e),
                                                                         kCIInputMaskImageKey: feather.composited(over: CIImage(color: .black).cropped(to: e))])
        return softJaw.composited(over: interior.composited(over: plate.image)).cropped(to: e)
    }
}

/// Loudness per video frame, used to drive the mouth (fast attack, slower release).
enum AudioEnvelope {
    static func perFrame(url: URL, fps: Int) -> [Float] {
        guard let file = try? AVAudioFile(forReading: url) else { return [] }
        let fmt = file.processingFormat
        let n = AVAudioFrameCount(file.length)
        guard n > 0, let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: n), (try? file.read(into: buf)) != nil,
              let d = buf.floatChannelData?[0] else { return [] }
        return envelope(UnsafeBufferPointer(start: d, count: Int(buf.frameLength)), sampleRate: fmt.sampleRate, fps: fps)
    }

    static func envelope(_ samples: UnsafeBufferPointer<Float>, sampleRate: Double, fps: Int) -> [Float] {
        let hop = max(1, Int(sampleRate) / max(1, fps))
        guard let base = samples.baseAddress, samples.count > 0 else { return [] }
        var raw: [Float] = []
        var i = 0
        while i < samples.count {
            var r: Float = 0
            vDSP_rmsqv(base + i, 1, &r, vDSP_Length(min(hop, samples.count - i)))
            raw.append(r)
            i += hop
        }
        let peak = raw.max() ?? 0
        guard peak > 0 else { return raw.map { _ in 0 } }
        var smooth: Float = 0
        return raw.map { v in
            let x = min(1, v / (peak * 0.7))
            smooth = x > smooth ? x : smooth * 0.55 + x * 0.45
            return smooth < 0.08 ? 0 : smooth
        }
    }
}
