#if canImport(CoreGraphics)
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import JarvisCore

public enum ImageBridge {
    public static func rgba(_ cg: CGImage, maxSide: Int? = nil) -> RGBAImage {
        var w = cg.width, h = cg.height
        if let m = maxSide, max(w, h) > m { let k = Double(m) / Double(max(w, h)); w = Int(Double(w) * k); h = Int(Double(h) * k) }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var img = RGBAImage(width: w, height: h)
        for i in 0..<(w * h * 4) { img.pixels[i] = Float(bytes[i]) / 255 }
        return img
    }

    public static func cgImage(_ img: RGBAImage) -> CGImage {
        var bytes = [UInt8](repeating: 255, count: img.width * img.height * 4)
        for i in 0..<bytes.count { bytes[i] = UInt8(max(0, min(255, (img.pixels[i] * 255).rounded()))) }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(width: img.width, height: img.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: img.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }

    public static func cgImageWithAlpha(_ img: RGBAImage) -> CGImage {
        var bytes = [UInt8](repeating: 0, count: img.width * img.height * 4)
        for i in 0..<(img.width * img.height) {
            let a = max(0, min(1, img.pixels[i * 4 + 3]))
            for c in 0..<3 { bytes[i * 4 + c] = UInt8(max(0, min(255, (img.pixels[i * 4 + c] * a * 255).rounded()))) }
            bytes[i * 4 + 3] = UInt8((a * 255).rounded())
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(width: img.width, height: img.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: img.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }

    public static func load(_ url: URL) throws -> CGImage {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw NSError(domain: "ImageBridge", code: 1, userInfo: [NSLocalizedDescriptionKey: "Cannot decode \(url.lastPathComponent)"])
        }
        return cg
    }

    public static func writePNG(_ cg: CGImage, to url: URL) throws {
        guard let dst = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(dst, cg, nil)
        guard CGImageDestinationFinalize(dst) else { throw CocoaError(.fileWriteUnknown) }
    }
}
#endif
