import Foundation
import Vision
import CoreImage
import AVFoundation
import UIKit

/// Real, measured quality signals from Apple Vision + Core Image. Kept separate from career XP.
enum QualityAnalyzer {
    static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    static func sharpnessAndExposure(_ image: CGImage) -> (sharpness: Double, exposure: Double) {
        let ci = CIImage(cgImage: image)
        let scale = 256.0 / Double(max(image.width, image.height))
        let small = ci.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        // Edge energy as a sharpness proxy.
        let edges = small.applyingFilter("CIEdges", parameters: [kCIInputIntensityKey: 4.0])
        let edgeMean = average(edges)
        let lum = average(small)
        return (min(1, edgeMean * 6), lum)
    }

    static func average(_ image: CIImage) -> Double {
        let extent = image.extent
        guard !extent.isInfinite, extent.width > 0 else { return 0 }
        let f = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: image, kCIInputExtentKey: CIVector(cgRect: extent)])
        guard let out = f?.outputImage else { return 0 }
        var px = [UInt8](repeating: 0, count: 4)
        ciContext.render(out, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        return (0.2126 * Double(px[0]) + 0.7152 * Double(px[1]) + 0.0722 * Double(px[2])) / 255
    }

    static func faceObservation(_ image: CGImage) -> VNFaceObservation? {
        let req = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: image).perform([req])
        return req.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width })
    }

    static func featurePrint(_ image: CGImage) -> VNFeaturePrintObservation? {
        // Crop to the face if present so the print reflects identity more than background.
        var target = image
        if let face = faceObservation(image) {
            let w = CGFloat(image.width), h = CGFloat(image.height)
            let r = face.boundingBox
            let rect = CGRect(x: r.minX * w, y: (1 - r.maxY) * h, width: r.width * w, height: r.height * h).insetBy(dx: -r.width * w * 0.25, dy: -r.height * h * 0.25)
            if let c = image.cropping(to: rect.intersection(CGRect(x: 0, y: 0, width: w, height: h))) { target = c }
        }
        let req = VNGenerateImageFeaturePrintRequest()
        try? VNImageRequestHandler(cgImage: target).perform([req])
        return req.results?.first
    }

    static func identityDistance(_ a: CGImage, _ b: CGImage) -> Double? {
        guard let fa = featurePrint(a), let fb = featurePrint(b) else { return nil }
        var d: Float = 0
        do { try fa.computeDistance(&d, to: fb) } catch { return nil }
        return Double(d)
    }

    static func analyze(image: CGImage, reference: CGImage?) -> QualityReport {
        var r = QualityReport()
        let se = sharpnessAndExposure(image)
        r.sharpness = se.sharpness
        r.exposure = se.exposure
        if let face = faceObservation(image) {
            r.faceDetected = true
            r.faceConfidence = Double(face.confidence)
        }
        if let reference { r.identityDistance = identityDistance(image, reference) }
        if r.sharpness < 0.15 { r.notes.append("Soft focus — consider replacing the take.") }
        if r.exposure < 0.18 { r.notes.append("Underexposed.") }
        if r.exposure > 0.85 { r.notes.append("Overexposed.") }
        if let c = r.identityConsistency, c < 0.5 { r.notes.append("Identity drift from the approved reference — strengthen reference conditioning or pick a closer reference.") }
        return r
    }

    /// Samples the middle frame of a video take.
    static func analyze(videoURL: URL, reference: CGImage?) async -> QualityReport {
        let asset = AVURLAsset(url: videoURL)
        let duration = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 1280, height: 1280)
        let t = CMTime(seconds: max(0, duration / 2), preferredTimescale: 600)
        guard let cg = try? await gen.image(at: t).image else {
            var r = QualityReport(); r.notes.append("Could not read frames."); return r
        }
        var r = analyze(image: cg, reference: reference)
        r.durationSeconds = duration
        return r
    }

    static func referenceImage(for actor: DigitalActor) -> CGImage? {
        let approved = actor.references.filter { $0.approved && $0.referenceKind != .video && $0.referenceKind != .motion }
        let best = approved.sorted { $0.measuredSharpness > $1.measuredSharpness }.first
        return MediaStore.image(best?.fileName ?? actor.headshotFile)?.cgImage
    }
}
