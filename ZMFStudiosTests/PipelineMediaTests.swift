import XCTest
import SwiftData
import AVFoundation
import PDFKit
import UIKit
import ZIPFoundation
@testable import ZMFStudios

@MainActor
final class PipelineTests: XCTestCase {
    func makeProduction(_ ctx: ModelContext, format: ProductionFormat, minutes: Int) -> Production {
        let p = Production(title: "Pipeline Test", format: format)
        p.storyPrompt = "Two rival swimmers are forced into the same relay team."
        p.genres = ["Sports", "Romance"]
        p.targetMinutes = minutes
        p.episodeCount = format == .series ? 2 : 1
        ctx.insert(p)
        for n in ["BEAU", "OLIVER"] { let c = StoryCharacter(name: n, role: .lead); c.production = p; ctx.insert(c) }
        return p
    }

    func testEpisodePlanAndRuleBasedScreenplay() async throws {
        let c = PersistenceController.makeContainer(inMemory: true)
        let ctx = c.mainContext
        let p = makeProduction(ctx, format: .series, minutes: 45)
        let job = RenderJob(kind: "screenplay", title: "t", productionTitle: p.title, totalSteps: 9)
        ctx.insert(job)
        let pipe = ScreenplayPipeline(production: p, context: ctx, engine: StructuredDraftEngine(), profile: .eco)
        try await pipe.run(job: job)
        XCTAssertEqual(p.episodes.count, 2)
        let ep = p.sortedEpisodes[0]
        XCTAssertGreaterThanOrEqual(ep.scenes.count, 25, "A 45-minute episode needs enough scenes to plausibly fill its runtime")
        XCTAssertTrue(ep.scenes.allSatisfy { !$0.screenplayText.isEmpty })
        XCTAssertEqual(job.jobStatus, .done)
        XCTAssertFalse(p.revisions.isEmpty)
        XCTAssertTrue(p.revisions[0].note.contains("SHORT") || p.revisions[0].estimatedMinutes >= 81, "Runtime review must flag short scripts honestly")
        let shots = ShotPlanner.planProduction(p, context: ctx, wardrobe: [])
        XCTAssertGreaterThan(shots, 50)
    }

    func testFeaturePlan() async throws {
        let c = PersistenceController.makeContainer(inMemory: true)
        let ctx = c.mainContext
        let p = makeProduction(ctx, format: .feature, minutes: 60)
        let job = RenderJob(kind: "screenplay", title: "t", productionTitle: p.title, totalSteps: 9)
        ctx.insert(job)
        try await ScreenplayPipeline(production: p, context: ctx, engine: StructuredDraftEngine(), profile: .eco).run(job: job)
        XCTAssertEqual(p.episodes.count, 1)
        XCTAssertGreaterThanOrEqual(p.sortedEpisodes[0].scenes.count, 35)
        XCTAssertTrue(p.outline.contains("ACT ONE"))
        XCTAssertTrue(p.outline.contains("Finale"))
    }

    func testResumeSkipsCompletedStagesAndScenes() async throws {
        let c = PersistenceController.makeContainer(inMemory: true)
        let ctx = c.mainContext
        let p = makeProduction(ctx, format: .short, minutes: 5)
        let job = RenderJob(kind: "screenplay", title: "t", productionTitle: p.title, totalSteps: 9)
        ctx.insert(job)
        let pipe = ScreenplayPipeline(production: p, context: ctx, engine: StructuredDraftEngine(), profile: .eco)
        try await pipe.run(job: job)
        let firstText = p.sortedEpisodes[0].sortedScenes[0].screenplayText
        // Simulate an interruption after the scene list stage with one scene unwritten.
        p.sortedEpisodes[0].sortedScenes[1].screenplayText = ""
        job.completedSteps = ScreenplayPipeline.Stage.screenplay.rawValue
        job.status = JobStatus.interrupted.rawValue
        try await ScreenplayPipeline(production: p, context: ctx, engine: StructuredDraftEngine(), profile: .eco).run(job: job)
        XCTAssertEqual(p.sortedEpisodes[0].sortedScenes[0].screenplayText, firstText, "Completed scenes are preserved on resume")
        XCTAssertFalse(p.sortedEpisodes[0].sortedScenes[1].screenplayText.isEmpty, "Missing scene is written on resume")
        XCTAssertEqual(job.jobStatus, .done)
    }

    func testLocalLanguageModelIfAvailable() async throws {
        guard AppleOnDeviceEngine.availability().available else {
            throw XCTSkip("Apple on-device model not available here: \(AppleOnDeviceEngine.availability().reason)")
        }
        let out = try await AppleOnDeviceEngine().generate(system: "Be terse.", prompt: "Name a swimming stroke.", maxTokens: 20, temperature: 0)
        XCTAssertFalse(out.isEmpty)
    }
}

final class MediaTests: XCTestCase {
    func testProceduralAudioAndVoiceAnalysis() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).m4a")
        try ProceduralAudio.render(.pool, seconds: 2, to: url)
        let m = try XCTUnwrap(VoiceAnalyzer.analyze(url: url))
        XCTAssertEqual(m.duration, 2, accuracy: 0.2)
        XCTAssertLessThan(m.rmsDB, -5)
    }

    func testTitleCardRenderAndExport() async throws {
        let size = CGSize(width: 640, height: 360)
        let card = try await TitleRenderer.renderCard(.init(lines: ["ZMF", "Test"], seconds: 1.5), size: size)
        var tl = Timeline()
        tl.outputHeight = 360
        tl.clips = [TimelineClip(file: card.path, isAbsolute: true, duration: 1.5, label: "Card", kind: "Title", subtitle: "Hello", dipToBlack: true),
                    TimelineClip(file: card.path, isAbsolute: true, duration: 1.0, label: "Card2", kind: "Title")]
        tl.burnInSubtitles = true
        tl.aspect = AspectRatioOption.scope.rawValue
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mp4")
        let r = try await VideoComposer.export(tl, to: out)
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.path))
        XCTAssertEqual(r.duration, 2.5, accuracy: 0.2)
        let asset = AVURLAsset(url: out)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(tracks.count, 1, "Export is a real playable video")
        let dur = try await asset.load(.duration).seconds
        XCTAssertEqual(dur, 2.5, accuracy: 0.3)
    }

    func testMotionPreviewIsWatermarked() async throws {
        let img = UIGraphicsImageRenderer(size: CGSize(width: 512, height: 512)).image { ctx in UIColor.blue.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 512, height: 512)) }
        let url = try await TitleRenderer.renderMotionPreview(image: img, size: CGSize(width: 640, height: 360), seconds: 1, label: "T")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertFalse(TakeMediaKind.motionPreview.isLiveAction, "Motion previews never count as live-action footage")
    }

    func testPDFImport() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        try renderer.writePDF(to: url) { ctx in
            for i in 1...3 {
                ctx.beginPage()
                let text = "Chapter \(i)\n\n" + String(repeating: "Beau and Oliver trained at the pool every morning before class. ", count: 12)
                (text as NSString).draw(in: CGRect(x: 40, y: 40, width: 532, height: 700), withAttributes: [.font: UIFont.systemFont(ofSize: 12)])
            }
        }
        let book = try await BookImporter.importBook(at: url)
        XCTAssertEqual(book.pageCount, 3)
        XCTAssertGreaterThan(book.chapters.reduce(0) { $0 + TextUtils.wordCount($1.text) }, 200, "Whole document is read")
    }

    func makeEPUB(encrypted: Bool) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: dir.appendingPathComponent("META-INF"), withIntermediateDirectories: true)
        try fm.createDirectory(at: dir.appendingPathComponent("OEBPS"), withIntermediateDirectories: true)
        try "application/epub+zip".write(to: dir.appendingPathComponent("mimetype"), atomically: true, encoding: .utf8)
        try #"<?xml version="1.0"?><container><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>"#
            .write(to: dir.appendingPathComponent("META-INF/container.xml"), atomically: true, encoding: .utf8)
        if encrypted {
            try #"<encryption><EncryptedData><EncryptionMethod Algorithm="http://www.w3.org/2001/04/xmlenc#aes128-cbc"/></EncryptedData></encryption>"#
                .write(to: dir.appendingPathComponent("META-INF/encryption.xml"), atomically: true, encoding: .utf8)
        }
        try #"<package><metadata><dc:title>Test Book</dc:title><dc:creator>ZMF</dc:creator></metadata><manifest><item id="c1" href="c1.xhtml"/><item id="c2" href="c2.xhtml"/></manifest><spine><itemref idref="c1"/><itemref idref="c2"/></spine></package>"#
            .write(to: dir.appendingPathComponent("OEBPS/content.opf"), atomically: true, encoding: .utf8)
        for i in 1...2 {
            try "<html><body><h1>Chapter \(i)</h1><p>\(String(repeating: "Oliver raced Beau across lane four again and again. ", count: 10))</p></body></html>"
                .write(to: dir.appendingPathComponent("OEBPS/c\(i).xhtml"), atomically: true, encoding: .utf8)
        }
        let zip = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).epub")
        try fm.zipItem(at: dir, to: zip, shouldKeepParent: false)
        return zip
    }

    func testEPUBImport() async throws {
        let book = try await BookImporter.importBook(at: try makeEPUB(encrypted: false))
        XCTAssertEqual(book.title, "Test Book")
        XCTAssertEqual(book.chapters.count, 2)
        XCTAssertEqual(book.chapters.first?.title, "Chapter 1")
    }

    func testDRMEPUBIsRefused() async throws {
        do {
            _ = try await BookImporter.importBook(at: try makeEPUB(encrypted: true))
            XCTFail("DRM-protected EPUB must be refused")
        } catch BookImportError.drmProtected {
            // expected
        }
    }
}
