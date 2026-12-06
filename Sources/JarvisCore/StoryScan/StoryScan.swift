import Foundation

/// STORYSCAN: analyses material the owner is permitted to use. A YouTube/MyStreet URL is stored as a reference link
/// only — the app never downloads, scrapes or bypasses access restrictions or DRM. Full analysis needs a local copy
/// the owner imports (their own footage or a file they have rights to), or subtitles/transcripts they provide.
public enum StoryScan {
    public static let scope = "storyscan"

    public struct Cue: Codable, Equatable, Sendable { public var start: Double; public var end: Double; public var speaker: String?; public var text: String }

    public enum SourceKind: String, Codable, Sendable { case linkOnly = "Link only", localVideo = "Local video", subtitles = "Subtitles/transcript", notes = "Owner notes" }

    /// What was actually processed. Reports never claim a video was watched when only metadata was available.
    public struct Coverage: Codable, Equatable, Sendable {
        public var titleOrDescription = false
        public var subtitleSeconds: Double = 0
        public var framesSampled = 0
        public var videoSecondsCovered: Double = 0
        public var audioTranscribedSeconds: Double = 0
        public var totalDuration: Double?
        public init() {}
        public var statement: String {
            var parts: [String] = []
            if titleOrDescription { parts.append("title/description only") }
            if subtitleSeconds > 0 { parts.append(String(format: "subtitles covering %.0f s", subtitleSeconds)) }
            if framesSampled > 0 { parts.append(String(format: "%d frames sampled across %.0f s of video", framesSampled, videoSecondsCovered)) }
            if audioTranscribedSeconds > 0 { parts.append(String(format: "%.0f s of audio transcribed on device", audioTranscribedSeconds)) }
            if parts.isEmpty { return "Nothing was analysed." }
            var s = "Analysed: " + parts.joined(separator: "; ") + "."
            if let d = totalDuration, framesSampled > 0 { s += String(format: " Visual coverage %.0f%% of %.0f s.", min(100, videoSecondsCovered / d * 100), d) }
            if framesSampled == 0 && audioTranscribedSeconds == 0 { s += " The video itself was NOT watched — import a local copy you have rights to for visual analysis." }
            return s
        }
    }

    public struct Shot: Codable, Equatable, Sendable { public var start: Double; public var end: Double; public var key: [Float] }
    public struct DetectedScene: Codable, Equatable, Sendable {
        public var index: Int; public var start: Double; public var end: Double; public var locationCluster: Int; public var speakers: [String]; public var dialogue: [String]
    }

    public struct Report: StoredRecord {
        public static let kind = "storyscan.report"
        public var id: String
        public var projectID: String
        public var title: String
        public var sourceKind: SourceKind
        public var link: String?
        public var coverage: Coverage
        public var shots: [Shot]
        public var scenes: [DetectedScene]
        public var characters: [String: Int]     // speaker → lines
        public var locationCount: Int
        public var createdAt: Date
        public var summary: String {
            var s = "STORYSCAN — \(title)\nSource: \(sourceKind.rawValue)\(link.map { " (\($0))" } ?? "")\n\(coverage.statement)\n"
            s += "Shots: \(shots.count) · Scenes: \(scenes.count) · Distinct locations (visual clusters): \(locationCount)\n"
            if !characters.isEmpty { s += "Characters (from labelled dialogue): " + characters.sorted { $0.value > $1.value }.map { "\($0.key) (\($0.value))" }.joined(separator: ", ") + "\n" }
            return s
        }
    }

    // MARK: Subtitles

    static func time(_ s: String) -> Double? {
        let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        let parts = t.split(separator: ":").map(String.init)
        guard (2...3).contains(parts.count) else { return nil }
        var v = 0.0
        for p in parts { guard let x = Double(p) else { return nil }; v = v * 60 + x }
        return v
    }

    /// Parses SRT or WebVTT. "NAME: text" or WebVTT <v Name> voice tags become speakers.
    public static func parseSubtitles(_ text: String) -> [Cue] {
        var cues: [Cue] = []
        let blocks = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
        for b in blocks {
            let lines = b.split(separator: "\n").map(String.init)
            guard let ti = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let tp = lines[ti].components(separatedBy: "-->")
            guard tp.count == 2, let st = time(tp[0]), let en = time(String(tp[1].split(separator: " ").first ?? "")) else { continue }
            var body = lines[(ti + 1)...].joined(separator: " ")
            var speaker: String?
            if let r = body.range(of: #"^<v\s+([^>]+)>"#, options: .regularExpression) {
                speaker = String(body[r]).dropFirst(2).dropLast().trimmingCharacters(in: .whitespaces); body.removeSubrange(r)
            } else if let r = body.range(of: #"^[A-Z][A-Za-z .'-]{1,24}:\s"#, options: .regularExpression) {
                speaker = String(body[r].dropLast(2)).trimmingCharacters(in: .whitespaces); body.removeSubrange(r)
            }
            body = body.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            if !body.isEmpty { cues.append(Cue(start: st, end: en, speaker: speaker, text: body)) }
        }
        return cues
    }

    // MARK: Visual analysis

    /// 4×4×4 RGB histogram (64 bins), normalised.
    public static func histogram(_ img: RGBAImage, step: Int = 4) -> [Float] {
        var h = [Float](repeating: 0, count: 64); var n: Float = 0
        for y in stride(from: 0, to: img.height, by: step) {
            for x in stride(from: 0, to: img.width, by: step) {
                let i = img.index(x, y)
                let r = min(3, Int(img.pixels[i] * 4)), g = min(3, Int(img.pixels[i + 1] * 4)), b = min(3, Int(img.pixels[i + 2] * 4))
                h[r * 16 + g * 4 + b] += 1; n += 1
            }
        }
        return h.map { $0 / max(1, n) }
    }
    public static func distance(_ a: [Float], _ b: [Float]) -> Float { zip(a, b).reduce(0) { $0 + abs($1.0 - $1.1) } / 2 }

    /// Shot boundaries where consecutive histograms differ by more than an adaptive threshold.
    public static func detectShots(times: [Double], histograms: [[Float]], duration: Double, minThreshold: Float = 0.35) -> [Shot] {
        guard !histograms.isEmpty else { return [] }
        let d = zip(histograms, histograms.dropFirst()).map { distance($0.0, $0.1) }
        let mean = d.isEmpty ? 0 : d.reduce(0, +) / Float(d.count)
        let sd = d.isEmpty ? 0 : sqrt(d.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Float(d.count))
        let thr = max(minThreshold, mean + 2.5 * sd)
        var shots: [Shot] = [], start = 0
        for (i, v) in d.enumerated() where v > thr {
            shots.append(Shot(start: times[start], end: times[i + 1], key: histograms[(start + i) / 2])); start = i + 1
        }
        shots.append(Shot(start: times[start], end: duration, key: histograms[(start + histograms.count - 1) / 2]))
        return shots
    }

    /// Greedy clustering of shot keyframes into locations; consecutive shots in the same location form a scene
    /// unless a dialogue gap longer than `gap` separates them.
    public static func scenes(shots: [Shot], cues: [Cue], locationThreshold: Float = 0.3, gap: Double = 8) -> (scenes: [DetectedScene], locations: Int) {
        var centroids: [[Float]] = [], labels: [Int] = []
        for s in shots {
            if let (i, dist) = centroids.enumerated().map({ ($0.offset, distance($0.element, s.key)) }).min(by: { $0.1 < $1.1 }), dist < locationThreshold { labels.append(i) }
            else { centroids.append(s.key); labels.append(centroids.count - 1) }
        }
        var out: [DetectedScene] = []
        for (i, s) in shots.enumerated() {
            let lastCueEnd = cues.filter { $0.end <= s.start }.map(\.end).max() ?? 0
            if var last = out.last, last.locationCluster == labels[i], s.start - max(lastCueEnd, last.end) < gap || cues.isEmpty {
                last.end = s.end; out[out.count - 1] = last
            } else {
                out.append(DetectedScene(index: out.count + 1, start: s.start, end: s.end, locationCluster: labels[i], speakers: [], dialogue: []))
            }
        }
        if out.isEmpty, !cues.isEmpty { out = [DetectedScene(index: 1, start: cues[0].start, end: cues.last!.end, locationCluster: 0, speakers: [], dialogue: [])] }
        for c in cues {
            guard let k = out.firstIndex(where: { c.start >= $0.start && c.start < $0.end }) ?? (out.isEmpty ? nil : out.count - 1) else { continue }
            out[k].dialogue.append((c.speaker.map { "\($0): " } ?? "") + c.text)
            if let sp = c.speaker, !out[k].speakers.contains(sp) { out[k].speakers.append(sp) }
        }
        return (out, centroids.count)
    }

    /// Full analysis. `sampleFrames` decodes frames from a LOCAL file (AVAssetImageGenerator / ffmpeg) and returns
    /// (time, frame) pairs; `transcribe` runs on-device speech recognition and returns cues.
    public static func analyse(projectID: String, title: String, link: String? = nil, localVideo: URL? = nil, duration: Double? = nil,
                               subtitles: String? = nil, description: String? = nil, sampleInterval: Double = 1.0,
                               sampleFrames: ((URL, [Double]) throws -> [(Double, RGBAImage)])? = nil,
                               transcribe: ((URL) throws -> [Cue])? = nil) throws -> Report {
        var cov = Coverage(); cov.totalDuration = duration
        if description != nil || link != nil { cov.titleOrDescription = true }
        var cues = subtitles.map(parseSubtitles) ?? []
        cov.subtitleSeconds = cues.reduce(0) { $0 + max(0, $1.end - $1.start) }
        var shots: [Shot] = []
        var kind: SourceKind = subtitles != nil ? .subtitles : (description != nil ? .notes : .linkOnly)
        if let url = localVideo, let dur = duration, let sampler = sampleFrames {
            kind = .localVideo
            let times = Array(stride(from: 0.0, to: dur, by: sampleInterval))
            let frames = try sampler(url, times)
            cov.framesSampled = frames.count
            cov.videoSecondsCovered = frames.isEmpty ? 0 : min(dur, (frames.last!.0 - frames.first!.0) + sampleInterval)
            shots = detectShots(times: frames.map(\.0), histograms: frames.map { histogram($0.1) }, duration: dur)
            if cues.isEmpty, let tr = transcribe { cues = try tr(url); cov.audioTranscribedSeconds = cues.reduce(0) { $0 + $1.end - $1.start } }
        }
        let (sc, locs) = scenes(shots: shots, cues: cues)
        var chars: [String: Int] = [:]
        for c in cues { if let s = c.speaker { chars[s, default: 0] += 1 } }
        // A link with nothing else is still just a link.
        if kind == .linkOnly { cov.titleOrDescription = true }
        return Report(id: newID("scan"), projectID: projectID, title: title, sourceKind: kind, link: link, coverage: cov, shots: shots, scenes: sc,
                      characters: chars, locationCount: locs, createdAt: Date())
    }

    /// Recognises YouTube links so the UI can store them as references and offer local import.
    public static func isStreamingLink(_ s: String) -> Bool {
        guard let u = URL(string: s), let h = u.host?.lowercased() else { return false }
        return ["youtube.com", "www.youtube.com", "m.youtube.com", "youtu.be"].contains(h)
    }
}
