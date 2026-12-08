import Foundation
import AVFoundation
import UIKit
import CoreImage

/// Renders real H.264 video clips on-device: title cards, credits and clearly-labelled motion previews.
enum TitleRenderer {
    struct Card {
        var lines: [String]
        var subtitle: String? = nil
        var seconds: Double = 3
    }

    static func drawCard(_ card: Card, size: CGSize, alpha: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let gold = UIColor(red: 0.851, green: 0.749, blue: 0.478, alpha: alpha)
            let white = UIColor(white: 0.95, alpha: alpha)
            let base = size.height / 18
            var y = size.height / 2 - CGFloat(card.lines.count) * base * 0.8
            for (i, line) in card.lines.enumerated() {
                let font = UIFont(name: "Didot", size: i == 0 ? base * 1.1 : base * 0.7) ?? UIFont.systemFont(ofSize: base)
                let para = NSMutableParagraphStyle(); para.alignment = .center
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: i == 0 ? white : gold, .kern: base * 0.18, .paragraphStyle: para]
                let str = NSAttributedString(string: line.uppercased(), attributes: attrs)
                let h = str.boundingRect(with: CGSize(width: size.width * 0.9, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin, context: nil).height
                str.draw(in: CGRect(x: size.width * 0.05, y: y, width: size.width * 0.9, height: h))
                y += h + base * 0.5
            }
            if let sub = card.subtitle {
                let para = NSMutableParagraphStyle(); para.alignment = .center
                let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: base * 0.4, weight: .medium), .foregroundColor: gold.withAlphaComponent(alpha * 0.8), .kern: base * 0.12, .paragraphStyle: para]
                NSAttributedString(string: sub.uppercased(), attributes: attrs).draw(in: CGRect(x: 0, y: size.height * 0.82, width: size.width, height: base))
            }
        }
    }

    /// Writes frames produced by `frame(t)` (t in 0…1) to a movie file.
    static func writeMovie(to url: URL, size: CGSize, seconds: Double, fps: Int32 = 30, frame: (Double) -> CGImage?) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let w = Int(size.width) / 2 * 2, h = Int(size.height) / 2 * 2
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? NSError(domain: "ZMF", code: 1) }
        writer.startSession(atSourceTime: .zero)
        let total = max(1, Int(seconds * Double(fps)))
        for i in 0..<total {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            guard let pool = adaptor.pixelBufferPool else { break }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
            guard let buffer = pb, let img = frame(Double(i) / Double(total)) else { continue }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h, bitsPerComponent: 8,
                                   bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: fps))
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? NSError(domain: "ZMF", code: 2) }
    }

    /// Fast path for GPU-composited frames: Core Image renders each frame straight into the encoder's pixel buffer
    /// (no CGImage round trip, no CPU redraw). `frame(index, progress)` returns a frame with its extent at the origin.
    static func writeMovieCI(to url: URL, size: CGSize, seconds: Double, fps: Int32 = 24, context: CIContext,
                             frame: (Int, Double) -> CIImage?) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let w = Int(size.width) / 2 * 2, h = Int(size.height) / 2 * 2
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: w * h * 6, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? NSError(domain: "ZMF", code: 1) }
        writer.startSession(atSourceTime: .zero)
        let total = max(1, Int(seconds * Double(fps)))
        let bounds = CGRect(x: 0, y: 0, width: w, height: h)
        let space = CGColorSpaceCreateDeviceRGB()
        for i in 0..<total {
            try Task.checkCancellation()
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
            guard let pool = adaptor.pixelBufferPool else { break }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
            guard let buffer = pb, let img = frame(i, Double(i) / Double(total)) else { continue }
            context.render(img.cropped(to: bounds), to: buffer, bounds: bounds, colorSpace: space)
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: fps))
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? NSError(domain: "ZMF", code: 2) }
    }

    static func renderCard(_ card: Card, size: CGSize) async throws -> URL {
        let url = MediaStore.newURL(in: MediaStore.temp, ext: "mp4")
        // Pre-render a few alpha steps to keep it fast.
        let steps = 12
        let frames = (0...steps).map { drawCard(card, size: size, alpha: CGFloat($0) / CGFloat(steps)).cgImage }
        try await writeMovie(to: url, size: size, seconds: card.seconds) { t in
            let fade = min(1, min(t / 0.2, (1 - t) / 0.2))
            return frames[max(0, min(steps, Int(fade * Double(steps))))]
        }
        return url
    }

    /// A camera move over a still image. Always watermarked "MOTION PREVIEW — NOT FILMED FOOTAGE".
    static func renderMotionPreview(image: UIImage, size: CGSize, seconds: Double, label: String) async throws -> URL {
        let url = MediaStore.newURL(in: MediaStore.video, ext: "mp4")
        guard let cg = image.cgImage else { throw NSError(domain: "ZMF", code: 3) }
        let iw = CGFloat(cg.width), ih = CGFloat(cg.height)
        let fill = max(size.width / iw, size.height / ih)
        let watermark = drawWatermark(size: size, text: "MOTION PREVIEW — NOT FILMED FOOTAGE · \(label)")
        try await writeMovie(to: url, size: size, seconds: seconds) { t in
            let zoom = fill * (1.0 + 0.12 * t)
            let w = iw * zoom, h = ih * zoom
            let dx = (size.width - w) / 2 - CGFloat(t) * size.width * 0.03
            let dy = (size.height - h) / 2
            let r = UIGraphicsImageRenderer(size: size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
            return r.image { ctx in
                UIColor.black.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
                UIImage(cgImage: cg).draw(in: CGRect(x: dx, y: dy, width: w, height: h))
                watermark.draw(in: CGRect(origin: .zero, size: size))
            }.cgImage
        }
        return url
    }

    static func drawWatermark(size: CGSize, text: String) -> UIImage {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = false
        return UIGraphicsImageRenderer(size: size, format: f).image { _ in
            let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.monospacedSystemFont(ofSize: max(12, size.height / 40), weight: .bold),
                                                        .foregroundColor: UIColor(red: 1, green: 0.8, blue: 0.3, alpha: 0.9),
                                                        .backgroundColor: UIColor.black.withAlphaComponent(0.55)]
            NSAttributedString(string: "  " + text + "  ", attributes: attrs).draw(at: CGPoint(x: size.width * 0.03, y: size.height * 0.04))
        }
    }

    static func poster(title: String, tagline: String, background: UIImage?, size: CGSize = CGSize(width: 1080, height: 1600)) -> UIImage {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1
        return UIGraphicsImageRenderer(size: size, format: f).image { ctx in
            UIColor.black.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
            if let bg = background {
                let s = max(size.width / bg.size.width, size.height / bg.size.height)
                let w = bg.size.width * s, h = bg.size.height * s
                bg.draw(in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h))
            }
            let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [UIColor.clear.cgColor, UIColor.black.cgColor] as CFArray, locations: [0.45, 1])!
            ctx.cgContext.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            let para = NSMutableParagraphStyle(); para.alignment = .center
            NSAttributedString(string: title.uppercased(), attributes: [.font: UIFont(name: "Didot-Bold", size: 110) ?? .boldSystemFont(ofSize: 100), .foregroundColor: UIColor.white, .kern: 8, .paragraphStyle: para])
                .draw(in: CGRect(x: 40, y: size.height * 0.70, width: size.width - 80, height: 300))
            NSAttributedString(string: tagline.uppercased(), attributes: [.font: UIFont.systemFont(ofSize: 34, weight: .medium), .foregroundColor: UIColor(red: 0.851, green: 0.749, blue: 0.478, alpha: 1), .kern: 6, .paragraphStyle: para])
                .draw(in: CGRect(x: 40, y: size.height * 0.90, width: size.width - 80, height: 60))
            NSAttributedString(string: "ZMF HOLLYWOOD STUDIOS", attributes: [.font: UIFont.systemFont(ofSize: 24, weight: .semibold), .foregroundColor: UIColor.white.withAlphaComponent(0.7), .kern: 8, .paragraphStyle: para])
                .draw(in: CGRect(x: 40, y: 60, width: size.width - 80, height: 40))
        }
    }
}
