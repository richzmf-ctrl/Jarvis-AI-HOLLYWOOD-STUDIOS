import Foundation

/// Creates the featured first production: SYNCHRONISED MOTION: UNDER THE MISTLETOE.
/// Content files (screenplay + department documents) live in Productions/SynchronisedMotion-UnderTheMistletoe/.
public enum SynchronisedMotionTemplate {
    public static let title = "Synchronised Motion: Under the Mistletoe"
    public static let originalTitle = "Synchronised Motion"

    public struct Result { public let project: Project; public let parent: Project; public let canonReport: CanonReport; public let rejectedProposals: [AdaptationDecision] }

    public static func canon(projectID p: String) -> [CanonElement] {
        [
            CanonElement(projectID: p, category: .character, statement: "Beau is a guarded, competitive college swimmer", requiredTerms: ["Beau", "swim"]),
            CanonElement(projectID: p, category: .character, statement: "Oliver Fowler is the popular swimming team captain", requiredTerms: ["Oliver Fowler", "captain"]),
            CanonElement(projectID: p, category: .relationship, statement: "Both romantic leads are male", requiredTerms: ["Beau", "Oliver"],
                         forbiddenTerms: ["oliver is a woman", "beau is a woman", "make oliver female", "make beau female", "her name is oliver"]),
            CanonElement(projectID: p, category: .relationship, statement: "Enemies-to-lovers relationship", requiredTerms: ["rival"]),
            CanonElement(projectID: p, category: .world, statement: "University life", requiredTerms: ["campus", "dorm"]),
            CanonElement(projectID: p, category: .world, statement: "Competitive swimming", requiredTerms: ["pool", "relay"]),
            CanonElement(projectID: p, category: .theme, statement: "Emotional vulnerability", requiredTerms: ["nobody expects"]),
            CanonElement(projectID: p, category: .theme, statement: "Competitive rivalry and romantic tension", requiredTerms: ["rival", "close"]),
            CanonElement(projectID: p, category: .theme, statement: "Character growth", requiredTerms: ["this time"]),
            CanonElement(projectID: p, category: .theme, statement: "Choosing love over fear", requiredTerms: ["love over fear"]),
            CanonElement(projectID: p, category: .emotionalMoment, statement: "The emotional significance of their eventual public relationship", requiredTerms: ["public relationship"]),
            CanonElement(projectID: p, category: .storyline, statement: "Swimming-related climax or a faithful holiday equivalent", requiredTerms: ["championship"]),
        ]
    }

    public static func proposals(projectID p: String) -> [AdaptationDecision] {
        [
            AdaptationDecision(projectID: p, summary: "Set the story in the three weeks before Christmas", rationale: "Holiday clock intensifies rivalry and romance"),
            AdaptationDecision(projectID: p, summary: "Winter Invitational Championship as the climax", rationale: "Holiday equivalent of the original swimming climax — verify against source"),
            AdaptationDecision(projectID: p, summary: "Coach forces Beau and Oliver to train together through the break", rationale: "Engine for enemies-to-lovers"),
            AdaptationDecision(projectID: p, summary: "Campus Christmas tree lighting, Christmas formal and a mistletoe scene", rationale: "Romantic set-pieces"),
            AdaptationDecision(projectID: p, summary: "Christmas Eve emotional revelation", rationale: "Vulnerability and growth"),
            AdaptationDecision(projectID: p, summary: "Public relationship moment on the championship pool deck", rationale: "Eventual public relationship — verify timing against source"),
            AdaptationDecision(projectID: p, summary: "Add supporting characters Coach Halvorsen, Priya, Marcus and Beau's mother", rationale: "Replace with original supporting cast once the source is imported"),
        ]
    }

    /// Creates (or returns the existing) Christmas production and its parent TV adaptation record.
    public static func install(into store: ProjectStore, contentDirectory: URL, ownerCharacters: [String] = ["BEAU"],
                               ownerName: String = "Zachary Froelicher", company: String = "ZMF Hollywood Studios",
                               parentProjectID: String? = nil) throws -> Result {
        let projects = try store.projects()
        let parent: Project
        if let pid = parentProjectID, let p = try store.fetch(Project.self, id: pid) { parent = p }
        else if let p = projects.first(where: { $0.title == originalTitle && $0.format == .tvSeries }) { parent = p }
        else {
            parent = Project(title: originalTitle, subtitle: "Original television adaptation", format: .tvSeries,
                             genre: "LGBTQ+ romantic sports drama",
                             logline: "Original series adaptation — preserved unchanged; the Christmas film is a separate derived production.",
                             ownerName: ownerName, productionCompany: company)
            try store.save(parent)
        }
        if let existing = projects.first(where: { $0.title == title }) {
            let report = CanonLock(elements: try store.all(CanonElement.self, projectID: existing.id)).check(adaptationText: try adaptationText(store, existing.id))
            return Result(project: existing, parent: parent, canonReport: report, rejectedProposals: [])
        }
        let project = Project(title: title, subtitle: "A Christmas adaptation of \(originalTitle)", format: .holidayFeature,
                              genre: "LGBTQ+ romantic sports drama / Christmas romance",
                              logline: "Three weeks before Christmas, a guarded college swimmer is forced to train through the holidays with the charismatic team captain he can't stand — and the closer they get to the Winter Invitational, the harder it becomes to hide what's really happening between them.",
                              targetRuntimeMinutes: 90...105, parentProjectID: parent.id, mode: .studio, ownerName: ownerName, productionCompany: company)
        try store.save(project)

        let scriptURL = contentDirectory.appendingPathComponent("screenplay.fountain")
        let scriptData = try Data(contentsOf: scriptURL)
        let script = try store.importSource(projectID: project.id, filename: "screenplay.fountain", format: "fountain",
                                            content: scriptData, extractedText: String(decoding: scriptData, as: UTF8.self))
        var withScript = project; withScript.primaryScriptSourceID = script.id
        try store.save(withScript)

        let docs: [(String, String, String)] = [
            ("adaptation-analysis", "Adaptation Analysis", "adaptation-analysis.md"), ("treatment", "Feature Film Treatment", "treatment.md"),
            ("characters", "Characters & Digital Actor Specifications", "characters-and-digital-actors.md"),
            ("departments", "Wardrobe, Locations & Swimming Sequences", "departments.md"),
            ("music-marketing", "Soundtrack, Poster & Trailer Plans", "music-and-marketing.md"),
            ("production-timeline", "Final Production Timeline", "production-timeline.md")]
        for (type, docTitle, file) in docs {
            let body = (try? String(contentsOf: contentDirectory.appendingPathComponent(file), encoding: .utf8)) ?? ""
            try store.save(ProductionDocument(projectID: project.id, docType: type, title: docTitle, body: body, generatedBy: "owner+jarvis template"))
        }

        let lock = CanonLock(elements: canon(projectID: project.id))
        for e in lock.elements { try store.save(e) }
        var rejected: [AdaptationDecision] = []
        for d in proposals(projectID: project.id) {
            let screened = lock.screen(decision: d)
            if screened.status == .rejected { rejected.append(screened) }
            try store.save(screened)
        }
        let owners = Set(ownerCharacters.map { $0.uppercased() })
        let profiles: [CharacterProfile] = [
            CharacterProfile(projectID: project.id, name: "BEAU", biography: "Guarded, competitive college swimmer focused on his future and proving himself.",
                             personality: ["guarded", "competitive", "ambitious", "dry wit"], speakingStyle: "short, deflecting, precise",
                             performer: owners.contains("BEAU") ? .liveActionUser : .digitalActor, canonLocked: true),
            CharacterProfile(projectID: project.id, name: "OLIVER", biography: "Oliver Fowler — popular, charismatic swimming team captain who appears to have everything under control.",
                             personality: ["charismatic", "warm", "performs confidence", "secretly pressured"], speakingStyle: "teasing, fast, sincere when it counts",
                             performer: owners.contains("OLIVER") ? .liveActionUser : .digitalActor, canonLocked: true),
        ]
        for c in profiles { try store.save(c) }

        let report = lock.check(adaptationText: try adaptationText(store, project.id))
        try store.save(ProductionDocument(projectID: project.id, docType: "canon-report", title: "Canon Preservation Report",
                                          body: report.markdown(title: title), generatedBy: "jarvis-rules"))
        return Result(project: withScript, parent: parent, canonReport: report, rejectedProposals: rejected)
    }

    /// The text Canon Lock checks: the screenplay and treatment (the story itself — not analysis documents that quote examples).
    static func adaptationText(_ store: ProjectStore, _ p: String) throws -> String {
        let script = try store.primaryScreenplay(projectID: p)?.extractedText ?? ""
        let treatment = try store.all(ProductionDocument.self, projectID: p).filter { $0.docType == "treatment" }.map { $0.body }.joined(separator: "\n")
        return script + "\n" + treatment
    }
}
