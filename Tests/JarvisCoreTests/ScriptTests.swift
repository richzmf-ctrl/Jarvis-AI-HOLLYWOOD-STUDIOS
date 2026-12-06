import XCTest
@testable import JarvisCore

final class ScriptTests: XCTestCase {
    var screenplay: Screenplay { FountainParser.parse(String(decoding: Fixtures.data("screenplay.fountain"), as: UTF8.self)) }

    func testFountainParsing() {
        let sp = screenplay
        XCTAssertEqual(sp.titlePage["title"], "SYNCHRONISED MOTION: UNDER THE MISTLETOE")
        XCTAssertEqual(sp.sceneCount, 9)
        let cues = Set(sp.elements.compactMap { if case .character(let n, _, _) = $0 { return n }; return nil })
        XCTAssertEqual(cues, ["BEAU", "OLIVER", "COACH HALVORSEN", "MARCUS", "PRIYA", "CROWD"])
        XCTAssertTrue(sp.elements.contains(.transition("CUT TO:")))
        XCTAssertTrue(sp.elements.contains(.parenthetical("(holding up a hideous knitted reindeer)")))
        XCTAssertTrue(sp.elements.contains { if case .character("COACH HALVORSEN", let ext, _) = $0 { return ext == ["CONT'D"] }; return false })
        XCTAssertFalse(sp.elements.contains { if case .action(let a) = $0 { return a.contains("WORKING DRAFT") }; return false }, "boneyard stripped")
    }

    func testFountainRoundTrip() {
        let sp = screenplay
        XCTAssertEqual(FountainParser.parse(FountainParser.write(sp)).sceneCount, sp.sceneCount)
    }

    func testSceneBreakdown() {
        let r = SceneBreakdownEngine(ownerCharacters: ["BEAU"]).breakdown(screenplay, projectID: "p")
        XCTAssertEqual(r.scenes.count, 9)
        let s1 = r.scenes[0]
        XCTAssertEqual(s1.intExt, .exterior)
        XCTAssertEqual(s1.location, "UNIVERSITY CAMPUS")
        XCTAssertEqual(s1.timeOfDay, "PRE-DAWN")
        XCTAssertTrue(s1.requiresLiveAction)
        XCTAssertFalse(s1.requiresDigitalCoStar, "Beau is alone in scene 1")
        XCTAssertTrue(s1.vfxNotes.contains { $0.contains("snow") })
        let s2 = r.scenes[1]
        XCTAssertEqual(Set(s2.speakingCharacters), ["OLIVER", "BEAU"])
        XCTAssertTrue(s2.requiresDigitalCoStar)
        XCTAssertTrue(s2.props.contains("stopwatch"))
        XCTAssertEqual(r.scenes[3].location, "DORMITORY - BEAU'S ROOM")
        let beau = r.characters.first { $0.name == "BEAU" }!
        XCTAssertEqual(beau.performer, .liveActionUser)
        XCTAssertEqual(beau.sceneCount, 9)
        XCTAssertEqual(r.characters.first { $0.name == "OLIVER" }?.performer, .digitalActor)
        XCTAssertEqual(beau.relationships.first?.otherCharacter, "OLIVER")
        XCTAssertGreaterThan(r.totalEstimatedSeconds, 240)
        XCTAssertTrue(r.locations.contains { $0.name == "AQUATIC CENTER - POOL DECK" && $0.sceneNumbers.count == 4 })
    }

    func testHeadingParser() {
        let (ie, loc, tod) = SceneBreakdownEngine.parseHeading("INT./EXT. CAR - MOVING - NIGHT")
        XCTAssertEqual(ie, .both); XCTAssertEqual(loc, "CAR - MOVING"); XCTAssertEqual(tod, "NIGHT")
    }

    func testDocxImport() throws {
        let doc = try DocumentImporter().importDocument(filename: "sample.docx", data: Fixtures.data("sample.docx"))
        XCTAssertEqual(doc.kind, .screenplay)
        XCTAssertEqual(doc.screenplay?.sceneCount, 1)
        XCTAssertTrue(doc.text.contains("You're in my lane."))
    }

    func testEpubImport() throws {
        let doc = try DocumentImporter().importDocument(filename: "sample.epub", data: Fixtures.data("sample.epub"))
        XCTAssertEqual(doc.kind, .prose)
        XCTAssertEqual(doc.chapters.map { $0.title }, ["Chapter One", "Chapter Two", "Chapter Three"])
        XCTAssertTrue(doc.chapters[2].text.contains("\"You leave early,\""), "entities decoded")
        let plan = AdaptationPlanner().plan(chapters: doc.chapters, mode: .christmasHoliday, runtimeMinutes: 96)
        XCTAssertEqual(plan.count, 4)
        XCTAssertEqual(plan.flatMap { $0.sourceChapters }.count, 3)
        XCTAssertEqual(plan.map { $0.targetMinutes }.reduce(0, +), 96, accuracy: 0.001)
    }

    func testPDFWithoutExtractorReportsHonestly() {
        XCTAssertThrowsError(try DocumentImporter().importDocument(filename: "x.pdf", data: Data("%PDF".utf8))) { e in
            XCTAssertTrue("\(e)".contains("PDFKit"))
        }
    }

    func testInflateStoredAndFixedBlocks() throws {
        // Stored block: BFINAL=1, BTYPE=00, LEN=5, NLEN=~5, "hello"
        XCTAssertEqual(try Inflate.decompress([0x01, 0x05, 0x00, 0xFA, 0xFF] + Array("hello".utf8)), Array("hello".utf8))
        // Fixed-Huffman "a" (from zlib raw deflate of "a"): 4b 04 00
        XCTAssertEqual(try Inflate.decompress([0x4b, 0x04, 0x00]), Array("a".utf8))
    }
}
