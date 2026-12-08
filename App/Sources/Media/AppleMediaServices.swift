import Foundation
import AVFoundation
import JarvisCore

/// Wires the production pipeline to on-device frameworks. renderDigitalActor stays nil: no photoreal
/// digital-actor generator runs on iPhone in V0.1.0, and JARVIS reports that instead of faking it.
enum AppleMediaServices {
    static func make(store: ProjectStore) -> MediaServices {
        var s = MediaServices()
        s.probe = { url in
            let i = try blocking { try await MediaProbe.info(url) }
            return (i.duration, i.width, i.height, i.fps)
        }
        s.composite = { shot, take, layer in
            let takeURL = try store.url(for: take)
            let loc = try store.all(LocationRecord.self, projectID: take.projectID).first { $0.sceneNumbers.contains(shot.sceneNumber) }
            let set = try loc?.virtualSetID.flatMap { try store.fetch(VirtualSet.self, id: $0) }
            let plate = try set?.backgroundAssetIDs.first.flatMap { try store.fetch(MediaAsset.self, id: $0) }.map { try store.url(for: $0) }
            let mode = try store.fetch(Project.self, id: take.projectID)?.mode ?? .studio
            let snow = shot.needsVFX.contains { $0.contains("snow") }
            let chroma = take.tags.contains("greenscreen")
            let out = FileManager.default.temporaryDirectory.appendingPathComponent("comp-\(shot.id).mov")
            return try blocking { try await ShotCompositor.render(take: takeURL, coStar: layer, plate: plate, marker: shot.coStarMarkers.first,
                                                                  mode: mode, snow: snow, chroma: chroma, to: out) }
        }
        s.export = { pkg, out in try blocking { try await TimelineRenderer.render(pkg, to: out) } }
        return s
    }
}

/// Registers the Apple-framework capabilities with the Skill Forge so analysis reflects what this device can do.
enum AppleTools {
    static func register(in forge: SkillForge, store: ProjectStore) throws {
        let unsupportedDirect: @Sendable ([String: SkillValue]) throws -> [String: SkillValue] = { _ in
            throw SkillForgeError.notExecutable("media tools run through production jobs")
        }
        try forge.registerNative(NativeTool(id: "ios.vision.personSegmentation", summary: "Vision person segmentation (video, temporally stable)",
                                            inputs: ["take": "videoAsset"], outputs: ["matte": "matte"], requiredTasks: [.subjectSegmentation], run: unsupportedDirect),
                                 provides: ["vision.segmentation"])
        try forge.registerNative(NativeTool(id: "ios.coreimage.composite", summary: "Core Image composite with look-match, contact shadow, co-star placement",
                                            inputs: ["take": "videoAsset", "plate": "imageAsset"], outputs: ["render": "videoAsset"], run: unsupportedDirect),
                                 provides: ["composite.layer", "composite.matchLighting", "set.plate", "vfx.snow"])
        try forge.registerNative(NativeTool(id: "ios.avfoundation.export", summary: "AVFoundation timeline render (H.264/HEVC/ProRes, 720p/1080p/4K)",
                                            inputs: ["timeline": "timeline"], outputs: ["file": "videoFile"], run: unsupportedDirect),
                                 provides: ["export.video", "audio.mix", "color.grade"])
        try forge.registerNative(NativeTool(id: "ios.avcapture.camera", summary: "Production camera with slate, teleprompter, markers",
                                            inputs: [:], outputs: ["take": "videoAsset"], run: unsupportedDirect),
                                 provides: ["camera.record"])
    }
}
