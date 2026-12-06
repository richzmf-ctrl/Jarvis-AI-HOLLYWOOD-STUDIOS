import XCTest
@testable import JarvisCore

final class CanonTemplateTests: XCTestCase {
    func testTemplateInstallsChristmasProductionWithoutTouchingOriginal() throws {
        let store = try ProjectStore()
        let original = Project(title: "Synchronised Motion", format: .tvSeries, genre: "drama", logline: "ORIGINAL — do not modify")
        try store.save(original)
        let r = try SynchronisedMotionTemplate.install(into: store, contentDirectory: Fixtures.productionContent, parentProjectID: original.id)
        XCTAssertEqual(r.parent.id, original.id)
        XCTAssertEqual(try store.fetch(Project.self, id: original.id)?.logline, "ORIGINAL — do not modify")
        XCTAssertEqual(r.project.parentProjectID, original.id)
        XCTAssertEqual(r.project.targetRuntimeMinutes, 90...105)
        XCTAssertTrue(r.canonReport.passed, r.canonReport.markdown(title: "x"))
        XCTAssertEqual(r.canonReport.checked, 12)
        XCTAssertEqual(r.canonReport.unverifiedElements.count, 12, "nothing verified until the original source is imported")
        XCTAssertTrue(r.rejectedProposals.isEmpty)
        let decisions = try store.all(AdaptationDecision.self, projectID: r.project.id)
        XCTAssertTrue(decisions.allSatisfy { $0.status == .proposed && $0.isCreativeAddition })
        XCTAssertEqual(try store.all(ProductionDocument.self, projectID: r.project.id).count, 7)
        // Idempotent
        let again = try SynchronisedMotionTemplate.install(into: store, contentDirectory: Fixtures.productionContent, parentProjectID: original.id)
        XCTAssertEqual(again.project.id, r.project.id)
        XCTAssertEqual(try store.projects().count, 2)
    }

    func testCanonLockRejectsCanonBreakingProposals() {
        let lock = CanonLock(elements: SynchronisedMotionTemplate.canon(projectID: "p"))
        let bad1 = lock.screen(decision: AdaptationDecision(projectID: "p", summary: "Make Oliver female to broaden appeal"))
        XCTAssertEqual(bad1.status, .rejected)
        XCTAssertTrue(bad1.canonConflicts.contains("Both romantic leads are male"))
        let bad2 = lock.screen(decision: AdaptationDecision(projectID: "p", summary: "Remove the championship and end at the formal"))
        XCTAssertEqual(bad2.status, .rejected)
        let ok = lock.screen(decision: AdaptationDecision(projectID: "p", summary: "Add a snowball fight on the quad", rationale: "Replace with original scene if one exists."))
        XCTAssertEqual(ok.status, .proposed)
    }

    func testCanonCheckDetectsDroppedElements() {
        let lock = CanonLock(elements: SynchronisedMotionTemplate.canon(projectID: "p"))
        let r = lock.check(adaptationText: "A Christmas story about a baker on campus.")
        XCTAssertFalse(r.passed)
        XCTAssertTrue(r.violations.contains { $0.statement.contains("Oliver Fowler") })
    }

    func testCanonVerificationAgainstImportedSource() {
        let lock = CanonLock(elements: SynchronisedMotionTemplate.canon(projectID: "p"))
        let verified = lock.verified(against: "Beau loved to swim. Oliver Fowler was the captain.")
        XCTAssertTrue(verified.first { $0.statement.hasPrefix("Beau is") }!.verifiedAgainstSource)
        XCTAssertFalse(verified.first { $0.statement.contains("championship") || $0.requiredTerms == ["championship"] }!.verifiedAgainstSource)
    }
}
