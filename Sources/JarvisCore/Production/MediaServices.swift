import Foundation

/// Platform media capabilities injected into the pipeline. The iOS app implements these with
/// AVFoundation / Vision / Core Image; the desktop CLI implements export via ffmpeg.
/// Any capability left nil is reported honestly as unavailable — never faked.
public struct MediaServices {
    /// Probe a media file: (durationSeconds, width, height, frameRate).
    public var probe: ((URL) throws -> (Double, Int, Int, Double))?
    /// Person/subject segmentation of a take → matte asset file.
    public var segment: ((MediaAsset) throws -> URL)?
    /// Composite a take with a plate/co-star layer according to a shot plan → rendered file.
    public var composite: ((ShotPlan, MediaAsset, URL?) throws -> URL)?
    /// Render a digital co-star performance for a shot. Nil on platforms without a capable model.
    public var renderDigitalActor: ((ShotPlan, DigitalActor) throws -> URL)?
    /// Mix audio for a timeline → updated timeline.
    public var mixAudio: ((Timeline) throws -> Timeline)?
    /// Render a timeline to a playable file.
    public var export: ((RenderPackage, URL) throws -> URL)?

    public init(probe: ((URL) throws -> (Double, Int, Int, Double))? = nil, segment: ((MediaAsset) throws -> URL)? = nil,
                composite: ((ShotPlan, MediaAsset, URL?) throws -> URL)? = nil,
                renderDigitalActor: ((ShotPlan, DigitalActor) throws -> URL)? = nil,
                mixAudio: ((Timeline) throws -> Timeline)? = nil, export: ((RenderPackage, URL) throws -> URL)? = nil) {
        self.probe = probe; self.segment = segment; self.composite = composite; self.renderDigitalActor = renderDigitalActor
        self.mixAudio = mixAudio; self.export = export
    }
}
