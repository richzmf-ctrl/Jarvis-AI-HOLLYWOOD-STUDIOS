import XCTest
import SwiftData
@testable import ZMFStudios

@MainActor
final class OmniverseTests: XCTestCase {
    var container: ModelContainer!
    var ctx: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = PersistenceController.makeContainer(inMemory: true)
    }

    private func production(_ title: String, genres: [String], universe: String = "", characters: [String] = [], scene: String? = nil) -> Production {
        let p = Production(title: title, format: .feature)
        p.genres = genres
        p.universeName = universe
        ctx.insert(p)
        for (i, n) in characters.enumerated() {
            let c = StoryCharacter(name: n, role: i == 0 ? .lead : .supporting)
            c.production = p
            ctx.insert(c)
        }
        if let scene {
            let ep = Episode(season: 1, number: 1, title: "One", targetMinutes: 10)
            ep.production = p
            ctx.insert(ep)
            let s = SceneItem(number: 1, heading: "INT. AQUATIC CENTRE - DAY", summary: "")
            s.screenplayText = "INT. AQUATIC CENTRE - DAY\n\n" + scene
            s.episode = ep
            ctx.insert(s)
        }
        return p
    }

    func testFoundingUniversesAndPhaseZero() throws {
        OmniverseSeeder.ensureFounded(ctx)
        let u = Omni.universes(ctx)
        XCTAssertEqual(Set(u.map(\.code)), ["U-000", "U-001", "U-002", "U-003", "U-004", "U-005", "U-006"])
        XCTAssertEqual(Omni.universe("U-000", ctx)?.universeKind, .earthPrime)
        XCTAssertEqual(Omni.universe("U-000", ctx)?.canonVisibility, .hidden)
        XCTAssertTrue(Omni.universe("U-005", ctx)!.rightsStatus.isRestricted)
        XCTAssertTrue(Omni.universe("U-006", ctx)!.rightsStatus.isRestricted)
        // Phase 0: only Our World and Synchronised Motion are visible to audiences.
        let visible = u.filter { $0.isVisibleToAudience(currentPhase: 0) }.map(\.code)
        XCTAssertEqual(Set(visible), ["U-001", "U-002"])
        XCTAssertEqual(Omni.phases(ctx).first?.title, "Phase 0 — Origins")
        XCTAssertTrue(Omni.crossovers(ctx).contains { $0.isConvergence && $0.canonVisibility == .hidden })
        // Idempotent
        OmniverseSeeder.ensureFounded(ctx)
        XCTAssertEqual(Omni.universes(ctx).count, 7)
    }

    func testDemoProductionRegistersInSynchronisedMotionWithCharacterNames() throws {
        let p = DemoContent.installSynchronisedMotion(context: ctx)
        XCTAssertEqual(p.universeCode, "U-002")
        XCTAssertTrue(p.omniCode.hasPrefix("P-"))
        XCTAssertEqual(p.phaseNumber, 0)
        XCTAssertEqual(p.registrationClass, RegistrationClass.existing.rawValue)
        XCTAssertTrue(Omni.phases(ctx).first!.slate.contains(p.omniCode))
        let beau = p.characters.first { $0.name == "BEAU" }!
        XCTAssertNotNil(beau.omniCharacterCode)
        XCTAssertEqual(beau.actor?.fullName, "Kai Wrenfield")
        // In production only the character name is used; the actor name appears in credits.
        XCTAssertEqual(CharacterBilling.screenName(beau), "Beau")
        XCTAssertEqual(CharacterBilling.creditLine(beau), "Beau — Kai Wrenfield")
    }

    func testTenConsistentDemoActors() throws {
        let cast = DemoCast.install(context: ctx)
        XCTAssertEqual(cast.count, 10)
        XCTAssertEqual(Set(cast.values.map(\.visualSeed)).count, 10)
        XCTAssertTrue(cast.values.allSatisfy { $0.isDemoActor && $0.consent?.isFictional == true && !$0.isRealPersonLikeness })
        XCTAssertEqual(DemoCast.install(context: ctx).count, 10)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<DigitalActor>()), 10, "install is idempotent")
        // Same seed + DNA = same prompt every time.
        let kai = cast["kai"]!
        XCTAssertEqual(PromptBuilder.headshot(for: kai), PromptBuilder.headshot(for: kai))
        XCTAssertTrue(PromptBuilder.headshot(for: kai).contains("zmf-kai"))
    }

    func testDemoVoicesAreBundledAndLoadable() throws {
        for key in DemoCast.specs.map(\.key) {
            let url = try XCTUnwrap(Bundle.main.url(forResource: "demo_\(key)", withExtension: "wav"), "missing demo_\(key).wav")
            let ref = try VoiceReference.load(url: url, label: key)
            XCTAssertGreaterThan(Double(ref.samples.count) / Double(ref.sampleRate), 3, key)
        }
    }

    func testOneActorTwoCharactersAreNotRelated() throws {
        OmniverseSeeder.ensureFounded(ctx)
        let actor = DigitalActor(fullName: "Dual Role")
        ctx.insert(actor)
        let p = production("Twin Lives", genres: ["Drama"], characters: ["ANNA", "CLARA"])
        p.characters.forEach { $0.actor = actor }
        UniverseRegistrar.register(p, ctx)
        let codes = p.characters.compactMap(\.omniCharacterCode)
        XCTAssertEqual(Set(codes).count, 2, "each character has its own permanent ID")
        XCTAssertTrue(Omni.relationships(ctx).isEmpty, "sharing an actor never creates a relationship")
    }

    func testNewUniverseAndThirdPartyLock() throws {
        OmniverseSeeder.ensureFounded(ctx)
        let fantasy = production("The Glass Forest", genres: ["Fantasy", "Adventure"], characters: ["WREN"])
        let plan = UniverseRegistrar.register(fantasy, ctx)
        XCTAssertEqual(plan.registrationClass, .newUniverse)
        XCTAssertEqual(fantasy.universeCode, "U-007")
        XCTAssertFalse(plan.revealedToAudience, "internal connection only")
        XCTAssertFalse(plan.method.isEmpty); XCTAssertFalse(plan.justification.isEmpty)

        let fan = production("Avengers: Pool Party", genres: ["Superhero"])
        UniverseRegistrar.register(fan, ctx)
        XCTAssertEqual(fan.universeCode, "U-005")
        XCTAssertEqual(fan.rightsStatus, .thirdPartyRestricted)
        XCTAssertFalse(ConsentGuard.blockers(for: fan, use: .export).isEmpty, "third-party crossovers cannot be exported")
    }

    func testTrailerReferencesParentAndCreatesNoCanon() throws {
        let parent = DemoContent.installSynchronisedMotion(context: ctx)
        let trailer = Production(title: "Synchronised Motion — Official Trailer", format: .trailer)
        ctx.insert(trailer)
        UniverseRegistrar.register(trailer, ctx)
        XCTAssertEqual(trailer.canon, .trailer)
        XCTAssertEqual(trailer.parentProductionCode, parent.omniCode)
        XCTAssertEqual(trailer.universeCode, parent.universeCode)
    }

    func testGenrePreservationBlocksPowersInGroundedUniverse() throws {
        OmniverseSeeder.ensureFounded(ctx)
        let p = production("Synchronised Motion — Season 2", genres: ["Sports", "Romance"], universe: "Synchronised Motion",
                           characters: ["BEAU", "OLIVER"], scene: "BEAU opens a magic portal at the bottom of the pool.")
        UniverseRegistrar.register(p, ctx)
        XCTAssertEqual(p.universeCode, "U-002")
        let report = OmniContinuity.check(p, ctx)
        XCTAssertTrue(report.blockers.contains { $0.category == .rules })
    }

    func testDeathConflictThenAlternateTimeline() throws {
        let demo = DemoContent.installSynchronisedMotion(context: ctx)
        let beauCode = demo.characters.first { $0.name == "BEAU" }!.omniCharacterCode!
        let beau = Omni.character(beauCode, ctx)!
        beau.lifeStatus = LifeStatus.deceased.rawValue
        beau.deathProductionCode = demo.omniCode

        let p = production("Synchronised Motion — Season 2", genres: ["Sports", "Drama"], universe: "Synchronised Motion",
                           characters: ["BEAU", "OLIVER"], scene: "BEAU walks onto the pool deck and smiles at OLIVER.")
        UniverseRegistrar.register(p, ctx)
        XCTAssertEqual(p.characters.first { $0.name == "BEAU" }?.omniCharacterCode, beauCode, "same character, same permanent ID")
        let report = OmniContinuity.check(p, ctx)
        XCTAssertTrue(report.blockers.contains { $0.category == .death })
        OmniContinuity.record(report, ctx)
        XCTAssertFalse(OmniContinuity.openBlockers(p, ctx).isEmpty)

        let alt = OmniContinuity.branchAlternateTimeline(p, reason: "What if Beau survived?", ctx)
        XCTAssertEqual(alt.universeKind, .alternateTimeline)
        XCTAssertEqual(alt.parentCode, "U-002")
        XCTAssertEqual(Omni.character(beauCode, ctx)?.status, .deceased, "established canon is untouched")
        let variant = p.characters.first { $0.name == "BEAU" }!.omniCharacterCode!
        XCTAssertNotEqual(variant, beauCode)
        XCTAssertEqual(Omni.character(variant, ctx)?.variantOfCode, beauCode)
        XCTAssertTrue(OmniContinuity.openBlockers(p, ctx).isEmpty)
        XCTAssertFalse(try ctx.fetch(FetchDescriptor<CanonRevision>()).isEmpty, "the move is documented")
        XCTAssertTrue(OmniContinuity.check(p, ctx).blockers.isEmpty)
    }

    func testPhaseGeneratorAppendsAndRevealsWithoutThirdParty() throws {
        _ = DemoContent.installSynchronisedMotion(context: ctx)
        let p0 = Omni.phases(ctx).first!
        let p0Title = p0.title
        let next = PhaseGenerator.generateNext(ctx)
        XCTAssertEqual(next.number, 1)
        XCTAssertEqual(next.phaseStatus, .planned)
        XCTAssertEqual(Set(next.newUniverseCodes), ["U-003", "U-004"])
        XCTAssertTrue(next.slate.contains { $0.contains("Synchronised Motion — Season 2") })
        XCTAssertFalse(next.slate.contains { $0.contains("Marvel") || $0.contains("Once Upon") })
        XCTAssertFalse(next.postCreditScenes.joined().contains("Earth Prime"), "no premature reveal")
        XCTAssertEqual(Omni.phases(ctx).first!.title, p0Title, "previous phases preserved")
        PhaseGenerator.activate(next, ctx)
        XCTAssertEqual(Omni.currentPhase(ctx), 1)
        XCTAssertTrue(Omni.universe("U-003", ctx)!.isVisibleToAudience(currentPhase: 1))
        XCTAssertFalse(Omni.universe("U-005", ctx)!.isVisibleToAudience(currentPhase: 1))
        let entry = next.slate.first { $0.contains("Season 2") }!
        let s2 = try XCTUnwrap(PhaseGenerator.greenlight(entry, in: next, ctx))
        XCTAssertEqual(s2.universeCode, "U-002")
        XCTAssertTrue(next.slate.contains(s2.omniCode))
    }

    func testWorldTreeDNA() throws {
        OmniverseSeeder.ensureFounded(ctx)
        let p = production("Family Tides", genres: ["Family", "Drama"], characters: ["GRAN", "MUM", "KID"])
        UniverseRegistrar.register(p, ctx)
        let c = p.characters.sorted { $0.name < $1.name }.compactMap(\.omniCharacterCode) // GRAN, KID, MUM
        WorldTree.relate(c[0], c[2], .parent, in: p.omniCode, ctx)
        WorldTree.relate(c[2], c[1], .adoptiveParent, in: p.omniCode, ctx)
        XCTAssertNil(WorldTree.relate(c[0], c[2], .parent, in: p.omniCode, ctx), "no duplicates")
        let anc = WorldTree.ancestors(of: c[1], ctx)
        XCTAssertEqual(anc.map { $0.code }, [c[2], c[0]])
        XCTAssertEqual(WorldTree.descendants(of: c[0], ctx).count, 2)
    }

    func testAutonomousSettingsLockConsent() {
        let s = AutonomousSettings()
        XCTAssertTrue(s.fictionalOrConsentingActorsOnly)
        XCTAssertFalse(s.thirdPartyAllowed)
        XCTAssertEqual(AutonomousCapability.allCases.count, 20)
    }

    func testBundledModelsAbsentInSimulatorAreReportedHonestly() {
        let registry = ModelRegistry()
        if registry.voiceCloneModel == nil {
            let entry = registry.capabilityReport().first { $0.category == .voiceCloning }!
            XCTAssertEqual(entry.status, .needsModel)
        }
        XCTAssertTrue(VoiceCloneEngine.isCompiledIn)
    }
}
