import Foundation

public struct ScreenplayBrief: Codable, Sendable {
    public var title: String
    public var logline: String
    public var genre: String
    public var length: ScreenplayLength
    public var characters: [String]      // "NAME — description"
    public var studioID: String?
    public var universeID: String?
    public var storyYear: Double?
    public var notes: String
    public init(title: String, logline: String, genre: String, length: ScreenplayLength, characters: [String], studioID: String? = nil,
                universeID: String? = nil, storyYear: Double? = nil, notes: String = "") {
        self.title = title; self.logline = logline; self.genre = genre; self.length = length; self.characters = characters
        self.studioID = studioID; self.universeID = universeID; self.storyYear = storyYear; self.notes = notes
    }
}

/// Writes a feature screenplay chapter by chapter with a local model. Each chapter is written from the outline plus
/// retrieved memory (earlier scene summaries, character facts, decisions), summarised back into memory, checkpointed,
/// and the assembled script is validated. If the validator reports a short runtime, extra chapters are requested
/// (bounded); the result is never padded with repeated text.
public final class FeatureScreenplayGenerator {
    public static let jobKind = "screenplay.feature"
    let store: ProjectStore
    let memory: ProductionMemory
    let model: LocalLanguageModel
    public var maxExtensionRounds = 3

    public init(store: ProjectStore, model: LocalLanguageModel) { self.store = store; memory = ProductionMemory(store: store); self.model = model }

    static let system = """
    You are a professional screenwriter. Write in Fountain format: scene headings (INT./EXT. LOCATION - DAY), action paragraphs, \
    CHARACTER cues in capitals, dialogue below cues. Never write placeholders, summaries or notes instead of scenes. \
    Write only original material; do not reproduce copyrighted scripts.
    """

    public func chapterPlan(_ brief: ScreenplayBrief) -> [(act: Int, title: String, pages: Int)] {
        let target = Double(brief.length.minutes.lowerBound + brief.length.minutes.upperBound) / 2
        let split: [(Int, String, Double)] = [
            (1, "Opening image and world", 0.08), (1, "Inciting incident", 0.09), (1, "Debate and the decision", 0.09),
            (2, "New world, first trials", 0.10), (2, "Fun and games / allies and rivals", 0.10), (2, "Midpoint reversal", 0.09),
            (2, "Pressure rises", 0.09), (2, "All is lost", 0.08), (2, "Dark night", 0.06),
            (3, "Breakthrough and plan", 0.07), (3, "Climax", 0.10), (3, "Resolution and final image", 0.05)]
        return split.map { ($0.0, $0.1, max(3, Int((target * $0.2).rounded()))) }
    }

    func prompt(brief: ScreenplayBrief, chapter: Int, plan: [(act: Int, title: String, pages: Int)], outline: String, recalled: [MemoryItem], lastScene: String) -> String {
        let c = plan[chapter]
        var p = "TITLE: \(brief.title)\nGENRE: \(brief.genre)\nLOGLINE: \(brief.logline)\nCHARACTERS:\n" + brief.characters.map { "- \($0)" }.joined(separator: "\n")
        if !brief.notes.isEmpty { p += "\nOWNER NOTES: \(brief.notes)" }
        p += "\n\nOUTLINE:\n\(outline)\n\nSTORY SO FAR (retrieved memory):\n" + recalled.map { "- \($0.text)" }.joined(separator: "\n")
        if !lastScene.isEmpty { p += "\n\nEND OF PREVIOUS CHAPTER:\n\(lastScene.suffix(1200))" }
        p += "\n\nWrite chapter \(chapter + 1) of \(plan.count): ACT \(c.act), \"\(c.title)\". About \(c.pages) screenplay pages, several complete scenes with dialogue."
        if chapter == plan.count - 1 { p += " End the screenplay with FADE OUT. and THE END." }
        return p
    }

    /// Job steps: outline → chapter 1…N → assemble/validate (→ extension chapters if short) → save.
    public func steps(projectID: String, brief: ScreenplayBrief) -> [JobStep] {
        let plan = chapterPlan(brief)
        var steps: [JobStep] = [JobStep("Outline") { [self] ctx in
            let outline = try runBlocking { [model] in
                try await model.complete(system: Self.system, prompt: "Write a numbered 12-chapter outline (three acts) for: \(brief.title). \(brief.logline). Characters: \(brief.characters.joined(separator: "; ")).", maxTokens: 1200)
            }
            ctx.checkpoint["outline"] = outline
            try memory.remember("Outline: " + outline, kind: .decision, projectID: projectID, tags: ["outline"])
            for ch in brief.characters { try memory.remember(ch, kind: .character, projectID: projectID) }
            return .done
        }]
        for i in plan.indices {
            steps.append(JobStep("Chapter \(i + 1): \(plan[i].title)") { [self] ctx in
                let recalled = try memory.recall(plan[i].title + " " + brief.logline, projectID: projectID, limit: 10, kinds: [.sceneSummary, .character, .decision, .universe])
                let text = try runBlocking { [model, self] in
                    try await model.complete(system: Self.system, prompt: self.prompt(brief: brief, chapter: i, plan: plan, outline: ctx.checkpoint["outline"] ?? "",
                                                                                         recalled: recalled, lastScene: ctx.checkpoint["chapter\(i - 1)"] ?? ""), maxTokens: 6000)
                }
                ctx.checkpoint["chapter\(i)"] = "\n# ACT \(["ONE", "TWO", "THREE"][plan[i].act - 1]) — \(plan[i].title)\n\n" + text
                for scene in Self.splitScenes(text) {
                    try memory.remember(ProductionMemory.summarise(scene: scene), kind: .sceneSummary, projectID: projectID, tags: ["chapter\(i + 1)"])
                }
                return .done
            })
        }
        steps.append(JobStep("Assemble, validate and extend") { [self] ctx in
            var body = plan.indices.compactMap { ctx.checkpoint["chapter\($0)"] }.joined(separator: "\n\n")
            var v = ScreenplayValidator.validate(Self.titlePage(brief) + body, length: brief.length)
            var round = 0
            while v.issues.contains(where: { $0.check == "Runtime" && v.effectivePages < Double(brief.length.minutes.lowerBound) }) && round < maxExtensionRounds {
                round += 1
                let missing = Int(Double(brief.length.minutes.lowerBound) - v.effectivePages) + 3
                let recalled = try memory.recall(brief.logline, projectID: projectID, limit: 12, kinds: [.sceneSummary])
                let extra = try runBlocking { [model] in
                    try await model.complete(system: Self.system, prompt: "The screenplay \"\(brief.title)\" is \(missing) pages short. Story so far:\n" + recalled.map { "- \($0.text)" }.joined(separator: "\n")
                                             + "\nWrite \(missing) pages of NEW second-act scenes (new events, not repeats) that deepen the leads' relationship.", maxTokens: 6000)
                }
                // Insert extension before Act Three.
                if let r = body.range(of: "\n# ACT THREE") { body.insert(contentsOf: "\n" + extra + "\n", at: r.lowerBound) } else { body += "\n" + extra }
                v = ScreenplayValidator.validate(Self.titlePage(brief) + body, length: brief.length)
            }
            let full = Self.titlePage(brief) + Self.numberScenes(body)
            v = ScreenplayValidator.validate(full, length: brief.length)
            var doc = ProductionDocument(projectID: projectID, docType: "screenplay", title: brief.title, body: full, generatedBy: "jarvis-llm:\(model.identifier)")
            if let old = try store.all(ProductionDocument.self, projectID: projectID).first(where: { $0.docType == "screenplay" && $0.title == brief.title }) { doc.id = old.id; doc.version = old.version + 1 }
            try store.save(doc)
            try store.save(ProductionDocument(projectID: projectID, docType: "screenplay-validation", title: "\(brief.title) — validation", body: v.report, generatedBy: "jarvis-rules"))
            ctx.checkpoint["documentID"] = doc.id
            ctx.checkpoint["validation"] = v.passed ? "PASS" : "FAIL"
            ctx.log(v.report)
            return v.passed ? .done : .needsUser("Validation failed — review the report: " + v.issues.map(\.detail).prefix(3).joined(separator: "; "))
        })
        return steps
    }

    public static func titlePage(_ b: ScreenplayBrief) -> String { "Title: \(b.title)\nCredit: Written by\nAuthor: ZMF Hollywood Studios with J.A.R.V.I.S.\nDraft date: \(ISO8601DateFormatter().string(from: Date()).prefix(10))\n\n" }

    static func splitScenes(_ text: String) -> [String] {
        var out: [String] = [], cur = ""
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let t = line.trimmingCharacters(in: .whitespaces).uppercased()
            if t.hasPrefix("INT.") || t.hasPrefix("EXT.") || t.hasPrefix("INT/EXT") { if !cur.isEmpty { out.append(cur) }; cur = "" }
            cur += line + "\n"
        }
        if !cur.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(cur) }
        return out
    }

    /// Adds sequential Fountain scene numbers (#n#) to every heading.
    public static func numberScenes(_ text: String) -> String {
        var n = 0
        return text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            let t = line.trimmingCharacters(in: .whitespaces)
            let u = t.uppercased()
            guard u.hasPrefix("INT.") || u.hasPrefix("EXT.") || u.hasPrefix("INT/EXT") || u.hasPrefix("I/E") else { return String(line) }
            n += 1
            let stripped = t.replacingOccurrences(of: #"\s*#[^#]*#\s*$"#, with: "", options: .regularExpression)
            return "\(stripped) #\(n)#"
        }.joined(separator: "\n")
    }
}

/// Screenplay exports: Fountain, plain text (industry layout), JSON and PDF (US Letter, Courier 12, standard margins).
public enum ScreenplayExporter {
    public static func fountain(_ text: String) -> Data { Data(text.utf8) }

    /// Formatted lines: (indent in chars from left margin, text, isNewPage).
    static func layout(_ sp: Screenplay) -> [[String]] {
        var pages: [[String]] = [], page: [String] = []
        func add(_ lines: [String]) {
            if page.count + lines.count > 54 { pages.append(page); page = [] }
            page += lines
        }
        func wrap(_ s: String, _ width: Int, _ indent: Int) -> [String] {
            var out: [String] = []
            for para in s.split(separator: "\n", omittingEmptySubsequences: false) {
                var line = ""
                for w in para.split(separator: " ") {
                    if line.count + w.count + 1 > width { out.append(String(repeating: " ", count: indent) + line); line = "" }
                    line += (line.isEmpty ? "" : " ") + w
                }
                out.append(String(repeating: " ", count: indent) + line)
            }
            return out
        }
        // Title page
        let t = sp.titlePage
        var title: [String] = Array(repeating: "", count: 18)
        title += [String(repeating: " ", count: max(0, (60 - (t["title"] ?? "").count) / 2)) + (t["title"] ?? "UNTITLED").uppercased(), ""]
        for k in ["credit", "author"] { if let v = t[k] { title.append(String(repeating: " ", count: max(0, (60 - v.count) / 2)) + v) } }
        if let d = t["draft date"] { title += Array(repeating: "", count: 20) + [d] }
        pages.append(title)
        for el in sp.elements {
            switch el {
            case .sceneHeading(let h, let n): add([""] + wrap((n.map { "\($0)  " } ?? "") + h.uppercased(), 60, 0))
            case .action(let a): add([""] + wrap(a, 60, 0))
            case .character(let n, let ext, _): add([""] + [String(repeating: " ", count: 22) + n.uppercased() + (ext.isEmpty ? "" : " (\(ext.joined(separator: ") (")))")])
            case .parenthetical(let p): add(wrap(p, 25, 16))
            case .dialogue(let d): add(wrap(d, 35, 10))
            case .transition(let tr): add(["", String(repeating: " ", count: max(0, 60 - tr.count)) + tr.uppercased()])
            case .centered(let c): add(["", String(repeating: " ", count: max(0, (60 - c.count) / 2)) + c])
            case .lyric(let l): add(wrap(l, 35, 10))
            case .pageBreak: pages.append(page); page = []
            default: break
            }
        }
        if !page.isEmpty { pages.append(page) }
        return pages
    }

    public static func plainText(_ text: String) -> Data {
        let pages = layout(FountainParser.parse(text))
        return Data(pages.enumerated().map { i, p in (i > 0 ? String(repeating: " ", count: 56) + "\(i + 1).\n\n" : "") + p.joined(separator: "\n") }.joined(separator: "\n\u{0C}\n").utf8)
    }

    public static func json(_ text: String) throws -> Data {
        let sp = FountainParser.parse(text)
        struct Scene: Codable { var number: Int; var heading: String; var elements: [[String: String]] }
        var scenes: [Scene] = [], cur: Scene? = nil
        for el in sp.elements {
            let pair: [String: String]
            switch el {
            case .sceneHeading(let h, _): if let c = cur { scenes.append(c) }; cur = Scene(number: scenes.count + 1, heading: h, elements: []); continue
            case .action(let a): pair = ["type": "action", "text": a]
            case .character(let n, _, _): pair = ["type": "character", "text": n]
            case .dialogue(let d): pair = ["type": "dialogue", "text": d]
            case .parenthetical(let p): pair = ["type": "parenthetical", "text": p]
            case .transition(let t): pair = ["type": "transition", "text": t]
            default: continue
            }
            cur?.elements.append(pair)
        }
        if let c = cur { scenes.append(c) }
        struct Doc: Codable { var titlePage: [String: String]; var scenes: [Scene] }
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(Doc(titlePage: sp.titlePage, scenes: scenes))
    }

    /// Minimal, valid PDF 1.4 using the built-in Courier font (no embedding needed).
    public static func pdf(_ text: String) -> Data {
        let pages = layout(FountainParser.parse(text))
        func esc(_ s: String) -> String {
            var o = ""
            for ch in s.unicodeScalars {
                switch ch {
                case "(", ")", "\\": o += "\\" + String(ch)
                case _ where ch.value < 128: o.unicodeScalars.append(ch)
                case "\u{2014}": o += "--"; case "\u{2013}": o += "-"; case "\u{2019}", "\u{2018}": o += "'"; case "\u{201C}", "\u{201D}": o += "\""
                case "\u{2026}": o += "..."
                default: o += "?"
                }
            }
            return o
        }
        var objects: [String] = []
        objects.append("<< /Type /Catalog /Pages 2 0 R >>")
        objects.append("") // pages placeholder
        objects.append("<< /Type /Font /Subtype /Type1 /BaseFont /Courier /Encoding /WinAnsiEncoding >>")
        var kids: [Int] = []
        for (i, p) in pages.enumerated() {
            var s = "BT /F1 12 Tf 12 TL 108 720 Td\n"
            if i > 0 { s += "ET BT /F1 12 Tf 504 750 Td (\(i + 1).) Tj ET BT /F1 12 Tf 12 TL 108 720 Td\n" }
            for line in p { s += "(\(esc(line))) Tj T*\n" }
            s += "ET"
            objects.append("<< /Length \(s.utf8.count) >>\nstream\n\(s)\nendstream")
            let contentID = objects.count
            objects.append("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 3 0 R >> >> /Contents \(contentID) 0 R >>")
            kids.append(objects.count)
        }
        objects[1] = "<< /Type /Pages /Kids [\(kids.map { "\($0) 0 R" }.joined(separator: " "))] /Count \(kids.count) >>"
        var out = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (i, o) in objects.enumerated() { offsets.append(out.utf8.count); out += "\(i + 1) 0 obj\n\(o)\nendobj\n" }
        let xref = out.utf8.count
        out += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n" + offsets.map { String(format: "%010d 00000 n \n", $0) }.joined()
        out += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        return Data(out.utf8)
    }
}
