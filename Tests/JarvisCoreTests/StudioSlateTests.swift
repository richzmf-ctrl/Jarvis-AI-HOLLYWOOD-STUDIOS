import XCTest
@testable import JarvisCore

final class StudioSlateTests: XCTestCase {
    func testTenStudiosWithIdentity() {
        XCTAssertEqual(StudioCatalog.studios.count, 10)
        XCTAssertEqual(Set(StudioCatalog.studios.map(\.id)).count, 10)
        XCTAssertEqual(StudioCatalog.studio("everheart")?.flagshipFranchise, "Synchronised Motion")
        XCTAssertEqual(StudioCatalog.studio("infinity")?.flagshipFranchise, "SuperStones")
        XCTAssertEqual(StudioCatalog.studio("enchanted")?.flagshipFranchise, "Camp Allstaria: Reborn")
    }

    func testOfficialSlateHas32ProductionsAnd14Storybound() throws {
        let s = ProductionSlate.official()
        XCTAssertEqual(s.count, 32)
        XCTAssertEqual(s.filter { $0.year == 2026 }.count, 8)
        XCTAssertEqual(s.filter { $0.year == 2027 }.count, 24)
        XCTAssertEqual(s.filter(\.isStorybound).count, 14)
        XCTAssertEqual(s.filter { $0.year == 2026 && $0.isStorybound }.count, 5)
        XCTAssertEqual(s.filter { $0.year == 2027 && $0.isStorybound }.count, 9)
        XCTAssertEqual(Set(s.map(\.id)).count, 32)
        XCTAssertTrue(s.allSatisfy { StudioCatalog.studio($0.studioID) != nil })
        XCTAssertEqual(s.first { $0.title.contains("Under the Mistletoe") }?.targetRuntime, 90...105)
    }

    func testInstallIsMetadataOnlyAndEditable() throws {
        let store = try ProjectStore()
        XCTAssertEqual(try ProductionSlate.install(into: store), 32)
        XCTAssertEqual(try store.projects().count, 0, "installation must not generate productions")
        var e = try store.all(SlateEntry.self, projectID: SlateEntry.scope).first { $0.title == "Blackwood" }!
        e.targetDate = "2027-10-15"; try store.save(e)
        XCTAssertEqual(try ProductionSlate.install(into: store), 0)
        XCTAssertEqual(try store.fetch(SlateEntry.self, id: e.id)?.targetDate, "2027-10-15", "re-install must not overwrite owner edits")
        let p = try ProductionSlate.startProduction(e.id, store: store, ownerName: "Zachary")
        XCTAssertEqual(p.studioID, "nightmare"); XCTAssertEqual(p.ownerInvolvement, .notInCast); XCTAssertEqual(p.productionApproach, .autonomousDigitalCast)
        XCTAssertEqual(try ProductionSlate.startProduction(e.id, store: store, ownerName: "Zachary").id, p.id)
        try store.delete(SlateEntry.self, id: e.id)
        XCTAssertNil(try store.fetch(SlateEntry.self, id: e.id))
    }

    func testStoryboundOrdersConvergenceAndContinuity() throws {
        let store = try ProjectStore()
        let sb = Storybound(store: store)
        try sb.installFoundation(); try sb.installFoundation()
        XCTAssertEqual(try sb.entries().count, 14)
        XCTAssertGreaterThanOrEqual(try sb.productionsPerYear()[2027] ?? 0, 5)
        XCTAssertGreaterThanOrEqual(try sb.productionsPerYear()[2026] ?? 0, 5)
        let chrono = try sb.viewingOrder(.chronological)
        XCTAssertEqual(chrono.first?.title, "MyStreet: Before the Beginning", "prequel comes first chronologically")
        XCTAssertEqual(try sb.viewingOrder(.release).first?.title, "Storybound: The Beginning")
        XCTAssertFalse(try sb.viewingOrder(.character, characterID: "chr_zachary").isEmpty)
        XCTAssertTrue(try sb.viewingOrder(.character, characterID: "chr_zachary").allSatisfy { $0.characterIDs.contains("chr_zachary") })

        XCTAssertThrowsError(try sb.converge(universeID: "mystreet", approvedByOwner: true))
        _ = try sb.completeArc(universeID: "synchronised-motion", arc: "Season 1")
        XCTAssertThrowsError(try sb.converge(universeID: "synchronised-motion", approvedByOwner: false))
        XCTAssertNotNil(try sb.converge(universeID: "synchronised-motion", approvedByOwner: true).convergedWithEarthPrime)

        var mira = UniverseCharacter(id: "chr_mira", name: "Mira Vale", universeID: "earth-prime", birthYear: 2008)
        mira.status = .deceased; try store.save(mira)
        try store.save(ContinuityEvent(universeID: "earth-prime", storyYear: 2027, summary: "Mira falls at the Storykeeper's gate", characterIDs: ["chr_mira"], kind: .death))
        let script = "INT. LIBRARY - NIGHT\n\nMIRA, 30, steps out of the shadows.\n\nMIRA\nYou thought I was gone.\n"
        let issues = try sb.check(screenplay: script, universeID: "earth-prime", storyYear: 2028)
        XCTAssertTrue(issues.contains { $0.message.contains("died") })
        XCTAssertTrue(issues.contains { $0.message.contains("introduced as 30") })
        XCTAssertTrue(try sb.check(screenplay: script.replacingOccurrences(of: "NIGHT", with: "NIGHT (FLASHBACK)").replacingOccurrences(of: "30", with: "19"),
                                   universeID: "earth-prime", storyYear: 2028).isEmpty)
    }
}
