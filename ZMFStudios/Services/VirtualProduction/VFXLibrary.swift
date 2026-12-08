import Foundation
import AVFoundation
import CoreImage
import UIKit
import Vision

/// Visual effects rendered on-device with Core Image + Core Graphics. Every effect is procedural (maths, no assets),
/// deterministic for a given seed, and works on both Virtual Production renders and real filmed footage.
enum VFXEffect: String, CaseIterable, Identifiable, Codable {
    case rain = "Rain", snow = "Snow", sparks = "Sparks", embers = "Fire Embers", magic = "Magic Particles"
    case bubbles = "Underwater Bubbles", caustics = "Underwater Caustics", fog = "Fog & Haze", dust = "Dust Motes"
    case lightning = "Lightning Flash", explosionFlash = "Explosion Flash", lensFlare = "Lens Flare", lightLeak = "Light Leak"
    case filmBurn = "Film Burn", cameraShake = "Camera Shake", glitch = "Hologram Glitch", nightVision = "Night Vision"
    var id: String { rawValue }

    var isParticle: Bool { [.rain, .snow, .sparks, .embers, .magic, .bubbles, .dust].contains(self) }

    var systemImage: String {
        switch self {
        case .rain: "cloud.rain"
        case .snow: "snowflake"
        case .sparks, .embers: "flame"
        case .magic: "sparkles"
        case .bubbles, .caustics: "drop"
        case .fog: "cloud.fog"
        case .dust: "aqi.low"
        case .lightning: "cloud.bolt"
        case .explosionFlash: "burst"
        case .lensFlare: "sun.max"
        case .lightLeak, .filmBurn: "camera.filters"
        case .cameraShake: "iphone.radiowaves.left.and.right"
        case .glitch: "waveform.path"
        case .nightVision: "eye"
        }
    }

    /// Effects suggested by the words of a scene / shot (the director can change them).
    static func suggested(for text: String) -> [VFXEffect] {
        let s = text.lowercased()
        var out: [VFXEffect] = []
        let map: [(String, VFXEffect)] = [("rain", .rain), ("storm", .lightning), ("thunder", .lightning), ("snow", .snow), ("christmas", .snow),
                                          ("fire", .embers), ("burn", .embers), ("spark", .sparks), ("weld", .sparks), ("magic", .magic),
                                          ("spell", .magic), ("portal", .magic), ("underwater", .caustics), ("underwater", .bubbles),
                                          ("swim", .caustics), ("fog", .fog), ("mist", .fog), ("smoke", .fog), ("dust", .dust),
                                          ("explo", .explosionFlash), ("sunset", .lensFlare), ("sun ", .lensFlare), ("hologram", .glitch),
                                          ("earthquake", .cameraShake), ("crash", .cameraShake), ("night vision", .nightVision), ("memory", .lightLeak),
                                          ("flashback", .filmBurn)]
        for (k, e) in map where s.contains(k) && !out.contains(e) { out.append(e) }
        return Array(out.prefix(3))
    }
}

enum VFXLibrary {
    /// Applies `effects` to a frame whose extent starts at the origin. `t` is seconds into the shot.
    static func apply(_ effects: [VFXEffect], to input: CIImage, t: Double, duration: Double, seed: UInt64) -> CIImage {
        guard !effects.isEmpty else { return input }
        let extent = input.extent
        let size = extent.size
        var img = input
        let set = Set(effects)

        if set.contains(.cameraShake) {
            let o = shakeOffset(t: t, amplitude: size.height * 0.012, seed: seed)
            let s: CGFloat = 1.05
            img = img.transformed(by: CGAffineTransform(translationX: -size.width / 2, y: -size.height / 2)
                .concatenating(CGAffineTransform(scaleX: s, y: s))
                .concatenating(CGAffineTransform(translationX: size.width / 2 + o.x, y: size.height / 2 + o.y)))
                .cropped(to: extent)
        }
        if set.contains(.caustics) {
            img = img.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0.55, y: 0.05, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0.85, z: 0.1, w: 0),
                "inputBVector": CIVector(x: 0, y: 0.1, z: 1.0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0.03, z: 0.08, w: 0)])
            let field = lowResField(cols: 64, rows: 36) { x, y in
                let v = abs(sin(x * 0.9 + t * 1.3 + sin(y * 0.7 + t)) * sin(y * 1.1 - t * 0.9 + sin(x * 0.5 - t * 0.6)))
                return pow(1 - v, 6)
            }
            let light = scaled(field, to: size, blur: size.height * 0.006)
                .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0.25, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0.45, y: 0, z: 0, w: 0),
                                                              "inputBVector": CIVector(x: 0.5, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
            img = light.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: extent)
        }
        if set.contains(.nightVision) {
            img = img.applyingFilter("CIPhotoEffectMono")
                .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0.3, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 1.25, y: 0, z: 0, w: 0),
                                                              "inputBVector": CIVector(x: 0.3, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: 0, y: 0.04, z: 0, w: 0)])
                .applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: 1.4, kCIInputRadiusKey: 1.2])
        }
        if set.contains(.lightning) {
            let local = t.truncatingRemainder(dividingBy: 3.7)
            let k = flash(local, at: 0.8, length: 0.09) + flash(local, at: 1.0, length: 0.06) * 0.7
            if k > 0 {
                img = img.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 2.2 * k])
                    .applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 6500 + 3500 * k, y: 0)])
            }
        }
        if set.contains(.explosionFlash) {
            let local = t - min(0.6, duration * 0.2)
            if local > 0 {
                let k = exp(-local * 2.2)
                let glow = radial(center: CGPoint(x: size.width * 0.55, y: size.height * 0.4), radius: size.height * (0.4 + 0.5 * (1 - k)),
                                  color: CIColor(red: 1, green: 0.55, blue: 0.15, alpha: 0.85 * k), extent: extent)
                img = glow.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: img.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 1.4 * k])])
                    .cropped(to: extent)
            }
        }
        if set.contains(.fog) {
            let field = lowResField(cols: 48, rows: 27) { x, y in
                0.5 + 0.25 * sin(x * 0.31 + t * 0.35) * sin(y * 0.45 - t * 0.22) + 0.25 * sin(x * 0.12 - t * 0.15 + y * 0.2)
            }
            let mask = scaled(field, to: size, blur: size.height * 0.03)
                .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0.6, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0.6, y: 0, z: 0, w: 0),
                                                              "inputBVector": CIVector(x: 0.6, y: 0, z: 0, w: 0)])
            let haze = CIImage(color: CIColor(red: 0.78, green: 0.8, blue: 0.84)).cropped(to: extent)
            img = haze.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: img, kCIInputMaskImageKey: mask]).cropped(to: extent)
        }
        if let particles = particleLayer(effects.filter(\.isParticle), t: t, size: size, seed: seed) {
            img = particles.composited(over: img)
        }
        if set.contains(.lensFlare) {
            let p = min(1, t / max(0.1, duration))
            let c = CGPoint(x: size.width * (0.15 + 0.7 * p), y: size.height * 0.8)
            var flare = radial(center: c, radius: size.height * 0.35, color: CIColor(red: 1, green: 0.85, blue: 0.6, alpha: 0.6), extent: extent)
            let streak = radial(center: .zero, radius: size.width * 0.5, color: CIColor(red: 0.55, green: 0.7, blue: 1, alpha: 0.55), extent: CGRect(x: -size.width, y: -size.height, width: size.width * 2, height: size.height * 2))
                .transformed(by: CGAffineTransform(scaleX: 1, y: 0.025).concatenating(CGAffineTransform(translationX: c.x, y: c.y)))
            flare = streak.composited(over: flare)
            let mid = CGPoint(x: size.width / 2, y: size.height / 2)
            for (k, f) in [0.6, 1.25, 1.7].enumerated() {
                let gc = CGPoint(x: c.x + (mid.x - c.x) * f * 2 / 1.7, y: c.y + (mid.y - c.y) * f * 2 / 1.7)
                let ghost = radial(center: gc, radius: size.height * (0.05 + 0.03 * Double(k)), color: CIColor(red: 0.5, green: 0.9, blue: 0.7, alpha: 0.18), extent: extent)
                flare = ghost.composited(over: flare)
            }
            img = flare.cropped(to: extent).applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: extent)
        }
        if set.contains(.lightLeak) {
            let a = 0.22 + 0.18 * sin(t * 0.9 + 1)
            let leak = radial(center: CGPoint(x: -size.width * 0.05, y: size.height * (0.6 + 0.2 * sin(t * 0.4))), radius: size.width * 0.75,
                              color: CIColor(red: 1, green: 0.45, blue: 0.2, alpha: a), extent: extent)
            img = leak.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: extent)
        }
        if set.contains(.filmBurn) {
            let p = t / max(0.1, duration)
            if p > 0.7 {
                let k = (p - 0.7) / 0.3
                let burn = radial(center: CGPoint(x: size.width * 1.05, y: size.height * 0.3), radius: size.width * (0.2 + 1.2 * k),
                                  color: CIColor(red: 1, green: 0.5 + 0.4 * k, blue: 0.1 + 0.6 * k, alpha: min(1, 0.4 + k)), extent: extent)
                img = burn.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: img]).cropped(to: extent)
            }
        }
        if set.contains(.glitch) {
            let local = t.truncatingRemainder(dividingBy: 1.3)
            if local < 0.14 {
                let off = size.height * 0.012
                let r = img.applyingFilter("CIColorMatrix", parameters: ["inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0)])
                    .transformed(by: CGAffineTransform(translationX: off, y: 0))
                let gb = img.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0)])
                    .transformed(by: CGAffineTransform(translationX: -off, y: 0))
                img = r.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: gb]).cropped(to: extent)
            }
            img = img.applyingFilter("CIColorMatrix", parameters: ["inputBiasVector": CIVector(x: 0, y: 0.02, z: 0.05, w: 0)])
        }
        return img.cropped(to: extent)
    }

    static func shakeOffset(t: Double, amplitude: Double, seed: UInt64) -> CGPoint {
        let ph = Double(seed % 997)
        let x = sin(t * 23 + ph) * 0.6 + sin(t * 37 + ph * 0.3) * 0.4
        let y = sin(t * 19 + ph * 0.7) * 0.6 + sin(t * 41 + ph) * 0.4
        return CGPoint(x: x * amplitude, y: y * amplitude)
    }

    static func flash(_ t: Double, at start: Double, length: Double) -> Double {
        guard t >= start, t <= start + length else { return 0 }
        return 1 - (t - start) / length
    }

    static func radial(center: CGPoint, radius: Double, color: CIColor, extent: CGRect) -> CIImage {
        let f = CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(x: center.x, y: center.y), "inputRadius0": 0, "inputRadius1": max(1, radius),
            "inputColor0": color, "inputColor1": CIColor(red: color.red, green: color.green, blue: color.blue, alpha: 0)])
        return (f?.outputImage ?? CIImage.empty()).cropped(to: extent)
    }

    /// A small grayscale field computed per cell, used for caustics and fog (cheap: a few thousand evaluations per frame).
    static func lowResField(cols: Int, rows: Int, _ fn: (Double, Double) -> Double) -> CIImage {
        var bytes = [UInt8](repeating: 0, count: cols * rows)
        for y in 0..<rows {
            for x in 0..<cols {
                bytes[y * cols + x] = UInt8(max(0, min(255, fn(Double(x), Double(y)) * 255)))
            }
        }
        let data = Data(bytes)
        guard let provider = CGDataProvider(data: data as CFData),
              let cg = CGImage(width: cols, height: rows, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: cols, space: CGColorSpaceCreateDeviceGray(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: cols, height: rows)) }
        return CIImage(cgImage: cg)
    }

    static func scaled(_ img: CIImage, to size: CGSize, blur: Double) -> CIImage {
        let e = img.extent
        let out = img.samplingLinear().transformed(by: CGAffineTransform(scaleX: size.width / e.width, y: size.height / e.height))
        let rect = CGRect(origin: .zero, size: size)
        return blur > 0 ? out.clampedToExtent().applyingGaussianBlur(sigma: blur).cropped(to: rect) : out.cropped(to: rect)
    }

    // MARK: Particles (Core Graphics, deterministic per seed)

    static func particleLayer(_ effects: [VFXEffect], t: Double, size: CGSize, seed: UInt64) -> CIImage? {
        guard !effects.isEmpty else { return nil }
        let w = Int(size.width), h = Int(size.height)
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        for (i, e) in effects.enumerated() { drawParticles(e, in: ctx, t: t, size: size, seed: seed &+ UInt64(i * 7919)) }
        guard let cg = ctx.makeImage() else { return nil }
        return CIImage(cgImage: cg)
    }

    private static func frac(_ x: Double) -> Double { x - floor(x) }

    static func drawParticles(_ e: VFXEffect, in ctx: CGContext, t: Double, size: CGSize, seed: UInt64) {
        var rng = SeededRandom(seed: seed)
        let W = Double(size.width), H = Double(size.height), s = H / 720
        ctx.setLineCap(.round)
        switch e {
        case .rain:
            ctx.setStrokeColor(UIColor(white: 0.85, alpha: 0.38).cgColor)
            ctx.setLineWidth(1.3 * s)
            for _ in 0..<380 {
                let x0 = rng.unit(), y0 = rng.unit(), sp = 1.7 + rng.unit() * 0.9, len = (18 + rng.unit() * 26) * s
                let y = frac(y0 - sp * t) * (H + len) - len
                let x = frac(x0 + 0.12 * sp * t) * W
                ctx.move(to: CGPoint(x: x, y: y)); ctx.addLine(to: CGPoint(x: x - len * 0.12, y: y + len))
            }
            ctx.strokePath()
        case .snow:
            for _ in 0..<240 {
                let x0 = rng.unit(), y0 = rng.unit(), sp = 0.08 + rng.unit() * 0.16, r = (1.5 + rng.unit() * 3) * s, ph = rng.unit() * 6
                let y = frac(y0 - sp * t) * H
                let x = frac(x0 + 0.02 * sin(t * 1.3 + ph)) * W
                ctx.setFillColor(UIColor(white: 1, alpha: 0.55 + 0.35 * rng.unit()).cgColor)
                ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            }
        case .sparks:
            ctx.setLineWidth(2 * s)
            for _ in 0..<130 {
                let x0 = rng.unit(), y0 = rng.unit(), sp = 0.4 + rng.unit() * 0.9, dx = (rng.unit() - 0.5) * 0.4, ph = rng.unit() * 10
                let y = frac(y0 + sp * t) * H
                let x = (x0 * 0.5 + 0.25) * W + dx * W * frac(y0 + sp * t)
                let a = 0.5 + 0.5 * sin(t * 30 + ph)
                ctx.setStrokeColor(UIColor(red: 1, green: 0.7 + 0.3 * rng.unit(), blue: 0.25, alpha: a).cgColor)
                ctx.move(to: CGPoint(x: x, y: y)); ctx.addLine(to: CGPoint(x: x - dx * 30 * s, y: y - 12 * s * sp))
                ctx.strokePath()
            }
        case .embers:
            for _ in 0..<90 {
                let x0 = rng.unit(), y0 = rng.unit(), sp = 0.05 + rng.unit() * 0.12, r = (1.5 + rng.unit() * 2.5) * s, ph = rng.unit() * 6
                let y = frac(y0 + sp * t) * H
                let x = frac(x0 + 0.03 * sin(t * 0.9 + ph)) * W
                let a = 0.45 + 0.45 * sin(t * 3 + ph)
                ctx.setFillColor(UIColor(red: 1, green: 0.45, blue: 0.1, alpha: a * 0.25).cgColor)
                ctx.fillEllipse(in: CGRect(x: x - r * 3, y: y - r * 3, width: r * 6, height: r * 6))
                ctx.setFillColor(UIColor(red: 1, green: 0.75, blue: 0.3, alpha: a).cgColor)
                ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            }
        case .magic:
            let colors = [UIColor(red: 0.75, green: 0.5, blue: 1, alpha: 1), UIColor(red: 0.4, green: 0.9, blue: 1, alpha: 1), UIColor(red: 1, green: 0.85, blue: 0.45, alpha: 1)]
            for i in 0..<150 {
                let a0 = rng.unit() * 2 * .pi, r0 = 0.12 + rng.unit() * 0.32, w = 0.3 + rng.unit() * 0.9, ph = rng.unit() * 6, rise = rng.unit() * 0.08
                let ang = a0 + w * t
                let x = W * 0.5 + cos(ang) * r0 * H * 1.1
                let y = H * 0.45 + sin(ang) * r0 * H * 0.55 + rise * H * t
                let tw = max(0, sin(t * 4 + ph))
                let r = (1.2 + 2.4 * tw) * s
                let c = colors[i % colors.count]
                ctx.setFillColor(c.withAlphaComponent(0.2 * tw).cgColor)
                ctx.fillEllipse(in: CGRect(x: x - r * 3, y: y - r * 3, width: r * 6, height: r * 6))
                ctx.setFillColor(c.withAlphaComponent(0.9 * tw).cgColor)
                ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            }
        case .bubbles:
            ctx.setLineWidth(1.4 * s)
            for _ in 0..<90 {
                let x0 = rng.unit(), y0 = rng.unit(), sp = 0.12 + rng.unit() * 0.3, r = (2 + rng.unit() * 7) * s, ph = rng.unit() * 6
                let y = frac(y0 + sp * t) * H
                let x = frac(x0 + 0.01 * sin(t * 5 + ph)) * W
                ctx.setStrokeColor(UIColor(white: 1, alpha: 0.5).cgColor)
                ctx.strokeEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                ctx.setFillColor(UIColor(white: 1, alpha: 0.6).cgColor)
                ctx.fillEllipse(in: CGRect(x: x + r * 0.2, y: y + r * 0.3, width: r * 0.4, height: r * 0.4))
            }
        case .dust:
            for _ in 0..<130 {
                let x0 = rng.unit(), y0 = rng.unit(), ph = rng.unit() * 6, r = (0.8 + rng.unit() * 1.8) * s
                let x = frac(x0 + 0.01 * t + 0.008 * sin(t * 0.7 + ph)) * W
                let y = frac(y0 - 0.006 * t + 0.008 * cos(t * 0.5 + ph)) * H
                ctx.setFillColor(UIColor(red: 1, green: 0.95, blue: 0.85, alpha: 0.2 + 0.25 * (0.5 + 0.5 * sin(t * 2 + ph))).cgColor)
                ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            }
        default:
            break
        }
    }
}

/// VFX for real filmed or imported footage: green-screen keying, background replacement via on-device person
/// segmentation, slow motion / speed ramps, and the full VFX library. The source file is never modified.
enum FootageVFX {
    enum KeyMode: String, CaseIterable, Identifiable {
        case none = "None", greenScreen = "Green-screen key", personSegmentation = "Replace background (person segmentation)"
        var id: String { rawValue }
    }

    static func process(source: URL, effects: [VFXEffect], key: KeyMode, background: UIImage?, speed: Double, grade: ColorGrade?) async throws -> URL {
        let asset = AVURLAsset(url: source)
        let comp = AVMutableComposition()
        guard let srcV = try await asset.loadTracks(withMediaType: .video).first,
              let v = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw VideoComposer.ComposerError.noVideoTrack(source.lastPathComponent)
        }
        let duration = try await asset.load(.duration)
        let range = CMTimeRange(start: .zero, duration: duration)
        try v.insertTimeRange(range, of: srcV, at: .zero)
        let transform = try await srcV.load(.preferredTransform)
        let natural = try await srcV.load(.naturalSize)
        let oriented = CGRect(origin: .zero, size: natural).applying(transform).standardized.size
        v.preferredTransform = .identity
        var audio: AVMutableCompositionTrack?
        if let srcA = try await asset.loadTracks(withMediaType: .audio).first,
           let a = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try? a.insertTimeRange(range, of: srcA, at: .zero)
            audio = a
        }
        var total = duration
        let rate = max(0.25, min(4, speed))
        if abs(rate - 1) > 0.01 {
            total = CMTimeMultiplyByFloat64(duration, multiplier: 1 / rate)
            v.scaleTimeRange(range, toDuration: total)
            audio?.scaleTimeRange(range, toDuration: total)
        }
        let renderSize = CGSize(width: round(abs(oriented.width) / 2) * 2, height: round(abs(oriented.height) / 2) * 2)
        let bg = background.flatMap { CIImage(image: $0) }.map { aspectFill($0, to: renderSize) }
        let keyer = key == .greenScreen ? chromaKeyFilter() : nil
        let seconds = total.seconds
        let seed = UInt64(abs(source.lastPathComponent.hashValue % 100_000))
        let vc = try await AVMutableVideoComposition.videoComposition(with: comp) { request in
            let t = request.compositionTime.seconds
            var img = request.sourceImage.transformed(by: transform)
            img = img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY))
            let rect = CGRect(origin: .zero, size: renderSize)
            let plate = bg ?? CIImage(color: .black).cropped(to: rect)
            switch key {
            case .none: break
            case .greenScreen:
                if let keyer {
                    keyer.setValue(img, forKey: kCIInputImageKey)
                    if let keyed = keyer.outputImage { img = keyed.composited(over: plate) }
                }
            case .personSegmentation:
                if let mask = personMask(for: img) {
                    img = img.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: plate, kCIInputMaskImageKey: mask])
                }
            }
            img = VFXLibrary.apply(effects, to: img.cropped(to: rect), t: t, duration: seconds, seed: seed)
            if let grade { img = Grader.apply(grade, lut: nil, to: img) }
            request.finish(with: img.cropped(to: rect), context: nil)
        }
        vc.renderSize = renderSize
        vc.frameDuration = CMTime(value: 1, timescale: 30)
        let out = MediaStore.newURL(in: MediaStore.video, ext: "mp4")
        guard let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
            throw VideoComposer.ComposerError.exportFailed("no export session")
        }
        session.videoComposition = vc
        try await session.export(to: out, as: .mp4)
        return out
    }

    static func aspectFill(_ img: CIImage, to size: CGSize) -> CIImage {
        let e = img.extent
        let s = max(size.width / e.width, size.height / e.height)
        let scaled = img.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY).concatenating(CGAffineTransform(scaleX: s, y: s)))
        return scaled.transformed(by: CGAffineTransform(translationX: (size.width - scaled.extent.width) / 2, y: (size.height - scaled.extent.height) / 2))
            .cropped(to: CGRect(origin: .zero, size: size))
    }

    /// On-device person segmentation mask (Vision), scaled to the image. nil when no person is found.
    static func personMask(for img: CIImage, quality: VNGeneratePersonSegmentationRequest.QualityLevel = .balanced) -> CIImage? {
        let req = VNGeneratePersonSegmentationRequest()
        req.qualityLevel = quality
        req.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let handler = VNImageRequestHandler(ciImage: img, options: [:])
        guard (try? handler.perform([req])) != nil, let buffer = req.results?.first?.pixelBuffer else { return nil }
        let mask = CIImage(cvPixelBuffer: buffer)
        let e = img.extent
        return mask.transformed(by: CGAffineTransform(scaleX: e.width / mask.extent.width, y: e.height / mask.extent.height))
            .transformed(by: CGAffineTransform(translationX: e.minX, y: e.minY))
    }

    /// Classic chroma-key colour cube: greens become transparent.
    static func chromaKeyFilter(hueRange: ClosedRange<Double> = 0.22...0.45) -> CIFilter? {
        let n = 48
        var cube = [Float](); cube.reserveCapacity(n * n * n * 4)
        for bi in 0..<n {
            let b = Double(bi) / Double(n - 1)
            for gi in 0..<n {
                let g = Double(gi) / Double(n - 1)
                for ri in 0..<n {
                    let r = Double(ri) / Double(n - 1)
                    let (h, s, v) = hsv(r, g, b)
                    let keyed = hueRange.contains(h) && s > 0.3 && v > 0.2
                    let a: Float = keyed ? 0 : 1
                    cube += [Float(r) * a, Float(g) * a, Float(b) * a, a]
                }
            }
        }
        let data = cube.withUnsafeBufferPointer { Data(buffer: $0) }
        let f = CIFilter(name: "CIColorCubeWithColorSpace")
        f?.setValue(n, forKey: "inputCubeDimension")
        f?.setValue(data, forKey: "inputCubeData")
        f?.setValue(CGColorSpace(name: CGColorSpace.sRGB), forKey: "inputColorSpace")
        return f
    }

    static func hsv(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        var h = 0.0
        if d > 0 {
            if mx == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
            else if mx == g { h = (b - r) / d + 2 }
            else { h = (r - g) / d + 4 }
            h /= 6
            if h < 0 { h += 1 }
        }
        return (h, mx == 0 ? 0 : d / mx, mx)
    }
}

// MARK: - Effects J.A.R.V.I.S. designs itself

/// A new particle effect described by parameters (by the language model or the rule-based designer) and drawn
/// procedurally every frame: fireflies, ash, petals, plasma, confetti, pollen… whatever the scene needs.
struct CustomVFX: Codable, Hashable {
    var name: String = "Custom particles"
    var shape: String = "dot"         // dot | streak | ring | spark | glow
    var count: Int = 120
    var r: Double = 1, g: Double = 1, b: Double = 1
    var size: Double = 3              // radius in px at 720p
    var speed: Double = 0.15          // screen heights per second
    var direction: String = "drift"   // up | down | left | right | swirl | drift | burst
    var glow: Double = 0.4            // 0…1 halo
    var twinkle: Double = 0.3         // 0…1 flicker
    var opacity: Double = 0.8

    func clamped() -> CustomVFX {
        var c = self
        func unit(_ v: Double, _ d: Double) -> Double { v.isFinite ? min(1, max(0, v)) : d }
        c.shape = ["dot", "streak", "ring", "spark", "glow"].contains(shape.lowercased()) ? shape.lowercased() : "dot"
        c.direction = ["up", "down", "left", "right", "swirl", "drift", "burst"].contains(direction.lowercased()) ? direction.lowercased() : "drift"
        c.count = min(400, max(5, count))
        c.r = unit(r > 1 ? r / 255 : r, 1); c.g = unit(g > 1 ? g / 255 : g, 1); c.b = unit(b > 1 ? b / 255 : b, 1)
        c.size = min(30, max(0.5, size.isFinite ? size : 3))
        c.speed = min(2.5, max(0, speed.isFinite ? speed : 0.15))
        c.glow = unit(glow, 0.4); c.twinkle = unit(twinkle, 0.3); c.opacity = min(1, max(0.1, opacity.isFinite ? opacity : 0.8))
        if c.name.trimmingCharacters(in: .whitespaces).isEmpty { c.name = "Custom particles" }
        return c
    }

    /// Rule-based designs when no language model answers.
    static func design(for text: String) -> [CustomVFX] {
        let s = text.lowercased()
        var out: [CustomVFX] = []
        if s.contains("firefl") || s.contains("summer night") { out.append(CustomVFX(name: "Fireflies", shape: "glow", count: 45, r: 0.85, g: 1, b: 0.35, size: 2.5, speed: 0.04, direction: "drift", glow: 0.9, twinkle: 0.8)) }
        if s.contains("petal") || s.contains("blossom") || s.contains("wedding") { out.append(CustomVFX(name: "Falling petals", shape: "dot", count: 70, r: 1, g: 0.7, b: 0.8, size: 4, speed: 0.1, direction: "down", glow: 0.1, twinkle: 0.1)) }
        if s.contains("ash") || s.contains("ruin") || s.contains("aftermath") { out.append(CustomVFX(name: "Drifting ash", shape: "dot", count: 140, r: 0.75, g: 0.73, b: 0.7, size: 2, speed: 0.06, direction: "down", glow: 0, twinkle: 0.1, opacity: 0.6)) }
        if s.contains("confetti") || s.contains("party") || s.contains("celebrat") || s.contains("victory") { out.append(CustomVFX(name: "Confetti", shape: "streak", count: 160, r: 1, g: 0.82, b: 0.3, size: 3, speed: 0.25, direction: "down", glow: 0, twinkle: 0.5)) }
        if s.contains("plasma") || s.contains("power") || s.contains("energy") { out.append(CustomVFX(name: "Energy motes", shape: "spark", count: 120, r: 0.4, g: 0.8, b: 1, size: 2.5, speed: 0.5, direction: "burst", glow: 0.8, twinkle: 0.7)) }
        if s.contains("star") && (s.contains("sky") || s.contains("night")) { out.append(CustomVFX(name: "Starfield", shape: "glow", count: 160, r: 0.9, g: 0.95, b: 1, size: 1.2, speed: 0, direction: "drift", glow: 0.5, twinkle: 0.9)) }
        return Array(out.prefix(2))
    }
}

extension VFXLibrary {
    static func customLayer(_ list: [CustomVFX], t: Double, size: CGSize, seed: UInt64) -> CIImage? {
        guard !list.isEmpty else { return nil }
        let w = Int(size.width), h = Int(size.height)
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        for (i, v) in list.enumerated() { drawCustom(v.clamped(), in: ctx, t: t, size: size, seed: seed &+ UInt64(i * 104_729)) }
        guard let cg = ctx.makeImage() else { return nil }
        return CIImage(cgImage: cg)
    }

    static func drawCustom(_ v: CustomVFX, in ctx: CGContext, t: Double, size: CGSize, seed: UInt64) {
        var rng = SeededRandom(seed: seed)
        let W = Double(size.width), H = Double(size.height), s = H / 720
        func frac(_ x: Double) -> Double { x - floor(x) }
        ctx.setLineCap(.round)
        for _ in 0..<v.count {
            let x0 = rng.unit(), y0 = rng.unit(), ph = rng.unit() * 6.283, sp = v.speed * (0.6 + 0.8 * rng.unit())
            let rad = v.size * (0.6 + 0.8 * rng.unit()) * s
            var x: Double, y: Double, dx = 0.0, dy = 0.0
            switch v.direction {
            case "up": x = frac(x0 + 0.01 * sin(t + ph)) * W; y = frac(y0 + sp * t) * H; dy = 1
            case "down": x = frac(x0 + 0.015 * sin(t * 0.8 + ph)) * W; y = frac(y0 - sp * t) * H; dy = -1
            case "left": x = frac(x0 - sp * t * H / W) * W; y = y0 * H; dx = -1
            case "right": x = frac(x0 + sp * t * H / W) * W; y = y0 * H; dx = 1
            case "swirl":
                let ang = x0 * 6.283 + (0.3 + sp * 2) * t, r0 = 0.1 + y0 * 0.4
                x = W / 2 + cos(ang) * r0 * H * 1.1; y = H / 2 + sin(ang) * r0 * H * 0.6
                dx = -sin(ang); dy = cos(ang)
            case "burst":
                let ang = x0 * 6.283, r = frac(y0 + sp * t) * 0.75 * H
                x = W / 2 + cos(ang) * r; y = H / 2 + sin(ang) * r
                dx = cos(ang); dy = sin(ang)
            default:
                x = frac(x0 + 0.01 * t + 0.012 * sin(t * 0.7 + ph)) * W
                y = frac(y0 + 0.01 * cos(t * 0.5 + ph) + sp * 0.2 * t) * H
            }
            let tw = (1 - v.twinkle) + v.twinkle * max(0, sin(t * 5 + ph))
            let a = v.opacity * tw
            guard a > 0.01 else { continue }
            let color = UIColor(red: v.r, green: v.g, blue: v.b, alpha: a)
            if v.glow > 0 {
                let hr = rad * (2.5 + 3 * v.glow)
                ctx.setFillColor(color.withAlphaComponent(a * 0.18 * v.glow).cgColor)
                ctx.fillEllipse(in: CGRect(x: x - hr, y: y - hr, width: hr * 2, height: hr * 2))
            }
            switch v.shape {
            case "streak", "spark":
                let len = (v.shape == "spark" ? 6 : 10) * rad * (0.5 + sp)
                let (ux, uy) = (dx == 0 && dy == 0) ? (cos(ph), sin(ph)) : (dx, dy)
                ctx.setStrokeColor(color.cgColor)
                ctx.setLineWidth(max(1, rad * (v.shape == "spark" ? 0.5 : 0.8)))
                ctx.move(to: CGPoint(x: x, y: y)); ctx.addLine(to: CGPoint(x: x - ux * len, y: y - uy * len))
                ctx.strokePath()
            case "ring":
                ctx.setStrokeColor(color.cgColor); ctx.setLineWidth(max(1, rad * 0.35))
                ctx.strokeEllipse(in: CGRect(x: x - rad, y: y - rad, width: rad * 2, height: rad * 2))
            default:
                ctx.setFillColor(color.cgColor)
                ctx.fillEllipse(in: CGRect(x: x - rad, y: y - rad, width: rad * 2, height: rad * 2))
            }
        }
    }
}
