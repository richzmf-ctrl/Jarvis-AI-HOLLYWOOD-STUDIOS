import XCTest
@testable import JarvisCore

final class TimelineTests: XCTestCase {
    func testEditOperationsWithUndoRedo() throws {
        let ed = TimelineEditor(Timeline(projectID: "p", name: "Cut"))
        let a = try ed.append(Clip(assetID: "a", sourceIn: 0, sourceOut: 10, start: 0, label: "1A"), to: "V1")
        let b = try ed.append(Clip(assetID: "b", sourceIn: 2, sourceOut: 7, start: 0, label: "2A"), to: "V1")
        XCTAssertEqual(ed.timeline.duration, 15, accuracy: 1e-9)
        let right = try ed.split(a.id, at: 4.01)   // snaps to frame
        XCTAssertEqual(ed.timeline.tracks[0].clips.count, 3)
        let r = ed.timeline.tracks[0].clips.first { $0.id == right }!
        XCTAssertEqual(r.sourceIn, 4.0, accuracy: 1.0 / 24 + 1e-9)
        try ed.trim(b.id, newOut: 6)
        XCTAssertEqual(ed.timeline.duration, 14, accuracy: 1e-9)
        XCTAssertThrowsError(try ed.move(b.id, to: 1)) { XCTAssertEqual($0 as? TimelineError, .overlap("V1")) }
        try ed.delete(right, ripple: true)
        XCTAssertEqual(ed.timeline.duration, 8, accuracy: 0.05)
        try ed.undo(); XCTAssertEqual(ed.timeline.tracks[0].clips.count, 3)
        try ed.undo(); try ed.redo()
        XCTAssertEqual(ed.timeline.tracks[0].clips.first { $0.id == b.id }?.sourceOut, 6)
        try ed.setVolume(b.id, 3); XCTAssertEqual(ed.timeline.tracks[0].clips.first { $0.id == b.id }?.volume, 2)
        try ed.addTitle("SYNCHRONISED MOTION", start: 0, duration: 4)
        try ed.addSubtitle("You're in my lane.", start: 1, duration: 2)
        XCTAssertEqual(ed.timeline.tracks.first { $0.kind == .subtitle }?.clips.count, 1)
        // Crossfade allows a transition overlap.
        let c = Clip(assetID: "c", sourceIn: 0, sourceOut: 5, start: 0, transitionIn: .init(kind: .crossDissolve, duration: 1), label: "3A")
        let placed = try ed.append(c, to: "V1")
        XCTAssertEqual(placed.start, ed.timeline.tracks[0].clips.filter { $0.id != placed.id }.map { $0.end }.max()! - 1, accuracy: 1e-9)
    }

    func testFirstCutUsesBestTakesInScriptOrder() throws {
        let scenes = [SceneRecord(projectID: "p", number: 2, heading: "B", intExt: .interior, location: "B", timeOfDay: "DAY", requiresLiveAction: true),
                      SceneRecord(projectID: "p", number: 1, heading: "A", intExt: .interior, location: "A", timeOfDay: "DAY", requiresLiveAction: true),
                      SceneRecord(projectID: "p", number: 3, heading: "C", intExt: .interior, location: "C", timeOfDay: "DAY", requiresLiveAction: true)]
        let assets = (1...4).map { MediaAsset(id: "a\($0)", projectID: "p", kind: .video, relativePath: "x", originalFilename: "x", sha256: "", byteSize: 1, durationSeconds: Double($0 + 4)) }
        let takes = [Take(projectID: "p", sceneNumber: 1, takeNumber: 1, assetID: "a1", rating: 5),
                     Take(projectID: "p", sceneNumber: 1, takeNumber: 2, assetID: "a2", isCircled: true),
                     Take(projectID: "p", sceneNumber: 2, takeNumber: 1, assetID: "a3"),
                     Take(projectID: "p", sceneNumber: 2, shot: "B", takeNumber: 1, assetID: "a4")]
        let (tl, rep) = try FirstCutAssembler().assemble(projectID: "p", name: "First Cut", scenes: scenes, takes: takes, assets: assets, title: "T")
        XCTAssertEqual(rep.includedScenes, [1, 2]); XCTAssertEqual(rep.missingScenes, [3])
        XCTAssertEqual(tl.tracks[0].clips.map { $0.assetID }, ["a2", "a3", "a4"], "circled take wins; shots in order")
        XCTAssertEqual(tl.tracks.first { $0.kind == .title }?.clips.first?.text, "T")
    }

    func testExportNativenessIsHonest() {
        XCTAssertEqual(ExportSettings(resolution: .uhd4k).nativeness(sourceHeights: [2160, 2160]).isNative, true)
        let up = ExportSettings(resolution: .uhd4k).nativeness(sourceHeights: [2160, 1080])
        XCTAssertFalse(up.isNative); XCTAssertTrue(up.label.contains("upscaled from 1080p"))
    }

    func testRenderPackageEncodesSchema() throws {
        let pkg = RenderPackage(timeline: Timeline(projectID: "p", name: "x"), settings: ExportSettings(), media: [:], outputName: "o")
        let obj = try JSONSerialization.jsonObject(with: try pkg.encoded()) as! [String: Any]
        XCTAssertEqual(obj["schema"] as? String, "jarvis.render/1")
    }
}
