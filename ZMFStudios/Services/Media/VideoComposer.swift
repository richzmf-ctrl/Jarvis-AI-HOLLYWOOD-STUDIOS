import Foundation
import AVFoundation
import CoreImage
import UIKit

/// Non-destructive timeline. Source media is never modified; every export renders a new file.
struct TimelineClip: Identifiable, Codable, Hashable {
    var id = UUID()
    var file: String            // relative to MediaStore.root, or absolute path for temp renders
    var isAbsolute = false
    var sourceStart: Double = 0
    var duration: Double
    var label: String
    var kind: String            // TakeMediaKind raw value or "Title"
    var subtitle: String? = nil
    var dipToBlack = false

    var url: URL { isAbsolute ? URL(fileURLWithPath: file) : MediaStore.root.appendingPathComponent(file) }
}

struct AudioClip: Codable, Hashable {
    var file: String
    var start: Double
    var duration: Double?
    var layer: String
    var volume: Float = 1
    var loop = false
}

struct ColorGrade: Codable, Hashable {
    var name = "Cinematic"
    var exposure: Double = 0
    var contrast: Double = 1.08
    var saturation: Double = 0.92
    var temperature: Double = 6300   // CITemperatureAndTint neutral 6500
    var tint: Double = 0
    var vignette: Double = 0.6
    var lutFile: String? = nil

    static let presets: [ColorGrade] = [
        ColorGrade(),
        ColorGrade(name: "Poolside Teal", exposure: 0.05, contrast: 1.12, saturation: 0.95, temperature: 7200, tint: -6, vignette: 0.5),
        ColorGrade(name: "Golden Hour", exposure: 0.05, contrast: 1.05, saturation: 1.0, temperature: 5200, tint: 4, vignette: 0.7),
        ColorGrade(name: "Christmas Warmth", exposure: 0.0, contrast: 1.06, saturation: 1.05, temperature: 5400, tint: 6, vignette: 0.8),
        ColorGrade(name: "Natural", exposure: 0, contrast: 1, saturation: 1, temperature: 6500, tint: 0, vignette: 0),
    ]
}

struct Timeline: Codable, Hashable {
    var clips: [TimelineClip] = []
    var audio: [AudioClip] = []
    var grade = ColorGrade()
    var aspect: String = AspectRatioOption.widescreen.rawValue
    var outputHeight: Int = 1080
    var duckMusicUnderDialogue = true
    var burnInSubtitles = false
    var totalDuration: Double { clips.reduce(0) { $0 + $1.duration } }
}

enum VideoComposer {
    struct ExportResult {
        var url: URL
        var duration: Double
        var renderSize: CGSize
        var maxSourceHeight: Int
        var isUpscaled: Bool { maxSourceHeight > 0 && maxSourceHeight < Int(renderSize.height) }
    }

    enum ComposerError: LocalizedError {
        case empty, noVideoTrack(String), exportFailed(String)
        var errorDescription: String? {
            switch self {
            case .empty: return "The timeline is empty."
            case .noVideoTrack(let f): return "No video track in \(f)."
            case .exportFailed(let s): return "Export failed: \(s)"
            }
        }
    }

    private struct Segment { let start: Double; let end: Double; let transform: CGAffineTransform; let subtitle: String?; let dip: Bool }

    static func export(_ timeline: Timeline, to output: URL, progress: ((Double) -> Void)? = nil) async throws -> ExportResult {
        guard !timeline.clips.isEmpty else { throw ComposerError.empty }
        let comp = AVMutableComposition()
        guard let vTrack = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let aTrack = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ComposerError.exportFailed("could not create tracks")
        }
        var cursor = CMTime.zero
        var segments: [Segment] = []
        var maxSourceHeight = 0
        var dialogueRanges: [CMTimeRange] = []

        for clip in timeline.clips {
            let asset = AVURLAsset(url: clip.url)
            guard let src = try await asset.loadTracks(withMediaType: .video).first else { throw ComposerError.noVideoTrack(clip.label) }
            let assetDuration = try await asset.load(.duration).seconds
            let dur = min(clip.duration, max(0.1, assetDuration - clip.sourceStart))
            let range = CMTimeRange(start: CMTime(seconds: clip.sourceStart, preferredTimescale: 600), duration: CMTime(seconds: dur, preferredTimescale: 600))
            try vTrack.insertTimeRange(range, of: src, at: cursor)
            let transform = try await src.load(.preferredTransform)
            let natural = try await src.load(.naturalSize)
            let oriented = natural.applying(transform)
            maxSourceHeight = max(maxSourceHeight, Int(min(abs(oriented.width), abs(oriented.height))))
            if let srcAudio = try await asset.loadTracks(withMediaType: .audio).first {
                try? aTrack.insertTimeRange(range, of: srcAudio, at: cursor)
                if clip.kind != "Title" { dialogueRanges.append(CMTimeRange(start: cursor, duration: range.duration)) }
            }
            segments.append(Segment(start: cursor.seconds, end: cursor.seconds + dur, transform: transform, subtitle: clip.subtitle, dip: clip.dipToBlack))
            cursor = cursor + range.duration
        }
        vTrack.preferredTransform = .identity

        // Extra audio layers (dialogue/ADR, ambience, foley, music).
        var mixParams: [AVMutableAudioMixInputParameters] = []
        if aTrack.segments.isEmpty {
            comp.removeTrack(aTrack)
        } else {
            let clipParams = AVMutableAudioMixInputParameters(track: aTrack)
            clipParams.setVolume(1, at: .zero)
            mixParams.append(clipParams)
        }
        for a in timeline.audio {
            let asset = AVURLAsset(url: MediaStore.root.appendingPathComponent(a.file))
            guard let src = try await asset.loadTracks(withMediaType: .audio).first,
                  let track = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            let len = try await asset.load(.duration)
            var at = CMTime(seconds: a.start, preferredTimescale: 600)
            let end = a.duration.map { CMTime(seconds: a.start + $0, preferredTimescale: 600) } ?? cursor
            repeat {
                let remaining = end - at
                guard remaining > .zero else { break }
                let piece = CMTimeMinimum(len, remaining)
                try? track.insertTimeRange(CMTimeRange(start: .zero, duration: piece), of: src, at: at)
                at = at + piece
            } while a.loop && at < end
            let p = AVMutableAudioMixInputParameters(track: track)
            p.setVolume(a.volume, at: .zero)
            if a.layer == AudioLayer.dialogue.rawValue || a.layer == AudioLayer.voiceOver.rawValue {
                dialogueRanges.append(CMTimeRange(start: CMTime(seconds: a.start, preferredTimescale: 600), end: end))
            }
            if timeline.duckMusicUnderDialogue && (a.layer == AudioLayer.music.rawValue || a.layer == AudioLayer.ambience.rawValue) {
                let ducked = a.volume * 0.3
                for r in dialogueRanges {
                    let ramp = CMTime(seconds: 0.3, preferredTimescale: 600)
                    p.setVolumeRamp(fromStartVolume: a.volume, toEndVolume: ducked, timeRange: CMTimeRange(start: CMTimeMaximum(.zero, r.start - ramp), duration: ramp))
                    p.setVolumeRamp(fromStartVolume: ducked, toEndVolume: a.volume, timeRange: CMTimeRange(start: r.end, duration: ramp))
                }
            }
            mixParams.append(p)
        }
        let mix = AVMutableAudioMix()
        mix.inputParameters = mixParams

        let aspect = AspectRatioOption(rawValue: timeline.aspect) ?? .widescreen
        let renderSize = aspect.renderSize(height: timeline.outputHeight)
        let lut = timeline.grade.lutFile.flatMap { LUTLoader.load(MediaStore.root.appendingPathComponent($0)) }
        let grade = timeline.grade
        let burn = timeline.burnInSubtitles
        let videoComposition = try await AVMutableVideoComposition.videoComposition(with: comp) { request in
            let t = request.compositionTime.seconds
            let seg = segments.first(where: { t >= $0.start && t < $0.end }) ?? segments.last!
            var img = request.sourceImage.transformed(by: seg.transform)
            img = img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY))
            // Aspect-fill into the render size.
            let s = max(renderSize.width / img.extent.width, renderSize.height / img.extent.height)
            img = img.transformed(by: CGAffineTransform(scaleX: s, y: s))
            img = img.transformed(by: CGAffineTransform(translationX: (renderSize.width - img.extent.width) / 2 - img.extent.minX,
                                                        y: (renderSize.height - img.extent.height) / 2 - img.extent.minY))
            img = img.cropped(to: CGRect(origin: .zero, size: renderSize))
            img = Grader.apply(grade, lut: lut, to: img)
            if let ratio = aspect.letterboxRatio { img = Grader.letterbox(img, size: renderSize, ratio: ratio) }
            if burn, let sub = seg.subtitle, !sub.isEmpty { img = Grader.subtitle(sub, over: img, size: renderSize) }
            if seg.dip {
                let edge = min(t - seg.start, seg.end - t)
                if edge < 0.4 { img = img.applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: -(1 - edge / 0.4)]) }
            }
            request.finish(with: img.cropped(to: CGRect(origin: .zero, size: renderSize)), context: nil)
        }
        videoComposition.renderSize = renderSize
        videoComposition.frameDuration = CMTime(value: 1, timescale: 30)

        try? FileManager.default.removeItem(at: output)
        guard let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
            throw ComposerError.exportFailed("no export session")
        }
        session.videoComposition = videoComposition
        session.audioMix = mix
        let monitor = Task {
            for await state in session.states(updateInterval: 0.25) {
                if case .exporting(let p) = state { progress?(p.fractionCompleted) }
            }
        }
        defer { monitor.cancel() }
        do {
            try await session.export(to: output, as: .mp4)
        } catch {
            throw ComposerError.exportFailed(error.localizedDescription)
        }
        return ExportResult(url: output, duration: cursor.seconds, renderSize: renderSize, maxSourceHeight: maxSourceHeight)
    }
}

enum Grader {
    static func apply(_ g: ColorGrade, lut: CIFilter?, to input: CIImage) -> CIImage {
        var img = input
        if g.exposure != 0 { img = img.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: g.exposure]) }
        img = img.applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: g.contrast, kCIInputSaturationKey: g.saturation])
        if g.temperature != 6500 || g.tint != 0 {
            img = img.applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: g.temperature, y: g.tint), "inputTargetNeutral": CIVector(x: 6500, y: 0)])
        }
        if let lut {
            lut.setValue(img, forKey: kCIInputImageKey)
            if let out = lut.outputImage { img = out }
        }
        if g.vignette > 0 {
            img = img.applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: g.vignette, kCIInputRadiusKey: 1.6])
        }
        return img.cropped(to: input.extent)
    }

    static func letterbox(_ img: CIImage, size: CGSize, ratio: Double) -> CIImage {
        let barH = max(0, (size.height - size.width / ratio) / 2)
        guard barH > 0 else { return img }
        let black = CIImage(color: .black)
        let top = black.cropped(to: CGRect(x: 0, y: size.height - barH, width: size.width, height: barH))
        let bottom = black.cropped(to: CGRect(x: 0, y: 0, width: size.width, height: barH))
        return top.composited(over: bottom.composited(over: img))
    }

    static func subtitle(_ text: String, over img: CIImage, size: CGSize) -> CIImage {
        let f = CIFilter(name: "CITextImageGenerator", parameters: ["inputText": text, "inputFontName": "HelveticaNeue-Medium", "inputFontSize": size.height / 24, "inputScaleFactor": 1.0])
        guard let textImg = f?.outputImage else { return img }
        let x = (size.width - textImg.extent.width) / 2
        let y = size.height * 0.08
        let shadow = textImg.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0)])
            .transformed(by: CGAffineTransform(translationX: x + 2, y: y - 2))
        return textImg.transformed(by: CGAffineTransform(translationX: x, y: y)).composited(over: shadow.composited(over: img))
    }
}

/// Loads Adobe .cube 3D LUTs into CIColorCubeWithColorSpace.
enum LUTLoader {
    static func load(_ url: URL) -> CIFilter? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        var size = 0
        var values: [Float] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") || line.isEmpty { continue }
            if line.hasPrefix("LUT_3D_SIZE") { size = Int(line.split(separator: " ").last ?? "") ?? 0; continue }
            let nums = line.split(separator: " ").compactMap { Float($0) }
            if nums.count == 3 { values += [nums[0], nums[1], nums[2], 1] }
        }
        guard size > 1, values.count == size * size * size * 4 else { return nil }
        let data = values.withUnsafeBufferPointer { Data(buffer: $0) }
        let f = CIFilter(name: "CIColorCubeWithColorSpace")
        f?.setValue(size, forKey: "inputCubeDimension")
        f?.setValue(data, forKey: "inputCubeData")
        f?.setValue(CGColorSpace(name: CGColorSpace.sRGB), forKey: "inputColorSpace")
        return f
    }
}
