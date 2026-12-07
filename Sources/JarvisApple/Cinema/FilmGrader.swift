#if canImport(CoreImage)
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreGraphics
import Foundation
import JarvisCore

/// GPU film finishing for a FilmLook: 3D LUT grade, halation, bloom, vignette, animated grain, letterbox.
public final class FilmGrader {
    public let look: FilmLook
    let cubeData: Data, cubeSize = 33
    let noise: CIImage

    public init(look: FilmLook) {
        self.look = look
        cubeData = look.lut(size: 33).withUnsafeBufferPointer { Data(buffer: $0) }
        noise = CIFilter.randomGenerator().outputImage!
    }

    /// Applies the colour LUT only (useful for verification).
    public func colour(_ img: CIImage) -> CIImage {
        let f = CIFilter.colorCubeWithColorSpace()
        f.inputImage = img; f.cubeDimension = Float(cubeSize); f.cubeData = cubeData
        f.colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        return f.outputImage ?? img
    }

    public func grade(_ input: CIImage, time: Double) -> CIImage {
        let ext = input.extent, H = ext.height
        var img = colour(input)
        if look.halation > 0 {
            // Highlights → red-orange glow (film halation) added back softly.
            let key = CIFilter.colorMatrix()
            key.inputImage = img
            let k: CGFloat = 4
            key.rVector = CIVector(x: 0.2126 * k, y: 0.7152 * k, z: 0.0722 * k, w: 0)
            key.gVector = CIVector(x: 0.2126 * k * 0.35, y: 0.7152 * k * 0.35, z: 0.0722 * k * 0.35, w: 0)
            key.bVector = CIVector(x: 0.2126 * k * 0.12, y: 0.7152 * k * 0.12, z: 0.0722 * k * 0.12, w: 0)
            key.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
            key.biasVector = CIVector(x: -0.8 * k, y: -0.8 * k * 0.35, z: -0.8 * k * 0.12, w: 0)
            let glow = key.outputImage!.applyingFilter("CIColorClamp").clampedToExtent()
                .applyingGaussianBlur(sigma: Double(H) * 0.008).cropped(to: ext)
                .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: CGFloat(look.halation) * 0.6, y: 0, z: 0, w: 0),
                                                               "inputGVector": CIVector(x: 0, y: CGFloat(look.halation) * 0.6, z: 0, w: 0),
                                                               "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(look.halation) * 0.6, w: 0)])
            img = glow.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: ext)
        }
        if look.bloom > 0 {
            let b = CIFilter.bloom(); b.inputImage = img.clampedToExtent(); b.radius = Float(H * 0.02); b.intensity = Float(look.bloom * 0.6)
            img = b.outputImage!.cropped(to: ext)
        }
        if look.vignette > 0 {
            let v = CIFilter.vignetteEffect(); v.inputImage = img
            v.center = CGPoint(x: ext.midX, y: ext.midY); v.radius = Float(hypot(ext.width, ext.height) * 0.42)
            v.intensity = Float(look.vignette * 0.8); v.falloff = 0.6
            img = v.outputImage!.cropped(to: ext)
        }
        if look.grain > 0 {
            // Fresh grain every frame: offset the random field by time; mono, centred on 0.5, soft-light blended.
            let off = CGFloat((time * 7919).truncatingRemainder(dividingBy: 4096))
            let amp = CGFloat(look.grain) * 0.18
            let g = noise.transformed(by: CGAffineTransform(translationX: -off, y: -off * 0.61)).cropped(to: ext)
                .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: amp, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: amp, y: 0, z: 0, w: 0),
                                                           "inputBVector": CIVector(x: amp, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                                                           "inputBiasVector": CIVector(x: 0.5 - amp / 2, y: 0.5 - amp / 2, z: 0.5 - amp / 2, w: 0)])
            img = g.applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: ext)
        }
        if look.aspect > 0, ext.width / ext.height < CGFloat(look.aspect) - 0.01 {
            let picH = ext.width / CGFloat(look.aspect), bar = (ext.height - picH) / 2
            let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0))
            img = black.cropped(to: CGRect(x: ext.minX, y: ext.minY, width: ext.width, height: bar)).composited(over: img)
            img = black.cropped(to: CGRect(x: ext.minX, y: ext.maxY - bar, width: ext.width, height: bar)).composited(over: img)
        }
        return img.cropped(to: ext)
    }
}
#endif
