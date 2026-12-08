import XCTest
import SwiftData
import AVFoundation
import UIKit
@testable import ZMFStudios

/// Film tab: @mentions, text → video, image → video, screenplay → movie, and the fast frame writer.
@MainActor
final class FilmStudioTests: XCTestCase {
    var container: ModelContainer!
    var ctx: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = PersistenceController.makeContainer(inMemory: true)
    }

    func faceImage(_ hue: CGFloat) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256)).image { c in
            UIColor(hue: hue, saturation: 0.4, brightness: 0.4, alpha: 1).setFill(); c.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
            UIColor(red: 0.85, green: 0.65, blue: 0.55, alpha: 1).setFill(); c.cgContext.fillEllipse(in: CGRect(x: 68, y: 40, width: 120, height: 160))
        }
    }

    func makeCast() -> (Production, [DigitalActor]) {
        let p = Production(title: "Mentions", format: .short)
        ctx.insert(p)
        var actors: [DigitalActor] = []
        for (i, (char, actorName)) in [("BEAU", "Kai Wrenfield"), ("COACH HARRIS", "Marcus Vale")].enumerated() {
            let a = DigitalActor(fullName: actorName)
            a.headshotFile = MediaStore.saveJPEG(faceImage(CGFloat(i) * 0.3))
            ctx.insert(a)
            actors.append(a)
            let c = StoryCharacter(name: char, role: i == 0 ? .lead : .supporting); c.production = p; c.actor = a; ctx.insert(c)
        }
        let uncast = StoryCharacter(name: "OLIVER", role: .supporting); uncast.production = p; ctx.insert(uncast)
        return (p, actors)
    }

    func testMentionsResolveToCharactersAndDialogue() {
        let (p, actors) = makeCast()
        let prompt = "Night pool, slow push in. @Beau faces @CoachHarris while @Oliver watches. @Nobody is missing.\n@Beau: You can't beat me.\n@CoachHarris: Again!"
        let s = FilmStudio.parse(prompt, production: p, actors: actors)
        XCTAssertEqual(s.cast.map(\.name), ["BEAU", "COACH HARRIS"], "Inside a production, @mentions are CHARACTER names")
        XCTAssertEqual(s.lines.count, 2)
        XCTAssertEqual(s.lines[1].speaker, 1)
        XCTAssertEqual(s.lines[0].text, "You can't beat me.")
        XCTAssertEqual(s.uncast, ["OLIVER"])
        XCTAssertEqual(s.unresolved, ["@nobody"])
        XCTAssertTrue(s.night)
        XCTAssertEqual(s.move, .pushIn)
        XCTAssertEqual(s.shotType, .medium)
        XCTAssertFalse(s.description.contains("@"))
        XCTAssertFalse(s.description.contains("You can't beat me"), "Dialogue is not part of the set description")
        XCTAssertFalse(FilmStudio.platePrompt(MentionParser.description(of: prompt, keepNames: false), night: true).contains("Beau"), "Set prompts never contain people")
    }

    func testMentionWithoutProductionUsesActors() {
        let (_, actors) = makeCast()
        let s = FilmStudio.parse("Close-up of @KaiWrenfield in the rain", production: nil, actors: actors)
        XCTAssertEqual(s.cast.first?.name, "Kai Wrenfield")
        XCTAssertEqual(s.shotType, .closeUp)
    }

    func testMentionAutocomplete() {
        let (p, actors) = makeCast()
        let cands = MentionParser.candidates(production: p, actors: actors)
        XCTAssertTrue(cands.contains { $0.token == "CoachHarris" })
        XCTAssertEqual(MentionParser.partial(in: "Pool scene with @Coa"), "coa")
        XCTAssertNil(MentionParser.partial(in: "Pool scene with @Coach and"))
        let c = cands.first { $0.token == "CoachHarris" }!
        XCTAssertEqual(MentionParser.complete("Pool scene with @Coa", with: c), "Pool scene with @CoachHarris ")
    }

    func testFastFrameWriterProducesExactLength() async throws {
        let url = MediaStore.newURL(in: MediaStore.temp, ext: "mp4")
        let ci = CIContext()
        try await TitleRenderer.writeMovieCI(to: url, size: CGSize(width: 320, height: 180), seconds: 2, fps: 24, context: ci) { i, _ in
            CIImage(color: CIColor(red: Double(i % 24) / 24, green: 0.2, blue: 0.4)).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180))
        }
        let asset = AVURLAsset(url: url)
        let dur = try await asset.load(.duration).seconds
        XCTAssertEqual(dur, 2, accuracy: 0.1)
        let size = try await asset.loadTracks(withMediaType: .video).first!.load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 320, height: 180))
    }

    func testImageToVideoWithMentionedCharacter() async throws {
        let (p, actors) = makeCast()
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 450)).image { c in
            UIColor(red: 0.1, green: 0.4, blue: 0.6, alpha: 1).setFill(); c.fill(CGRect(x: 0, y: 0, width: 800, height: 450))
            UIColor(red: 0.9, green: 0.8, blue: 0.5, alpha: 1).setFill(); c.cgContext.fillEllipse(in: CGRect(x: 600, y: 40, width: 80, height: 80))
        }
        let clip = try await FilmStudio.imageToVideo(image: photo, prompt: "Slow pan right at sunset. @Beau stands by the water.\n@Beau: One more length.",
                                                     title: "Sunset", production: p, actors: actors, seconds: 2, animateSubject: true,
                                                     quality: .draft, aspect: .widescreen, overrides: { $0.voice = .silent },
                                                     jarvis: JarvisDirector(), context: ctx) { _, _ in }
        XCTAssertEqual(clip.mode, FilmMode.imageToVideo.rawValue)
        XCTAssertEqual(clip.castNames, ["BEAU"])
        XCTAssertNotNil(clip.sourceImageFile)
        let asset = AVURLAsset(url: try XCTUnwrap(MediaStore.url(clip.fileName)))
        let v = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(v.count, 1)
        let size = try await v[0].load(.naturalSize)
        XCTAssertEqual(size.height, 540)
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<FilmClip>()).count, 1, "Saved to the clip library")
    }

    func testTextToVideoOnACGISet() async throws {
        try XCTSkipUnless(CGISetBuilder.isAvailable, "No Metal device in this environment")
        let (p, actors) = makeCast()
        let clip = try await FilmStudio.textToVideo(prompt: "Space station corridor, orbit, sparks. @Beau and @CoachHarris argue.", title: "", production: p,
                                                    actors: actors, seconds: 2, quality: .draft, aspect: .widescreen,
                                                    overrides: { $0.voice = .silent; $0.backdrop = .cgi },
                                                    jarvis: JarvisDirector(), context: ctx) { _, _ in }
        XCTAssertEqual(clip.castNames, ["BEAU", "COACH HARRIS"])
        XCTAssertTrue(clip.notes.contains("CGI set: Space Station"))
        XCTAssertTrue(clip.notes.contains("Sparks"))
    }

    func testConsentStillGuardsMentions() async throws {
        let (p, actors) = makeCast()
        actors[0].isRealPersonLikeness = true
        do {
            _ = try await FilmStudio.textToVideo(prompt: "@Beau in the pool", title: "", production: p, actors: actors, seconds: 2, quality: .draft,
                                                 aspect: .widescreen, overrides: { $0.voice = .silent }, jarvis: JarvisDirector(), context: ctx) { _, _ in }
            XCTFail("A real likeness without consent must not be filmed")
        } catch let e as FilmingError {
            if case .consent = e {} else { XCTFail("\(e)") }
        }
    }

    func testFasterImageDefaults() {
        XCTAssertLessThanOrEqual(PerformanceProfile.balanced.diffusionSteps, 15)
        XCTAssertEqual(FilmingOptions().fps, 24)
    }
}
