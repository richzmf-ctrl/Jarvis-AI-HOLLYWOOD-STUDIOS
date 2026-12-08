import XCTest
import SwiftData
import UIKit
import ZIPFoundation
@testable import ZMFStudios

/// A deterministic stand-in for the bundled language model: answers from a script so the AI paths can be tested.
struct ScriptedEngine: LanguageEngine {
    let name = "Scripted test model"
    let isGenerative = true
    let promptBudgetCharacters = 11_000
    var answer: @Sendable (String) -> String
    func generate(system: String, prompt: String, maxTokens: Int, temperature: Double) async throws -> String { answer(prompt) }
}

/// V0.2.0: document upload formats, development-plan reading, AI shot/VFX/SFX design, designed sounds & particles,
/// storyboard @prompts and the autopilot's stage machine.
@MainActor
final class AutopilotTests: XCTestCase {
    var container: ModelContainer!
    var ctx: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = PersistenceController.makeContainer(inMemory: true)
    }

    func tempDir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    func zip(_ files: [String: String], to url: URL) throws {
        let archive = try Archive(url: url, accessMode: .create, pathEncoding: nil)
        for (path, text) in files.sorted(by: { $0.key < $1.key }) {
            let data = Data(text.utf8)
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count), provider: { pos, size in
                data.subdata(in: Int(pos)..<Int(pos) + size)
            })
        }
    }

    // MARK: Uploads

    func testWordDocxImports() async throws {
        let url = try tempDir().appendingPathComponent("plan.docx")
        let body = (1...3).map { "<w:p><w:r><w:t>Chapter \($0)</w:t></w:r></w:p><w:p><w:r><w:t>" + String(repeating: "The swimmers train at dawn and argue about the relay. ", count: 12) + "</w:t></w:r></w:p>" }.joined()
        try zip(["word/document.xml": "<?xml version=\"1.0\"?><w:document><w:body>\(body)</w:body></w:document>",
                 "docProps/core.xml": "<cp:coreProperties><dc:title>Relay</dc:title><dc:creator>Z. Writer</dc:creator></cp:coreProperties>",
                 "[Content_Types].xml": "<Types/>"], to: url)
        let book = try await BookImporter.importBook(at: url)
        XCTAssertEqual(book.title, "Relay")
        XCTAssertEqual(book.author, "Z. Writer")
        XCTAssertEqual(book.format, "Word")
        XCTAssertEqual(book.chapters.count, 3)
        XCTAssertTrue(book.chapters[0].text.contains("swimmers train at dawn"))
        XCTAssertFalse(book.chapters[0].text.contains("<w:"))
    }

    func testMisnamedFilesAreSniffed() async throws {
        let dir = try tempDir()
        let docx = dir.appendingPathComponent("plan.bin")
        try zip(["word/document.xml": "<w:document><w:body><w:p><w:r><w:t>" + String(repeating: "A diver wins gold. ", count: 20) + "</w:t></w:r></w:p></w:body></w:document>"], to: docx)
        XCTAssertEqual(BookImporter.sniff(docx), "docx")
        let book = try await BookImporter.importBook(at: docx)
        XCTAssertTrue(book.chapters.first?.text.contains("diver wins gold") ?? false)
        let txt = dir.appendingPathComponent("notes.weird")
        try String(repeating: "Logline: a swimmer and a coach. ", count: 5).write(to: txt, atomically: true, encoding: .utf8)
        let t = try await BookImporter.importBook(at: txt)
        XCTAssertEqual(t.format, "Text")
    }

    func testRTFAndODTImport() async throws {
        let dir = try tempDir()
        let rtfURL = dir.appendingPathComponent("pitch.rtf")
        let text = "Title: Deep End\n\n" + String(repeating: "Two rivals share one lane. ", count: 20)
        let data = try NSAttributedString(string: text).data(from: NSRange(location: 0, length: (text as NSString).length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        try data.write(to: rtfURL)
        let rtf = try await BookImporter.importBook(at: rtfURL)
        XCTAssertEqual(rtf.format, "RTF")
        XCTAssertTrue(rtf.chapters.map(\.text).joined().contains("Two rivals share one lane"))

        let odt = dir.appendingPathComponent("pitch.odt")
        try zip(["mimetype": "application/vnd.oasis.opendocument.text",
                 "content.xml": "<office:document-content><office:body><text:p>" + String(repeating: "Storm over the pool. ", count: 20) + "</text:p></office:body></office:document-content>"], to: odt)
        let o = try await BookImporter.importBook(at: odt)
        XCTAssertEqual(o.format, "OpenDocument")
        XCTAssertTrue(o.chapters.first?.text.contains("Storm over the pool") ?? false)
    }

    func testEPUBStoredAsFolderImports() async throws {
        let dir = try tempDir().appendingPathComponent("Book.epub", isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: dir.appendingPathComponent("META-INF"), withIntermediateDirectories: true)
        try fm.createDirectory(at: dir.appendingPathComponent("OEBPS"), withIntermediateDirectories: true)
        try "<container><rootfiles><rootfile full-path=\"OEBPS/content.opf\"/></rootfiles></container>".write(to: dir.appendingPathComponent("META-INF/container.xml"), atomically: true, encoding: .utf8)
        try """
        <package><metadata><dc:title>Folder Book</dc:title><dc:creator>A. Author</dc:creator></metadata>
        <manifest><item id="c1" href="c1.xhtml"/><item id="c2" href="c2.xhtml"/></manifest>
        <spine><itemref idref="c1"/><itemref idref="c2"/></spine></package>
        """.write(to: dir.appendingPathComponent("OEBPS/content.opf"), atomically: true, encoding: .utf8)
        for i in 1...2 {
            try "<html><body><h1>Chapter \(i)</h1><p>\(String(repeating: "The relay team trains before sunrise. ", count: 12))</p></body></html>"
                .write(to: dir.appendingPathComponent("OEBPS/c\(i).xhtml"), atomically: true, encoding: .utf8)
        }
        XCTAssertEqual(BookImporter.sniff(dir), "epub")
        let book = try await BookImporter.importBook(at: dir)
        XCTAssertEqual(book.title, "Folder Book")
        XCTAssertEqual(book.chapters.count, 2)
        XCTAssertEqual(book.chapters[1].title, "Chapter 2")
    }

    func testUnsupportedFormatsExplainWhatToDo() async throws {
        let url = try tempDir().appendingPathComponent("plan.pages")
        try Data([0x00, 0x01, 0x02, 0x00]).write(to: url)
        do { _ = try await BookImporter.importBook(at: url); XCTFail("should throw") }
        catch { XCTAssertTrue(error.localizedDescription.contains("Export To")) }
    }

    func testPickerAcceptsEveryReadableType() {
        let ids = DocumentTypes.readable.map(\.identifier)
        for id in ["com.adobe.pdf", "org.idpf.epub-container", "org.openxmlformats.wordprocessingml.document", "public.rtf", "public.plain-text"] {
            XCTAssertTrue(ids.contains(id), "\(id) must be selectable")
        }
        XCTAssertTrue(ids.contains("public.data"), "Nothing is greyed out in the picker")
    }

    // MARK: Reading the development plan

    let plan = """
    Title: Lane Four
    Logline: A washed-up swimmer coaches the rival who replaced him.
    Format: Limited series
    Episodes: 4
    Episode length: 30 minutes
    Genre: Sports, Drama
    Tone: warm, funny, bruised
    Visual style: teal pool light, handheld, 35mm grain

    Characters:
    - Jack Reyes (34) - lead, former champion turned coach
    - Theo Park (21) - rival sprinter with a secret injury

    Premise: Jack must get Theo to nationals without losing his job or his pride.
    """

    func testHeuristicPlanReaderNeedsNoModel() {
        let b = PlanReader.heuristic(plan)
        XCTAssertEqual(b.title, "Lane Four")
        XCTAssertEqual(b.format, .series)
        XCTAssertEqual(b.episodes, 4)
        XCTAssertEqual(b.minutes, 30)
        XCTAssertEqual(b.genres, ["Sports", "Drama"])
        XCTAssertEqual(b.visualStyle, "teal pool light, handheld, 35mm grain")
        XCTAssertEqual(b.characters.map(\.name), ["JACK REYES", "THEO PARK"])
        XCTAssertEqual(b.characters.first?.role, .lead)
        XCTAssertTrue(b.premise.contains("nationals"))
    }

    func testAIPlanReaderUsesModelJSON() async {
        let engine = ScriptedEngine { _ in
            """
            Here you go: {"title":"Lane Four","logline":"A coach and his rival.","format":"series","episodes":"4","minutesPerEpisode":30,
            "genres":["sports","drama"],"premise":"Jack coaches Theo to nationals.","tone":"warm","visualStyle":"teal light","aspect":"2.39:1",
            "characters":[{"name":"Jack Reyes","role":"lead","age":"32-36","description":"former champion","appearance":"broad shoulders, tired eyes"},
            {"name":"Theo Park","role":"antagonist","age":21,"description":"rival","appearance":"lean, buzz cut"}],"locations":["Aquatic centre"]}
            """
        }
        let b = await PlanReader.read(plan, engine: engine) { _ in }
        XCTAssertEqual(b.readBy, "Scripted test model")
        XCTAssertEqual(b.format, .series)
        XCTAssertEqual(b.episodes, 4)
        XCTAssertEqual(b.aspect, .scope)
        XCTAssertEqual(b.characters.count, 2)
        XCTAssertEqual(b.characters[1].role, .antagonist)
        XCTAssertEqual(b.characters[1].age, "19-23")
        XCTAssertEqual(b.characters[0].appearance, "broad shoulders, tired eyes")
    }

    func testBadModelAnswerFallsBackToRules() async {
        let b = await PlanReader.read(plan, engine: ScriptedEngine { _ in "Sorry, I can't." }) { _ in }
        XCTAssertTrue(b.readBy.contains("Rule-based"))
        XCTAssertEqual(b.title, "Lane Four")
    }

    func testLongPlansAreReadInFull() async {
        final class Counter: @unchecked Sendable { var n = 0 }
        let counter = Counter()
        let long = plan + String(repeating: "\nA long paragraph of world-building about the club and its history. ", count: 600)
        let engine = ScriptedEngine { p in
            counter.n += 1
            return p.contains("Condense") ? "Notes: Jack, Theo, nationals." : "{\"title\":\"Lane Four\",\"format\":\"feature\",\"minutesPerEpisode\":90}"
        }
        let b = await PlanReader.read(long, engine: engine) { _ in }
        XCTAssertGreaterThan(counter.n, 3, "Every part of a long plan is condensed, nothing is skipped")
        XCTAssertEqual(b.format, .feature)
        XCTAssertEqual(b.minutes, 90)
    }

    // MARK: AI design of VFX, SFX, sets and camera

    func makeShotProduction() -> (Production, SceneItem, Shot, Shot) {
        let p = Production(title: "Storm", format: .short)
        ctx.insert(p)
        let ep = Episode(season: 1, number: 1, title: "Storm", targetMinutes: 5); ep.production = p; ctx.insert(ep)
        let scene = SceneItem(number: 1, heading: "EXT. HARBOUR - NIGHT", summary: "A storm hits as Maya runs to the boat.")
        scene.screenplayText = "EXT. HARBOUR - NIGHT\n\nRain lashes the dock. MAYA runs.\n\nMAYA\nCast off!"
        scene.episode = ep; ctx.insert(scene)
        let c = StoryCharacter(name: "MAYA", role: .lead); c.production = p; ctx.insert(c)
        let a = Shot(code: "1A", order: 0, type: .wide); a.action = "Rain lashes the empty dock"; a.scene = scene; ctx.insert(a)
        let b = Shot(code: "1B", order: 1, type: .medium); b.action = "Maya runs through the rain"; b.actorNames = ["MAYA"]; b.scene = scene; ctx.insert(b)
        return (p, scene, a, b)
    }

    func testShotDesignerParsesModelDesignAndInventsEffects() async throws {
        let (p, _, a, b) = makeShotProduction()
        let engine = ScriptedEngine { _ in
            """
            {"shots":[{"code":"1A","vfx":["rain","Lightning"],"sfx":[{"name":"thunder","at":"1.5"}],
              "customSFX":[{"name":"Rope creak","source":"both","startHz":300,"endHz":120,"seconds":1.1,"grit":0.4,"at":2}],
              "customVFX":[{"name":"Sea spray","shape":"streak","count":90,"r":0.8,"g":0.9,"b":1,"direction":"left","speed":0.6}],
              "set":"City Street at Night","camera":"crane","ambience":"Rain","grade":"Poolside Teal","backdrop":"storyboard"}]}
            """
        }
        let r = try await ShotDesigner.designAll(p, engine: engine, context: ctx) { _, _ in }
        XCTAssertEqual(r.ai, 1)
        XCTAssertEqual(r.rules, 1, "Shots the model skipped get the rule-based design")
        a.storyboardFile = "x.jpg"
        let o = FilmingOptions.designed(for: a)
        XCTAssertEqual(o.effects, [.rain, .lightning])
        XCTAssertEqual(o.sfx.count, 2)
        XCTAssertEqual(o.sfx[0].effect, .thunder)
        XCTAssertEqual(o.sfx[0].at, 1.5)
        XCTAssertEqual(o.sfx[1].custom?.name, "Rope creak")
        XCTAssertEqual(o.customVFX.first?.name, "Sea spray")
        XCTAssertEqual(o.cgiSet, .cityStreet)
        XCTAssertEqual(o.move, .crane)
        XCTAssertEqual(o.ambience, .rain)
        XCTAssertEqual(o.grade.name, "Poolside Teal")
        XCTAssertEqual(o.backdrop, .storyboard, "Cast-less storyboard frames are filmed image → video")
        b.storyboardFile = "y.jpg"
        XCTAssertNotEqual(FilmingOptions.designed(for: b).backdrop, .storyboard, "Shots with characters keep their actors' performers")
        XCTAssertTrue(ShotDesign.decode(b.aiDesign)?.designer.contains("Rule") ?? false)
    }

    func testDirectClipWritesDialogueForMentionedCharacters() async {
        let engine = ScriptedEngine { _ in
            "{\"lines\":[\"@Maya: Cast off, now!\",\"@Stranger: Who?\"],\"code\":\"CLIP\",\"vfx\":[\"Rain\"],\"camera\":\"Handheld\"}"
        }
        let d = await ShotDesigner.directClip(prompt: "@Maya runs along the dock in a storm", castTokens: ["maya"], production: nil, imageToVideo: false, engine: engine)
        XCTAssertTrue(d.wroteDialogue)
        XCTAssertTrue(d.prompt.contains("@Maya: Cast off, now!"))
        XCTAssertFalse(d.prompt.contains("Stranger"), "Lines for people not in the clip are dropped")
        XCTAssertEqual(d.design.vfx, ["Rain"])
        var o = FilmingOptions()
        FilmingOptions.apply(d.design, to: &o, hasStoryboard: false)
        XCTAssertEqual(o.move, .handheld)
    }

    // MARK: Designed sounds and particles are real

    func testCustomSFXSynthesisesAudio() throws {
        let c = CustomSFX(name: "Energy charge", source: "both", startHz: 120, endHz: 2200, seconds: 1.5, attack: 0.5, decay: 0.4, tremoloHz: 12, grit: 0.3, echo: 0.3)
        let s = SoundEffects.samples(custom: c, seed: 3)
        XCTAssertEqual(s.count, Int(1.5 * SoundEffects.sampleRate))
        let peak = s.map { abs($0) }.max() ?? 0
        XCTAssertEqual(peak, 0.708, accuracy: 0.01)
        XCTAssertEqual(s, SoundEffects.samples(custom: c, seed: 3), "Deterministic")
        let wild = CustomSFX(name: "", source: "laser??", startHz: -5, endHz: .infinity, seconds: 99).clamped()
        XCTAssertEqual(wild.source, "noise"); XCTAssertEqual(wild.seconds, 6); XCTAssertEqual(wild.startHz, 30)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        try SoundEffects.render(custom: c, to: url)
        XCTAssertGreaterThan((try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0, 1000)
    }

    func testCustomVFXDrawsParticles() {
        let v = CustomVFX(name: "Fireflies", shape: "glow", count: 60, r: 0.9, g: 1, b: 0.4, size: 4, speed: 0.1, direction: "swirl", glow: 0.8, twinkle: 0, opacity: 1)
        let layer = VFXLibrary.customLayer([v], t: 1.2, size: CGSize(width: 320, height: 180), seed: 9)
        XCTAssertNotNil(layer)
        let ci = CIContext()
        let cg = ci.createCGImage(layer!, from: CGRect(x: 0, y: 0, width: 320, height: 180))!
        let data = cg.dataProvider!.data! as Data
        XCTAssertTrue(data.contains { $0 > 40 }, "Particles are drawn")
        XCTAssertEqual(CustomVFX(count: 99_999, r: 255, g: 128, b: 0).clamped().count, 400)
        XCTAssertEqual(CustomVFX(r: 255, g: 128, b: 0).clamped().g, 128.0 / 255, accuracy: 0.001)
    }

    // MARK: Storyboards from @characters

    func testStoryboardPromptsUseCharactersAndTheirActorsLook() {
        let (p, _, _, b) = makeShotProduction()
        let a = DigitalActor(fullName: "Rae Lin"); a.hair = "short black hair"; a.appearance = "freckles"; a.playingAgeLow = 24; a.playingAgeHigh = 28
        ctx.insert(a)
        p.characters.first?.actor = a
        p.characters.first?.appearanceNeeds = "yellow raincoat"
        p.visualStyle = "teal night grade"
        XCTAssertEqual(StoryboardArtist.atPrompt(for: b), "@Maya · Maya runs through the rain")
        let prompt = StoryboardArtist.imagePrompt(for: b, production: p)
        XCTAssertTrue(prompt.contains("short black hair"))
        XCTAssertTrue(prompt.contains("yellow raincoat"))
        XCTAssertTrue(prompt.contains("teal night grade"))
        XCTAssertFalse(prompt.contains("Rae Lin"), "Storyboards never use the actor's name")
    }

    // MARK: Autopilot

    func testAutopilotCreatesProductionFromPlanAndRedoResets() {
        let ap = ProductionAutopilot.shared
        let p = ap.createProduction(planText: plan, fileName: "plan.docx", book: nil, rightsConfirmed: false, context: ctx)
        XCTAssertEqual(p.autopilotStage, AutopilotStage.development.rawValue)
        XCTAssertEqual(p.developmentPlan, plan)
        XCTAssertTrue(p.autopilotLog.contains("plan.docx"))
        XCTAssertEqual(AutopilotStage.allCases.compactMap(\.approval).count, 5, "The director approves brief, screenplay, cast, storyboards/effects and the final cut")
        p.autopilotStage = AutopilotStage.casting.rawValue
        p.autopilotAwaitingApproval = true
        let actor = DigitalActor(fullName: "X"); ctx.insert(actor)
        let c = StoryCharacter(name: "JACK", role: .lead); ctx.insert(c); c.production = p; c.actor = actor
        ap.redo(p, notes: "", context: ctx)
        ap.cancel()
        XCTAssertNil(c.actor, "Redo of casting releases the cast")
        XCTAssertFalse(p.autopilotAwaitingApproval)
    }

    func testRestrictedAdaptationsAreNeverPublished() {
        let ap = ProductionAutopilot.shared
        let book = SourceBook(title: "Someone Else's Novel", fileName: "b.epub", format: "EPUB"); ctx.insert(book)
        let p = ap.createProduction(planText: plan, fileName: nil, book: book, rightsConfirmed: false, context: ctx)
        XCTAssertTrue(p.rightsStatus.isRestricted)
        p.autopilotStage = AutopilotStage.filming.rawValue
        p.autopilotAwaitingApproval = true
        ap.approve(p, context: ctx)
        XCTAssertEqual(p.autopilotStage, AutopilotStage.released.rawValue)
        XCTAssertNotEqual(p.productionStatus, .released, "Unrecorded rights → kept private")
    }

    // MARK: Language model plumbing

    func testModelOutputIsCleaned() {
        XCTAssertEqual(LlamaRuntime.clean("<think>plan</think>\nINT. POOL - DAY<|im_end|>"), "INT. POOL - DAY")
    }

    func testRouterReportsEngineHonestly() {
        let e = LanguageEngineRouter.best()
        if LlamaEngine.isAvailable { XCTAssertTrue(e is LlamaEngine) }
        else if !AppleOnDeviceEngine.availability().available { XCTAssertFalse(e.isGenerative, "Without a model the rule-based engine is used and labelled") }
    }
}
