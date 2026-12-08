#if canImport(ImageIO)
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import JarvisCore

/// CI helper: prints a small JPEG (base64) between markers so results can be inspected from job logs.
public enum DebugThumbnail {
    public static func print(_ img: RGBAImage, label: String, maxSide: Int = 200) {
        let k = Double(maxSide) / Double(max(img.width, img.height))
        let w = max(1, Int(Double(img.width) * k)), h = max(1, Int(Double(img.height) * k))
        var small = RGBAImage(width: w, height: h)
        for y in 0..<h { for x in 0..<w {
            let s = img.index(min(img.width - 1, Int(Double(x) / k)), min(img.height - 1, Int(Double(y) / k))), d = small.index(x, y)
            for c in 0..<4 { small.pixels[d + c] = img.pixels[s + c] }
        } }
        let data = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dst, ImageBridge.cgImage(small), [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
        CGImageDestinationFinalize(dst)
        Swift.print("THUMB-BEGIN \(label)\n" + (data as Data).base64EncodedString() + "\nTHUMB-END"); fflush(stdout)
    }
}
#endif
