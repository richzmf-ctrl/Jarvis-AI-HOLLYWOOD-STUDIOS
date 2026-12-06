import Foundation

public enum TrackKind: String, Codable, Sendable { case video, audio, title, subtitle }

public struct ColorCorrection: Codable, Equatable, Sendable {
    public var exposure: Double = 0         // stops
    public var temperatureShift: Double = 0 // Kelvin offset, + warmer
    public var saturation: Double = 1
    public var contrast: Double = 1
    public var lookName: String?
    public init(exposure: Double = 0, temperatureShift: Double = 0, saturation: Double = 1, contrast: Double = 1, lookName: String? = nil) {
        self.exposure = exposure; self.temperatureShift = temperatureShift; self.saturation = saturation
        self.contrast = contrast; self.lookName = lookName
    }
}

public enum ClipEffect: Codable, Equatable, Sendable {
    case color(ColorCorrection)
    case compositeOver(backgroundAssetID: String, matteAssetID: String?)   // actor-over-plate composite (pre-rendered matte or chroma)
    case chromaKey(hue: Double, tolerance: Double)
    case overlay(assetID: String, x: Double, y: Double, scale: Double)
    case speed(Double)
}

public struct Clip: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var assetID: String?        // nil for title/subtitle clips
    public var sourceIn: Double        // seconds into the source
    public var sourceOut: Double
    public var start: Double           // position on the timeline (seconds)
    public var volume: Double          // 0…2 (1 = unity)
    public var fadeIn: Double
    public var fadeOut: Double
    public var transitionIn: Transition?
    public var text: String?           // titles & subtitles
    public var effects: [ClipEffect]
    public var label: String           // e.g. slate "12A-T3"
    public var duration: Double { max(0, sourceOut - sourceIn) }
    public var end: Double { start + duration }

    public struct Transition: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable { case crossDissolve, fadeThroughBlack, dipToWhite }
        public var kind: Kind; public var duration: Double
        public init(kind: Kind, duration: Double) { self.kind = kind; self.duration = duration }
    }

    public init(id: String = newID("clp"), assetID: String?, sourceIn: Double, sourceOut: Double, start: Double,
                volume: Double = 1, fadeIn: Double = 0, fadeOut: Double = 0, transitionIn: Transition? = nil,
                text: String? = nil, effects: [ClipEffect] = [], label: String = "") {
        self.id = id; self.assetID = assetID; self.sourceIn = sourceIn; self.sourceOut = sourceOut; self.start = start
        self.volume = volume; self.fadeIn = fadeIn; self.fadeOut = fadeOut; self.transitionIn = transitionIn
        self.text = text; self.effects = effects; self.label = label
    }
}

public struct Track: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var kind: TrackKind
    public var name: String
    public var clips: [Clip]
    public var muted: Bool
    public var volume: Double
    public init(id: String = newID("trk"), kind: TrackKind, name: String, clips: [Clip] = [], muted: Bool = false, volume: Double = 1) {
        self.id = id; self.kind = kind; self.name = name; self.clips = clips; self.muted = muted; self.volume = volume
    }
}

public struct Timeline: StoredRecord {
    public static let kind = "timeline"
    public var id: String
    public var projectID: String
    public var name: String
    public var frameRate: Double
    public var width: Int
    public var height: Int
    public var tracks: [Track]
    public var revision: Int
    public init(id: String = newID("tml"), projectID: String, name: String, frameRate: Double = 24, width: Int = 1920, height: Int = 1080,
                tracks: [Track] = [Track(kind: .video, name: "V1"), Track(kind: .audio, name: "A1 Dialogue"),
                                   Track(kind: .audio, name: "A2 Music"), Track(kind: .audio, name: "A3 Effects"),
                                   Track(kind: .title, name: "Titles")], revision: Int = 0) {
        self.id = id; self.projectID = projectID; self.name = name; self.frameRate = frameRate; self.width = width
        self.height = height; self.tracks = tracks; self.revision = revision
    }
    public var duration: Double { tracks.flatMap { $0.clips }.map { $0.end }.max() ?? 0 }
    public func frames(_ seconds: Double) -> Int { Int((seconds * frameRate).rounded()) }
    public func snap(_ seconds: Double) -> Double { Double(frames(seconds)) / frameRate }
}

public enum TimelineError: Error, Equatable, CustomStringConvertible {
    case trackNotFound(String), clipNotFound(String), overlap(String), invalidRange, nothingToUndo, nothingToRedo
    public var description: String {
        switch self {
        case .trackNotFound(let t): return "Track \(t) not found"
        case .clipNotFound(let c): return "Clip \(c) not found"
        case .overlap(let t): return "Clips would overlap on track \(t)"
        case .invalidRange: return "Invalid in/out range"
        case .nothingToUndo: return "Nothing to undo"
        case .nothingToRedo: return "Nothing to redo"
        }
    }
}

/// Non-destructive editor with frame-accurate snapping and unlimited undo/redo.
public final class TimelineEditor {
    public private(set) var timeline: Timeline
    private var undoStack: [Timeline] = []
    private var redoStack: [Timeline] = []
    public init(_ timeline: Timeline) { self.timeline = timeline }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    private func mutate(_ body: (inout Timeline) throws -> Void) throws {
        var copy = timeline
        try body(&copy)
        for t in copy.tracks where t.kind != .audio {   // audio tracks may layer; picture tracks may not overlap
            let sorted = t.clips.sorted { $0.start < $1.start }
            for (a, b) in zip(sorted, sorted.dropFirst()) where a.end - (b.transitionIn?.duration ?? 0) > b.start + 1e-6 {
                throw TimelineError.overlap(t.name)
            }
        }
        for i in copy.tracks.indices { copy.tracks[i].clips.sort { $0.start < $1.start } }
        copy.revision += 1
        undoStack.append(timeline)
        redoStack.removeAll()
        timeline = copy
    }

    public func undo() throws { guard let prev = undoStack.popLast() else { throw TimelineError.nothingToUndo }; redoStack.append(timeline); timeline = prev }
    public func redo() throws { guard let next = redoStack.popLast() else { throw TimelineError.nothingToRedo }; undoStack.append(timeline); timeline = next }

    func trackIndex(_ id: String, in t: Timeline) throws -> Int {
        guard let i = t.tracks.firstIndex(where: { $0.id == id || $0.name == id }) else { throw TimelineError.trackNotFound(id) }
        return i
    }
    func locate(_ clipID: String, in t: Timeline) throws -> (Int, Int) {
        for (ti, tr) in t.tracks.enumerated() { if let ci = tr.clips.firstIndex(where: { $0.id == clipID }) { return (ti, ci) } }
        throw TimelineError.clipNotFound(clipID)
    }

    @discardableResult
    public func append(_ clip: Clip, to track: String) throws -> Clip {
        var c = clip
        try mutate { t in
            let ti = try trackIndex(track, in: t)
            c.sourceIn = t.snap(c.sourceIn); c.sourceOut = t.snap(c.sourceOut)   // frame-accurate edit points
            if let tr = c.transitionIn { c.transitionIn = Clip.Transition(kind: tr.kind, duration: t.snap(tr.duration)) }   // whole frames
            let lastEnd = t.tracks[ti].clips.map { $0.end }.max() ?? 0
            c.start = t.snap(max(0, lastEnd - (c.transitionIn?.duration ?? 0)))
            guard c.sourceOut > c.sourceIn else { throw TimelineError.invalidRange }
            t.tracks[ti].clips.append(c)
        }
        return c
    }

    public func insert(_ clip: Clip, to track: String) throws {
        try mutate { t in
            var c = clip; c.start = t.snap(c.start); c.sourceIn = t.snap(c.sourceIn); c.sourceOut = t.snap(c.sourceOut)
            guard c.sourceOut > c.sourceIn else { throw TimelineError.invalidRange }
            t.tracks[try trackIndex(track, in: t)].clips.append(c)
        }
    }

    /// Ripple insert: pushes later clips on the track right by the new clip's duration.
    public func rippleInsert(_ clip: Clip, to track: String) throws {
        try mutate { t in
            let ti = try trackIndex(track, in: t)
            var c = clip; c.start = t.snap(c.start); c.sourceIn = t.snap(c.sourceIn); c.sourceOut = t.snap(c.sourceOut)
            guard c.sourceOut > c.sourceIn else { throw TimelineError.invalidRange }
            for i in t.tracks[ti].clips.indices where t.tracks[ti].clips[i].start >= c.start - 1e-6 { t.tracks[ti].clips[i].start += c.duration }
            t.tracks[ti].clips.append(c)
        }
    }

    public func trim(_ clipID: String, newIn: Double? = nil, newOut: Double? = nil) throws {
        try mutate { t in
            let (ti, ci) = try locate(clipID, in: t)
            var c = t.tracks[ti].clips[ci]
            if let i = newIn { let delta = t.snap(i) - c.sourceIn; c.sourceIn = t.snap(i); c.start += delta }
            if let o = newOut { c.sourceOut = t.snap(o) }
            guard c.sourceOut > c.sourceIn, c.sourceIn >= 0 else { throw TimelineError.invalidRange }
            t.tracks[ti].clips[ci] = c
        }
    }

    /// Splits a clip at a timeline time; returns the id of the new right-hand clip.
    @discardableResult
    public func split(_ clipID: String, at time: Double) throws -> String {
        var newID = ""
        try mutate { t in
            let (ti, ci) = try locate(clipID, in: t)
            let c = t.tracks[ti].clips[ci]
            let at = t.snap(time)
            guard at > c.start + 1e-6, at < c.end - 1e-6 else { throw TimelineError.invalidRange }
            var left = c, right = c
            left.sourceOut = c.sourceIn + (at - c.start); left.fadeOut = 0
            right.id = JarvisCore.newID("clp"); right.sourceIn = left.sourceOut; right.start = at; right.fadeIn = 0; right.transitionIn = nil
            t.tracks[ti].clips[ci] = left
            t.tracks[ti].clips.append(right)
            newID = right.id
        }
        return newID
    }

    public func move(_ clipID: String, to start: Double, track: String? = nil) throws {
        try mutate { t in
            let (ti, ci) = try locate(clipID, in: t)
            var c = t.tracks[ti].clips.remove(at: ci)
            c.start = t.snap(max(0, start))
            let dest = try track.map { try trackIndex($0, in: t) } ?? ti
            t.tracks[dest].clips.append(c)
        }
    }

    public func delete(_ clipID: String, ripple: Bool = false) throws {
        try mutate { t in
            let (ti, ci) = try locate(clipID, in: t)
            let c = t.tracks[ti].clips.remove(at: ci)
            if ripple { for i in t.tracks[ti].clips.indices where t.tracks[ti].clips[i].start >= c.end - 1e-6 { t.tracks[ti].clips[i].start -= c.duration } }
        }
    }

    public func setVolume(_ clipID: String, _ volume: Double) throws {
        try mutate { t in let (ti, ci) = try locate(clipID, in: t); t.tracks[ti].clips[ci].volume = min(2, max(0, volume)) }
    }

    /// Sets the incoming transition. The clip (and everything after it on the track) ripples so the
    /// transition overlaps the previous clip by exactly its duration — timeline length equals rendered length.
    public func setTransition(_ clipID: String, _ tr: Clip.Transition?) throws {
        try mutate { t in
            let (ti, ci) = try locate(clipID, in: t)
            let tr = tr.map { Clip.Transition(kind: $0.kind, duration: t.snap($0.duration)) }
            let delta = (tr?.duration ?? 0) - (t.tracks[ti].clips[ci].transitionIn?.duration ?? 0)
            let pivot = t.tracks[ti].clips[ci].start
            t.tracks[ti].clips[ci].transitionIn = tr
            let hasPrevious = t.tracks[ti].clips.contains { $0.id != clipID && $0.start < pivot - 1e-6 }
            guard hasPrevious else { return }
            for i in t.tracks[ti].clips.indices where t.tracks[ti].clips[i].start >= pivot - 1e-6 { t.tracks[ti].clips[i].start = t.snap(t.tracks[ti].clips[i].start - delta) }
        }
    }

    /// Ripple-closes every gap on a track.
    public func closeGaps(track: String) throws {
        try mutate { t in
            let ti = try trackIndex(track, in: t)
            var cursor = 0.0
            for i in t.tracks[ti].clips.indices.sorted(by: { t.tracks[ti].clips[$0].start < t.tracks[ti].clips[$1].start }) {
                let overlap = t.tracks[ti].clips[i].transitionIn?.duration ?? 0
                t.tracks[ti].clips[i].start = t.snap(max(0, cursor - (cursor > 0 ? overlap : 0)))
                cursor = t.tracks[ti].clips[i].end
            }
        }
    }

    public func addEffect(_ clipID: String, _ e: ClipEffect) throws {
        try mutate { t in let (ti, ci) = try locate(clipID, in: t); t.tracks[ti].clips[ci].effects.append(e) }
    }

    public func addTitle(_ text: String, start: Double, duration: Double) throws {
        try mutate { t in
            guard let ti = t.tracks.firstIndex(where: { $0.kind == .title }) else { throw TimelineError.trackNotFound("title") }
            t.tracks[ti].clips.append(Clip(assetID: nil, sourceIn: 0, sourceOut: t.snap(duration), start: t.snap(start),
                                           fadeIn: 0.5, fadeOut: 0.5, text: text, label: "TITLE"))
        }
    }

    public func addSubtitle(_ text: String, start: Double, duration: Double) throws {
        try mutate { t in
            var ti = t.tracks.firstIndex(where: { $0.kind == .subtitle })
            if ti == nil { t.tracks.append(Track(kind: .subtitle, name: "Subtitles")); ti = t.tracks.count - 1 }
            t.tracks[ti!].clips.append(Clip(assetID: nil, sourceIn: 0, sourceOut: t.snap(duration), start: t.snap(start), text: text, label: "SUB"))
        }
    }

    public func setTrackVolume(_ track: String, _ v: Double, muted: Bool? = nil) throws {
        try mutate { t in let ti = try trackIndex(track, in: t); t.tracks[ti].volume = v; if let m = muted { t.tracks[ti].muted = m } }
    }
}

/// Builds a first cut from the screenplay order and the best available takes.
public struct FirstCutAssembler {
    public init() {}
    public struct Report: Equatable, Sendable {
        public var includedScenes: [Int]
        public var missingScenes: [Int]   // scripted but no usable take yet
    }

    /// Take preference: circled > highest rating > latest.
    public static func bestTake(_ takes: [Take]) -> Take? {
        takes.max { a, b in
            if a.isCircled != b.isCircled { return !a.isCircled }
            if a.rating != b.rating { return a.rating < b.rating }
            return a.recordedAt < b.recordedAt
        }
    }

    public func assemble(projectID: String, name: String, scenes: [SceneRecord], takes: [Take], assets: [MediaAsset],
                         frameRate: Double = 24, width: Int = 1920, height: Int = 1080, title: String? = nil,
                         handles: Double = 0.25, dissolveBetweenScenes: Double = 0) throws -> (Timeline, Report) {
        let editor = TimelineEditor(Timeline(projectID: projectID, name: name, frameRate: frameRate, width: width, height: height))
        var included: [Int] = [], missing: [Int] = []
        let assetMap = Dictionary(uniqueKeysWithValues: assets.map { ($0.id, $0) })
        for scene in scenes.sorted(by: { $0.number < $1.number }) {
            let sceneTakes = takes.filter { $0.sceneNumber == scene.number }
            // One clip per shot, in shot order, using the best take of each shot.
            let shots = Array(Set(sceneTakes.map { $0.shot })).sorted()
            var added = false
            for (si, shot) in shots.enumerated() {
                guard let take = Self.bestTake(sceneTakes.filter { $0.shot == shot }), let asset = assetMap[take.assetID],
                      let dur = asset.durationSeconds, dur > handles * 2 else { continue }
                let tr = (si == 0 && dissolveBetweenScenes > 0 && !included.isEmpty) ? Clip.Transition(kind: .crossDissolve, duration: dissolveBetweenScenes) : nil
                try editor.append(Clip(assetID: asset.id, sourceIn: handles, sourceOut: dur - handles, start: 0, transitionIn: tr,
                                       label: take.slate), to: "V1")
                added = true
            }
            if added { included.append(scene.number) } else { missing.append(scene.number) }
        }
        if let title { try editor.addTitle(title, start: 0, duration: 4) }
        return (editor.timeline, Report(includedScenes: included, missingScenes: missing))
    }
}

public struct ExportSettings: Codable, Equatable, Sendable {
    public enum Resolution: String, Codable, CaseIterable, Sendable {
        case p720 = "720p", p1080 = "1080p", uhd4k = "4K"
        public var size: (Int, Int) { switch self { case .p720: return (1280, 720); case .p1080: return (1920, 1080); case .uhd4k: return (3840, 2160) } }
    }
    public enum Codec: String, Codable, CaseIterable, Sendable { case h264 = "H.264", hevc = "HEVC", proRes422 = "ProRes 422", proRes4444 = "ProRes 4444" }
    public var resolution: Resolution
    public var codec: Codec
    public var frameRate: Double
    public var audioSampleRate: Int
    public init(resolution: Resolution = .p1080, codec: Codec = .hevc, frameRate: Double = 24, audioSampleRate: Int = 48_000) {
        self.resolution = resolution; self.codec = codec; self.frameRate = frameRate; self.audioSampleRate = audioSampleRate
    }
    public static let supportedFrameRates: [Double] = [23.976, 24, 25, 29.97, 30, 50, 59.94, 60]

    /// Honest labelling: if any source is smaller than the export size, the export is upscaled, not native.
    /// Unknown source resolution is never reported as native.
    public func nativeness(sourceHeights: [Int?]) -> (isNative: Bool, label: String) {
        let target = resolution.size.1
        if sourceHeights.isEmpty || sourceHeights.contains(where: { $0 == nil }) {
            return (false, "\(resolution.rawValue) (source resolution not verified — not labelled native)")
        }
        let minSource = sourceHeights.compactMap { $0 }.min()!
        if minSource >= target { return (true, "Native \(resolution.rawValue)") }
        return (false, "\(resolution.rawValue) (upscaled from \(minSource)p — not native)")
    }
}

/// Versioned JSON interchange consumed by the AVFoundation renderer (iOS) and the companion renderer (desktop).
public struct RenderPackage: Codable, Equatable, Sendable {
    public static let schema = "jarvis.render/1"
    public var schema: String = RenderPackage.schema
    public var timeline: Timeline
    public var settings: ExportSettings
    public var media: [String: String]      // asset id -> path (relative to package root or absolute)
    public var outputName: String
    public init(timeline: Timeline, settings: ExportSettings, media: [String: String], outputName: String) {
        self.timeline = timeline; self.settings = settings; self.media = media; self.outputName = outputName
    }
    public func encoded() throws -> Data {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601
        return try e.encode(self)
    }
}
