import Foundation
import JarvisCore

/// Desktop/companion media services backed by a locally installed ffmpeg (LGPL/GPL, owner-installed).
/// Nothing here touches the network; ffmpeg runs as a child process on local files only.
enum FFmpeg {
    struct Failure: Error, CustomStringConvertible { let description: String }

    static func which(_ tool: String) -> String? {
        for dir in (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/usr/local/bin:/opt/homebrew/bin").split(separator: ":") {
            let p = "\(dir)/\(tool)"
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }

    @discardableResult
    static func run(_ tool: String, _ args: [String]) throws -> String {
        guard let exe = which(tool) else { throw Failure(description: "\(tool) not found on PATH") }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err
        try p.run()
        let o = out.fileHandleForReading.readDataToEndOfFile()
        let e = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw Failure(description: "\(tool) exited \(p.terminationStatus): \(String(decoding: e.suffix(1500), as: UTF8.self))")
        }
        return String(decoding: o, as: UTF8.self)
    }

    struct ProbeResult { var duration: Double; var width: Int; var height: Int; var fps: Double; var hasAudio: Bool; var hasVideo: Bool; var videoCodec: String? }

    static func probe(_ url: URL) throws -> ProbeResult {
        let json = try run("ffprobe", ["-v", "error", "-print_format", "json", "-show_format", "-show_streams", url.path])
        guard let o = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { throw Failure(description: "ffprobe output") }
        let streams = o["streams"] as? [[String: Any]] ?? []
        let v = streams.first { $0["codec_type"] as? String == "video" }
        let dur = Double((o["format"] as? [String: Any])?["duration"] as? String ?? "0") ?? 0
        var fps = 0.0
        if let r = v?["r_frame_rate"] as? String { let p = r.split(separator: "/").compactMap { Double($0) }; if p.count == 2, p[1] != 0 { fps = p[0] / p[1] } }
        return ProbeResult(duration: dur, width: v?["width"] as? Int ?? 0, height: v?["height"] as? Int ?? 0, fps: fps,
                           hasAudio: streams.contains { $0["codec_type"] as? String == "audio" }, hasVideo: v != nil,
                           videoCodec: v?["codec_name"] as? String)
    }

    /// Green-screen take → keyed over the set plate, digital co-star layer keyed and placed at its marker.
    static func composite(take: URL, plate: URL?, coStar: URL?, marker: CoStarMarker?, out: URL, width: Int = 1280, height: Int = 720) throws -> URL {
        var args = ["-y", "-v", "error"]
        var inputs = 0
        var filter = ""
        let bg: String
        if let plate {
            let isImage = ["png", "jpg", "jpeg", "ppm"].contains(plate.pathExtension.lowercased())
            if isImage { args += ["-loop", "1"] }
            args += ["-i", plate.path]; inputs += 1
            filter += "[0:v]scale=\(width):\(height),setsar=1,format=yuv420p[bg];"
            bg = "[bg]"
        } else { bg = "" }
        let takeIndex = inputs
        args += ["-i", take.path]; inputs += 1
        if let plate {
            // Light/colour match: measure subject (keyed) vs plate on a representative frame with the Swift compositor,
            // then apply the resulting per-channel gains to the whole take.
            let g = (try? lookGains(take: take, plate: plate)) ?? (1, 1, 1)
            let mixer = String(format: "colorchannelmixer=rr=%.3f:gg=%.3f:bb=%.3f", g.0, g.1, g.2)
            filter += "[\(takeIndex):v]scale=\(width):\(height),setsar=1,chromakey=0x00FF00:0.16:0.06,despill=type=green,\(mixer)[fg];\(bg)[fg]overlay=shortest=1:format=auto[v1];"
        } else {
            filter += "[\(takeIndex):v]scale=\(width):\(height),setsar=1[v1];"
        }
        var last = "[v1]"
        if let coStar {
            let ci = inputs
            args += ["-i", coStar.path]; inputs += 1
            let m = marker ?? CoStarMarker(character: "co-star", x: 0.66, y: 0.55, heightFraction: 0.62, eyelineX: 0.66, eyelineY: 0.3)
            let h = max(2, Int(Double(height) * m.heightFraction) / 2 * 2)
            filter += "[\(ci):v]scale=-2:\(h),chromakey=0x00FF00:0.16:0.06,despill=type=green[cs];\(last)[cs]overlay=x=\(Int(Double(width) * m.x))-w/2:y=\(Int(Double(height) * m.y))-h/2:eof_action=pass[v2];"
            last = "[v2]"
        }
        filter += "\(last)format=yuv420p[vout]"
        args += ["-filter_complex", filter, "-map", "[vout]", "-map", "\(takeIndex):a?", "-c:v", "libx264", "-preset", "veryfast", "-crf", "20",
                 "-c:a", "aac", "-shortest", out.path]
        try run("ffmpeg", args)
        return out
    }

    static func frame(_ url: URL, at t: Double, size: String = "320:180") throws -> RGBAImage {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("frame-\(UUID().uuidString).ppm")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try run("ffmpeg", ["-y", "-v", "error", "-ss", String(t), "-i", url.path, "-frames:v", "1", "-vf", "scale=\(size)", "-c:v", "ppm", tmp.path])
        return try RGBAImage.fromPPM(try Data(contentsOf: tmp))
    }

    /// Per-channel gains that move the keyed subject's colour balance toward the plate (JarvisCore.Compositor.matchLook).
    static func lookGains(take: URL, plate: URL, strength: Float = 0.4) throws -> (Float, Float, Float) {
        let fg = try frame(take, at: 1), bg = try frame(plate, at: 0)
        let matte = Compositor.chromaKey(fg)
        let before = Compositor.meanColor(fg, matte: matte)
        let after = Compositor.meanColor(Compositor.matchLook(foreground: fg, foregroundMatte: matte, plate: bg, strength: strength), matte: matte)
        func gain(_ a: Float, _ b: Float) -> Float { a > 1e-3 ? min(2, max(0.5, b / a)) : 1 }
        return (gain(before.0, after.0), gain(before.1, after.1), gain(before.2, after.2))
    }

    /// Renders a jarvis.render/1 package: V1 clips (trim, colour, cross-dissolves), clip audio + music mix, subtitles.
    static func render(_ pkg: RenderPackage, to out: URL) throws -> URL {
        let tl = pkg.timeline
        let (w, h) = pkg.settings.resolution.size
        let fps = pkg.settings.frameRate
        guard let v1 = tl.tracks.first(where: { $0.kind == .video }), !v1.clips.isEmpty else { throw Failure(description: "timeline has no video clips") }
        let clips = v1.clips.sorted { $0.start < $1.start }
        var args = ["-y", "-v", "error"]
        var filter = ""
        var probes: [String: ProbeResult] = [:]
        for (i, c) in clips.enumerated() {
            guard let id = c.assetID, let path = pkg.media[id] else { throw Failure(description: "missing media for clip \(c.label)") }
            args += ["-i", path]
            let pr = try probe(URL(fileURLWithPath: path)); probes[id] = pr
            var vf = "[\(i):v]trim=start=\(c.sourceIn):end=\(c.sourceOut),setpts=PTS-STARTPTS,scale=\(w):\(h):force_original_aspect_ratio=decrease,pad=\(w):\(h):(ow-iw)/2:(oh-ih)/2,setsar=1,fps=\(fps),format=yuv420p"
            for e in c.effects { if case .color(let cc) = e { vf += ",eq=brightness=\(cc.exposure * 0.1):saturation=\(cc.saturation):contrast=\(cc.contrast)" } }
            filter += vf + ",settb=AVTB[v\(i)];"
            let vol = c.volume * (v1.muted ? 0 : 1) * (tl.tracks.first { $0.kind == .audio && $0.name.contains("Dialogue") }?.volume ?? 1)
            if pr.hasAudio {
                filter += "[\(i):a]atrim=start=\(c.sourceIn):end=\(c.sourceOut),asetpts=PTS-STARTPTS,aresample=\(pkg.settings.audioSampleRate),aformat=channel_layouts=stereo,volume=\(vol)[a\(i)];"
            } else {
                filter += "anullsrc=r=\(pkg.settings.audioSampleRate):cl=stereo,atrim=duration=\(c.duration)[a\(i)];"
            }
        }
        // Chain clips: cross-dissolve where requested, otherwise straight cut.
        var vcur = "[v0]", acur = "[a0]", length = clips[0].duration
        var gapIndex = 0
        for i in 1..<max(1, clips.count) where clips.count > 1 {
            let c = clips[i]
            // A gap on the timeline renders as black + silence, so the output matches the edit.
            let gap = c.start + (c.transitionIn?.duration ?? 0) - clips[i - 1].end
            if gap > 1.0 / tl.frameRate {
                filter += "color=c=black:s=\(w)x\(h):r=\(fps):d=\(gap),format=yuv420p,settb=AVTB[g\(gapIndex)];anullsrc=r=\(pkg.settings.audioSampleRate):cl=stereo,atrim=duration=\(gap)[ga\(gapIndex)];"
                filter += "\(vcur)[g\(gapIndex)]concat=n=2:v=1:a=0,settb=AVTB[vg\(gapIndex)];\(acur)[ga\(gapIndex)]concat=n=2:v=0:a=1[ag\(gapIndex)];"
                vcur = "[vg\(gapIndex)]"; acur = "[ag\(gapIndex)]"; length += gap; gapIndex += 1
            }
            if let tr = c.transitionIn, tr.duration > 0 {
                let kind = tr.kind == .fadeThroughBlack ? "fadeblack" : (tr.kind == .dipToWhite ? "fadewhite" : "fade")
                filter += "\(vcur)[v\(i)]xfade=transition=\(kind):duration=\(tr.duration):offset=\(length - tr.duration),settb=AVTB[vx\(i)];"
                filter += "\(acur)[a\(i)]acrossfade=d=\(tr.duration)[ax\(i)];"
                length += c.duration - tr.duration
            } else {
                filter += "\(vcur)[v\(i)]concat=n=2:v=1:a=0,settb=AVTB[vx\(i)];\(acur)[a\(i)]concat=n=2:v=0:a=1[ax\(i)];"
                length += c.duration
            }
            vcur = "[vx\(i)]"; acur = "[ax\(i)]"
        }
        // Music / effects tracks: place each clip at its timeline start and mix under dialogue.
        var mixInputs = [acur]
        var inputIndex = clips.count
        for track in tl.tracks where track.kind == .audio && !track.name.contains("Dialogue") && !track.muted {
            for c in track.clips {
                guard let id = c.assetID, let path = pkg.media[id] else { continue }
                args += ["-i", path]
                let delay = Int(c.start * 1000)
                filter += "[\(inputIndex):a]atrim=start=\(c.sourceIn):end=\(c.sourceOut),asetpts=PTS-STARTPTS,aresample=\(pkg.settings.audioSampleRate),aformat=channel_layouts=stereo,volume=\(c.volume * track.volume),adelay=\(delay)|\(delay)[m\(inputIndex)];"
                mixInputs.append("[m\(inputIndex)]"); inputIndex += 1
            }
        }
        if mixInputs.count > 1 {
            filter += mixInputs.joined() + "amix=inputs=\(mixInputs.count):duration=first:normalize=0[aout];"
        } else { filter += "\(acur)anull[aout];" }
        filter += "\(vcur)null[vout]"
        // Subtitles as a soft subtitle stream (input must precede the filter graph).
        var subtitleMap: [String] = []
        if let subs = tl.tracks.first(where: { $0.kind == .subtitle }), !subs.clips.isEmpty {
            let srtURL = out.deletingPathExtension().appendingPathExtension("srt")
            var srt = ""
            func ts(_ x: Double) -> String { let ms = Int((x * 1000).rounded()); return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, (ms / 60_000) % 60, (ms / 1000) % 60, ms % 1000) }
            for (n, c) in subs.clips.sorted(by: { $0.start < $1.start }).enumerated() { srt += "\(n + 1)\n\(ts(c.start)) --> \(ts(c.end))\n\(c.text ?? "")\n\n" }
            try srt.write(to: srtURL, atomically: true, encoding: .utf8)
            args += ["-i", srtURL.path]
            subtitleMap = ["-map", "\(inputIndex):s", "-c:s", "mov_text"]
        }
        args += ["-filter_complex", filter, "-map", "[vout]", "-map", "[aout]"] + subtitleMap
        switch pkg.settings.codec {
        case .h264: args += ["-c:v", "libx264", "-preset", "medium", "-crf", "20"]
        case .hevc: args += ["-c:v", "libx265", "-preset", "medium", "-crf", "24", "-tag:v", "hvc1"]
        case .proRes422: args += ["-c:v", "prores_ks", "-profile:v", "2", "-pix_fmt", "yuv422p10le"]
        case .proRes4444: args += ["-c:v", "prores_ks", "-profile:v", "4", "-pix_fmt", "yuva444p10le"]
        }
        args += ["-r", String(fps), "-c:a", pkg.settings.codec == .proRes422 || pkg.settings.codec == .proRes4444 ? "pcm_s16le" : "aac", "-b:a", "192k", "-movflags", "+faststart", out.path]
        try run("ffmpeg", args)
        return out
    }
}
