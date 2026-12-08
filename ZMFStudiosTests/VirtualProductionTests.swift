import XCTest
import SwiftData
import AVFoundation
import CoreImage
import UIKit
@testable import ZMFStudios

/// Virtual production: filming generator, VFX, SFX, CGI — and the honesty rules around them.
@MainActor
final class VirtualProductionTests: XCTestCase {
    let ci = CIContext()

    // MARK: SFX

    func testSoundEffectsAreDeterministicAndNormalised() {
        for e in SoundEffects.Effect.allCases {
            let a = SoundEffects.samples(e, seed: 3)
            XCTAssertEqual(a.count, Int(e.defaultSeconds * SoundEffects.sampleRate), e.rawValue)
            let peak = a.map(abs).max() ?? 0
            XCTAssertEqual(Double(peak), pow(10, -3.0 / 20), accuracy: 0.02, "\(e.rawValue) is peak-normalised to -3 dBFS")
            XCTAssertFalse(a.contains { $0.isNaN }, e.rawValue)
        }
        XCTAssertEqual(SoundEffects.samples(.splash, seed: 9), SoundEffects.samples(.splash, seed: 9), "Same seed → same sound")
    }

    func testSoundEffectRendersAudioFile() throws {
        let url = MediaStore.newURL(in: MediaStore.temp, ext: "m4a")
        try SoundEffects.render(.thunder, to: url)
        let f = try AVAudioFile(forReading: url)
        XCTAssertGreaterThan(Double(f.length) / f.fileFormat.sampleRate, 3)
    }

    func testSuggestionsFollowTheScript() {
        XCTAssertTrue(SoundEffects.suggested(for: "Beau dives into the pool").contains(.splash))
        XCTAssertTrue(VFXEffect.suggested(for: "Underwater, Beau swims the final length").contains(.caustics))
        XCTAssertEqual(CGISet.suggested(for: "INT. AQUATIC CENTRE - DAY"), .swimmingPool)
        XCTAssertEqual(CGISet.suggested(for: "INT. FAMILY HOME - CHRISTMAS EVE"), .livingRoom)
        XCTAssertEqual(VirtualProductionStudio.suggestedAmbience("INT. AQUATIC CENTRE"), .pool)
        XCTAssertEqual(CameraMove.suggested(for: .establishing), .crane)
    }

    // MARK: VFX

    func solid(_ c: CIColor, _ w: CGFloat = 320, _ h: CGFloat = 180) -> CIImage {
        CIImage(color: c).cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
    }

    func pixel(_ img: CIImage, at p: CGPoint) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: 4)
        ci.render(img, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: p.x, y: p.y, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        return px
    }

    func testEveryVFXKeepsTheFrameAndRenders() {
        let base = solid(CIColor(red: 0.3, green: 0.35, blue: 0.4))
        for e in VFXEffect.allCases {
            for t in [0.1, 0.82, 2.0] {
                let out = VFXLibrary.apply([e], to: base, t: t, duration: 3, seed: 5)
                XCTAssertEqual(out.extent, base.extent, "\(e.rawValue) keeps the frame size")
                XCTAssertNotNil(ci.createCGImage(out, from: base.extent), e.rawValue)
            }
        }
        let all = VFXLibrary.apply(VFXEffect.allCases, to: base, t: 1, duration: 3, seed: 5)
        XCTAssertEqual(all.extent, base.extent)
    }

    func testLightningActuallyFlashes() {
        let base = solid(CIColor(red: 0.2, green: 0.2, blue: 0.2))
        let dark = pixel(VFXLibrary.apply([.lightning], to: base, t: 0.2, duration: 3, seed: 1), at: CGPoint(x: 100, y: 100))
        let lit = pixel(VFXLibrary.apply([.lightning], to: base, t: 0.81, duration: 3, seed: 1), at: CGPoint(x: 100, y: 100))
        XCTAssertGreaterThan(Int(lit[0]), Int(dark[0]) + 40)
    }

    func testParticlesAreDeterministicAndVisible() {
        let size = CGSize(width: 200, height: 120)
        guard let a = VFXLibrary.particleLayer([.snow], t: 1.3, size: size, seed: 11),
              let b = VFXLibrary.particleLayer([.snow], t: 1.3, size: size, seed: 11) else { return XCTFail("no particle layer") }
        let ca = ci.createCGImage(a, from: a.extent)!, cb = ci.createCGImage(b, from: b.extent)!
        XCTAssertEqual(ca.dataProvider?.data as Data?, cb.dataProvider?.data as Data?)
        let avg = VirtualProductionStudio.averageColor(a.composited(over: solid(CIColor.black, 200, 120)), context: ci)
        XCTAssertGreaterThan(avg.0, 0.005, "Snowflakes are drawn")
    }

    func testChromaKeyRemovesGreenOnly() {
        guard let f = FootageVFX.chromaKeyFilter() else { return XCTFail("no cube") }
        f.setValue(solid(CIColor(red: 0.1, green: 0.85, blue: 0.15)), forKey: kCIInputImageKey)
        XCTAssertLessThan(pixel(f.outputImage!, at: CGPoint(x: 5, y: 5))[3], 10)
        f.setValue(solid(CIColor(red: 0.85, green: 0.2, blue: 0.2)), forKey: kCIInputImageKey)
        XCTAssertGreaterThan(pixel(f.outputImage!, at: CGPoint(x: 5, y: 5))[3], 245)
    }

    // MARK: Performers

    func testMouthOpensWithDialogue() {
        let skin = solid(CIColor(red: 0.85, green: 0.65, blue: 0.55), 200, 200)
        let plate = PerformerPlate(image: skin, size: CGSize(width: 200, height: 200), mouth: CGRect(x: 80, y: 60, width: 40, height: 14), face: nil, segmented: true)
        let closed = pixel(PerformerCutout.animateMouth(plate, openness: 0), at: CGPoint(x: 100, y: 62))
        let open = pixel(PerformerCutout.animateMouth(plate, openness: 1), at: CGPoint(x: 100, y: 62))
        XCTAssertLessThan(Int(open[0]), Int(closed[0]) - 60, "The open mouth shows a dark interior")
        XCTAssertEqual(PerformerCutout.animateMouth(plate, openness: 1).extent, skin.extent)
    }

    func testCutoutKeepsPlateSize() {
        let img = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256)).image { ctx in
            UIColor.darkGray.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
        }.cgImage!
        let plate = PerformerCutout.make(from: img)
        XCTAssertEqual(plate.image.extent.size, CGSize(width: img.width, height: img.height))
        XCTAssertNil(plate.mouth, "No face → no mouth animation is invented")
    }

    func testEnvelopeFollowsSpeech() {
        let sr = 16_000.0
        var s = [Float](repeating: 0, count: Int(sr))
        for i in Int(sr / 2)..<s.count { s[i] = Float(sin(Double(i) * 2 * .pi * 220 / sr)) * 0.5 }
        let env = s.withUnsafeBufferPointer { AudioEnvelope.envelope($0, sampleRate: sr, fps: 30) }
        XCTAssertTrue(abs(env.count - 30) <= 1)
        XCTAssertEqual(env.prefix(14).max(), 0)
        XCTAssertGreaterThan(env.suffix(10).min() ?? 0, 0.5)
    }

    // MARK: Staging & camera

    func testStageLayoutFollowsShotGrammar() {
        let canvas = CGSize(width: 1280, height: 720)
        XCTAssertEqual(StagePlanner.layout(count: 3, type: .closeUp, canvas: canvas).count, 1, "A close-up frames its subject only")
        let ots = StagePlanner.layout(count: 2, type: .overShoulder, canvas: canvas)
        XCTAssertEqual(ots.count, 2)
        XCTAssertGreaterThan(ots[1].height, ots[0].height, "Foreground shoulder is larger")
        XCTAssertGreaterThan(ots[1].blur, 0, "and out of focus")
        let wide = StagePlanner.layout(count: 4, type: .wide, canvas: canvas)
        XCTAssertEqual(wide.count, 4)
        XCTAssertTrue(wide.allSatisfy { $0.centerX > 0 && $0.centerX < 1280 && $0.height < 720 })
        XCTAssertEqual(StagePlanner.camera(.still, p: 0.5, t: 1, canvas: canvas, parallax: 1, seed: 1), .identity)
        let push = StagePlanner.camera(.pushIn, p: 1, t: 1, canvas: canvas, parallax: 1, seed: 1)
        XCTAssertGreaterThan(push.a, 1.05)
        let bg = StagePlanner.camera(.pushIn, p: 1, t: 1, canvas: canvas, parallax: 0.5, seed: 1)
        XCTAssertLessThan(bg.a, push.a, "Background moves less than performers (parallax)")
    }

    func testCGISetsBuildWithACamera() {
        for set in CGISet.allCases {
            let scene = CGISetBuilder.build(set, seed: 7)
            XCTAssertNotNil(scene.rootNode.childNode(withName: CGISetBuilder.cameraName, recursively: false), set.rawValue)
            XCTAssertGreaterThan(scene.rootNode.childNodes.count, 3, set.rawValue)
        }
    }

    func testCGIRendersAFrameWhenMetalIsAvailable() throws {
        try XCTSkipUnless(CGISetBuilder.isAvailable, "No Metal device in this environment")
        let scene = CGISetBuilder.build(.swimmingPool, seed: 7)
        let r = try XCTUnwrap(CGISetBuilder.FrameRenderer(scene: scene))
        CGISetBuilder.placeCamera(in: scene, move: .pushIn, type: .wide, p: 0.3, t: 0.5, seed: 7)
        let frame = try XCTUnwrap(r.frame(at: 0.5, size: CGSize(width: 160, height: 90)))
        XCTAssertEqual(frame.width, 160)
    }

    // MARK: Honesty

    func testRendersAreNeverLiveAction() {
        XCTAssertFalse(TakeMediaKind.virtualProduction.isLiveAction)
        XCTAssertTrue(TakeMediaKind.virtualProduction.coversShot)
        XCTAssertFalse(TakeMediaKind.motionPreview.coversShot)
        var a = CutAssembler.Assembly(timeline: Timeline())
        a.liveActionShots = 2; a.renderedShots = 3
        XCTAssertTrue(a.isComplete)
        XCTAssertFalse(a.isCompleteLiveAction)
        XCTAssertTrue(a.report.contains("VIRTUAL PRODUCTION"))
        XCTAssertTrue(a.report.contains("not photoreal"))
        let cut = CutVersion(name: "c", kind: "c", fileName: "x")
        cut.liveActionShots = 2; cut.renderedShots = 3
        XCTAssertFalse(cut.isCompleteLiveAction)
        XCTAssertTrue(cut.isComplete)
    }

    func testCapabilityReportStaysHonest() {
        let report = ModelRegistry().capabilityReport()
        XCTAssertEqual(report.first { $0.category == .virtualProduction }?.status, .available)
        XCTAssertEqual(report.first { $0.category == .vfx }?.status, .available)
        XCTAssertEqual(report.first { $0.category == .soundEffects }?.status, .available)
        XCTAssertEqual(report.first { $0.category == .textToVideo }?.status, .unavailable, "Photoreal text-to-video is still not claimed")
        XCTAssertTrue(report.first { $0.category == .virtualProduction }?.explanation.contains("not photoreal") ?? false)
    }

    func testCoveragePrefersApprovedTakeThenNewestRender() throws {
        let c = PersistenceController.makeContainer(inMemory: true)
        let ctx = c.mainContext
        let shot = Shot(code: "1A", order: 1, type: .medium)
        ctx.insert(shot)
        XCTAssertNil(CutAssembler.coverage(for: shot))
        for (n, k) in [(1, TakeMediaKind.motionPreview), (2, .virtualProduction), (3, .virtualProduction)] {
            let t = Take(number: n, mediaFile: "t\(n).mp4", kind: k); t.shot = shot; ctx.insert(t)
        }
        XCTAssertEqual(CutAssembler.coverage(for: shot)?.number, 3)
        let live = Take(number: 4, mediaFile: "t4.mov", kind: .filmedFootage); live.shot = shot; live.approved = true; ctx.insert(live)
        XCTAssertEqual(CutAssembler.coverage(for: shot)?.number, 4)
    }

    // MARK: End to end

    func testFilmsAShotWithTheCastIntoRealVideo() async throws {
        let c = PersistenceController.makeContainer(inMemory: true)
        let ctx = c.mainContext
        let p = Production(title: "VP Test", format: .short)
        ctx.insert(p)
        let actor = DigitalActor(fullName: "Fictional Performer")
        ctx.insert(actor)
        let face = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256)).image { ctx in
            UIColor(red: 0.2, green: 0.3, blue: 0.4, alpha: 1).setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
            UIColor(red: 0.85, green: 0.65, blue: 0.55, alpha: 1).setFill(); ctx.cgContext.fillEllipse(in: CGRect(x: 68, y: 40, width: 120, height: 160))
        }
        actor.headshotFile = MediaStore.saveJPEG(face)
        let ch = StoryCharacter(name: "BEAU", role: .lead); ch.production = p; ch.actor = actor; ctx.insert(ch)
        let ep = Episode(season: 1, number: 1, title: "One", targetMinutes: 10); ep.production = p; ctx.insert(ep)
        let scene = SceneItem(number: 1, heading: "INT. AQUATIC CENTRE - NIGHT", summary: "Beau trains alone."); scene.episode = ep; ctx.insert(scene)
        let shot = Shot(code: "1A", order: 1, type: .medium); shot.scene = scene; shot.actorNames = ["BEAU"]; shot.intendedSeconds = 1.2
        shot.action = "Beau dives in"
        let plate = UIGraphicsImageRenderer(size: CGSize(width: 512, height: 288)).image { ctx in
            UIColor(red: 0.1, green: 0.45, blue: 0.6, alpha: 1).setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 512, height: 288))
        }
        shot.storyboardFile = MediaStore.saveJPEG(plate)
        ctx.insert(shot)

        var o = FilmingOptions.suggested(for: shot)
        o.backdrop = .storyboard
        o.voice = .silent
        o.outputHeight = 360
        o.effects = [.caustics, .bubbles, .lensFlare]
        XCTAssertTrue(o.sfx.contains { $0.effect == .splash }, "J.A.R.V.I.S. suggests a splash for a dive")
        let jarvis = JarvisDirector()
        let r = try await VirtualProductionStudio.film(shot: shot, production: p, options: o, jarvis: jarvis, context: ctx)

        XCTAssertEqual(r.take.kind, .virtualProduction)
        XCTAssertFalse(r.take.kind.isLiveAction)
        XCTAssertEqual(shot.shotStatus, .rendered)
        let asset = AVURLAsset(url: r.url)
        let v = try await asset.loadTracks(withMediaType: .video)
        let a = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(v.count, 1, "A real video track was written")
        XCTAssertGreaterThanOrEqual(a.count, 1, "Ambience + SFX were mixed in")
        let dur = try await asset.load(.duration).seconds
        XCTAssertEqual(dur, r.seconds, accuracy: 0.25)
        let size = try await v[0].load(.naturalSize)
        XCTAssertEqual(size.height, 360)
        XCTAssertTrue(r.take.directorNote.contains("Virtual production render"))

        // The cut counts it as rendered, not as live action.
        let cut = try await CutAssembler.assemble(production: p, episode: nil, includeSlates: false)
        XCTAssertEqual(cut.renderedShots, 1)
        XCTAssertEqual(cut.liveActionShots, 0)
        XCTAssertTrue(cut.report.contains("VIRTUAL PRODUCTION"))
    }

    func testConsentBlocksFilmingARealLikenessWithoutPermission() async throws {
        let c = PersistenceController.makeContainer(inMemory: true)
        let ctx = c.mainContext
        let p = Production(title: "Consent", format: .short); ctx.insert(p)
        let actor = DigitalActor(fullName: "Real Person"); actor.isRealPersonLikeness = true; ctx.insert(actor)
        let ch = StoryCharacter(name: "MAYA", role: .lead); ch.production = p; ch.actor = actor; ctx.insert(ch)
        let shot = Shot(code: "2A", order: 1, type: .closeUp); shot.actorNames = ["MAYA"]; ctx.insert(shot)
        XCTAssertFalse(VirtualProductionStudio.blockers(for: shot, in: p).isEmpty)
        do {
            _ = try await VirtualProductionStudio.film(shot: shot, production: p, options: FilmingOptions(), jarvis: JarvisDirector(), context: ctx)
            XCTFail("Filming a real likeness without consent must be blocked")
        } catch let e as FilmingError {
            if case .consent = e {} else { XCTFail("wrong error \(e)") }
        }
        XCTAssertTrue(shot.takes.isEmpty)
    }
}
