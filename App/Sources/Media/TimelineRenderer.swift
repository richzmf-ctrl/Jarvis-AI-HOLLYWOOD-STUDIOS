import AVFoundation
import QuartzCore
import UIKit
import JarvisCore

/// Renders a JarvisCore Timeline with AVFoundation: alternating A/B video tracks for exact cross-dissolves,
/// per-clip audio levels and crossfades, music/effects tracks, titles via Core Animation.
enum TimelineRenderer {
    static func preset(for s: ExportSettings) -> (String, AVFileType) {
        switch (s.codec, s.resolution) {
        case (.h264, .p720): return (AVAssetExportPreset1280x720, .mp4)
        case (.h264, .p1080): return (AVAssetExportPreset1920x1080, .mp4)
        case (.h264, .uhd4k): return (AVAssetExportPreset3840x2160, .mp4)
        case (.hevc, .uhd4k): return (AVAssetExportPresetHEVC3840x2160, .mp4)
        case (.hevc, _): return (AVAssetExportPresetHEVC1920x1080, .mp4)   // renderSize sets 720p when requested
        case (.proRes422, _): return (AVAssetExportPresetAppleProRes422LPCM, .mov)
        case (.proRes4444, _): return (AVAssetExportPresetAppleProRes4444LPCM, .mov)
        }
    }

    static func render(_ pkg: RenderPackage, to out: URL, progress: ((Float) -> Void)? = nil) async throws -> URL {
        let tl = pkg.timeline
        let comp = AVMutableComposition()
        let size = CGSize(width: pkg.settings.resolution.size.0, height: pkg.settings.resolution.size.1)
        guard let v1 = tl.tracks.first(where: { $0.kind == .video }), !v1.clips.isEmpty else { throw MediaError(description: "timeline has no video") }
        let clips = v1.clips.sorted { $0.start < $1.start }
        let vTracks = [comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!,
                       comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!]
        let aTracks = [comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!,
                       comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!]
        let layerA = AVMutableVideoCompositionLayerInstruction(assetTrack: vTracks[0])
        layerA.setOpacity(0, at: .zero)
        let audioParams = aTracks.map { AVMutableAudioMixInputParameters(track: $0) }
        let dialogueVol = Float(tl.tracks.first { $0.kind == .audio && $0.name.contains("Dialogue") }?.volume ?? 1)
        func t(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600) }

        for (i, c) in clips.enumerated() {
            guard let id = c.assetID, let path = pkg.media[id] else { throw MediaError(description: "missing media for \(c.label)") }
            let asset = AVURLAsset(url: URL(fileURLWithPath: path))
            let lane = i % 2
            let src = CMTimeRange(start: t(c.sourceIn), duration: t(c.duration))
            if let v = try await asset.loadTracks(withMediaType: .video).first {
                try vTracks[lane].insertTimeRange(src, of: v, at: t(c.start))
                if i == 0 { vTracks[lane].preferredTransform = try await v.load(.preferredTransform) }
            }
            if let a = try await asset.loadTracks(withMediaType: .audio).first {
                try aTracks[lane].insertTimeRange(src, of: a, at: t(c.start))
            }
            let vol = Float(c.volume) * dialogueVol
            let inD = c.transitionIn?.duration ?? 0
            let next = i + 1 < clips.count ? clips[i + 1] : nil
            let outD = next?.transitionIn?.duration ?? 0
            // Video opacity: only lane A (top) animates; lane B stays opaque underneath → exact dissolve.
            if lane == 0 {
                if inD > 0 { layerA.setOpacityRamp(fromStartOpacity: 0, toEndOpacity: 1, timeRange: CMTimeRange(start: t(c.start), duration: t(inD))) }
                else { layerA.setOpacity(1, at: t(c.start)) }
                if outD > 0 { layerA.setOpacityRamp(fromStartOpacity: 1, toEndOpacity: 0, timeRange: CMTimeRange(start: t(c.end - outD), duration: t(outD))) }
                else { layerA.setOpacity(0, at: t(c.end)) }
            }
            // Audio: ramp both lanes through crossfades.
            let p = audioParams[lane]
            if inD > 0 { p.setVolumeRamp(fromStartVolume: 0, toEndVolume: vol, timeRange: CMTimeRange(start: t(c.start), duration: t(inD))) }
            else { p.setVolume(vol, at: t(c.start)) }
            if outD > 0 { p.setVolumeRamp(fromStartVolume: vol, toEndVolume: 0, timeRange: CMTimeRange(start: t(c.end - outD), duration: t(outD))) }
        }
        // Music / effects tracks.
        var extraParams: [AVMutableAudioMixInputParameters] = []
        for track in tl.tracks where track.kind == .audio && !track.name.contains("Dialogue") && !track.muted {
            for c in track.clips {
                guard let id = c.assetID, let path = pkg.media[id], let a = try await AVURLAsset(url: URL(fileURLWithPath: path)).loadTracks(withMediaType: .audio).first else { continue }
                let mt = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!
                try mt.insertTimeRange(CMTimeRange(start: t(c.sourceIn), duration: t(c.duration)), of: a, at: t(c.start))
                let p = AVMutableAudioMixInputParameters(track: mt); p.setVolume(Float(c.volume * track.volume), at: .zero)
                extraParams.append(p)
            }
        }
        let total = t(clips.map { $0.end }.max() ?? 0)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: total)
        instruction.layerInstructions = [layerA, AVMutableVideoCompositionLayerInstruction(assetTrack: vTracks[1])]
        let vc = AVMutableVideoComposition()
        vc.instructions = [instruction]
        vc.renderSize = size
        vc.frameDuration = CMTime(value: 1000, timescale: CMTimeScale(pkg.settings.frameRate * 1000))
        // Titles via Core Animation.
        if let titles = tl.tracks.first(where: { $0.kind == .title }), !titles.clips.isEmpty {
            let parent = CALayer(), video = CALayer()
            parent.frame = CGRect(origin: .zero, size: size); video.frame = parent.frame
            parent.addSublayer(video)
            for c in titles.clips {
                let text = CATextLayer()
                text.string = c.text ?? ""
                text.font = UIFont.systemFont(ofSize: 10, weight: .semibold)
                text.fontSize = size.height * 0.06
                text.alignmentMode = .center
                text.foregroundColor = UIColor.white.cgColor
                text.frame = CGRect(x: 0, y: size.height * 0.45, width: size.width, height: size.height * 0.1)
                text.opacity = 0
                let anim = CAKeyframeAnimation(keyPath: "opacity")
                anim.values = [0, 1, 1, 0]
                anim.keyTimes = [0, NSNumber(value: min(0.5, c.fadeIn) / max(c.duration, 0.01)), NSNumber(value: 1 - min(0.5, c.fadeOut) / max(c.duration, 0.01)), 1]
                anim.beginTime = AVCoreAnimationBeginTimeAtZero + c.start
                anim.duration = c.duration
                anim.isRemovedOnCompletion = false
                text.add(anim, forKey: "fade")
                parent.addSublayer(text)
            }
            vc.animationTool = AVVideoCompositionCoreAnimationTool(postProcessingAsVideoLayer: video, in: parent)
        }
        let mix = AVMutableAudioMix(); mix.inputParameters = audioParams + extraParams
        let (preset, type) = preset(for: pkg.settings)
        try? FileManager.default.removeItem(at: out)
        guard let export = AVAssetExportSession(asset: comp, presetName: preset) else { throw MediaError(description: "preset \(preset) unavailable on this device") }
        export.videoComposition = vc
        export.audioMix = mix
        export.outputURL = out
        export.outputFileType = type
        export.shouldOptimizeForNetworkUse = true
        let timer = Task { while !Task.isCancelled { progress?(export.progress); try? await Task.sleep(nanoseconds: 250_000_000) } }
        await export.export()
        timer.cancel()
        if let e = export.error { throw e }
        guard export.status == .completed else { throw MediaError(description: "export status \(export.status.rawValue)") }
        return out
    }
}
