import Foundation

/// Rule-based drafting used when no local language model is available.
/// Output is explicitly a structural draft built from the user's premise and source text — not AI-written prose.
enum TemplateWriter {
    static let beats = [
        ("Opening Image", "We meet %@ in their ordinary world, already wanting something."),
        ("Theme Stated", "Someone tells %@ what this story is really about; they brush it off."),
        ("Setup", "Friends, rivals and stakes around %@ are established."),
        ("Catalyst", "An event disrupts everything for %@."),
        ("Debate", "%@ hesitates — the cost of change is high."),
        ("Break into Two", "%@ commits to the new path."),
        ("B Story", "A relationship that will teach %@ the theme deepens."),
        ("Fun and Games", "The promise of the premise plays out for %@."),
        ("Midpoint", "A false victory or false defeat raises the stakes for %@."),
        ("Bad Guys Close In", "Pressure mounts and %@'s flaws surface."),
        ("All Is Lost", "%@ loses what mattered most."),
        ("Dark Night of the Soul", "%@ confronts the truth about themselves."),
        ("Break into Three", "With new understanding, %@ forms a plan."),
        ("Finale", "%@ proves the change in the decisive moment."),
        ("Final Image", "A mirror of the opening shows how %@ has changed."),
    ]

    static func leads(_ p: Production) -> [String] {
        let l = p.characters.sorted { $0.role == .lead && $1.role != .lead }.map { $0.name.uppercased() }
        return l.isEmpty ? ["THE LEAD"] : l
    }

    static func outline(production p: Production) -> String {
        let lead = leads(p).first ?? "THE LEAD"
        var out = "NARRATIVE OUTLINE — \(p.title)\n[Structural draft by the rule-based engine. Review and rewrite.]\n"
        if !p.storyPrompt.isEmpty { out += "Premise: \(p.storyPrompt)\n" }
        if let a = p.sourceBook?.analysis, !a.bookSummary.isEmpty { out += "Source: \(a.bookSummary)\n" }
        for (i, b) in beats.enumerated() { out += "\(i + 1). \(b.0): " + String(format: b.1, lead.capitalized) + "\n" }
        return out
    }

    static func actStructure(production p: Production) -> String {
        if p.productionFormat == .series {
            return "TEASER — hook (beats 1–2)\nACT ONE — setup & catalyst (3–5)\nACT TWO — complications (6–9)\nACT THREE — crisis (10–12)\nACT FOUR — climax & cliffhanger (13–15)"
        }
        return "ACT ONE — beats 1–6 (25%)\nACT TWO — beats 7–12, midpoint at beat 9 (50%)\nACT THREE — beats 13–15 (25%)"
    }

    static func episodeSynopsis(production p: Production, number n: Int, of count: Int) -> String {
        let lead = (leads(p).first ?? "the lead").capitalized
        let idx = min(beats.count - 1, (n - 1) * beats.count / max(1, count))
        return "\(beats[idx].0): " + String(format: beats[idx].1, lead) + (n == count ? " Season finale." : "")
    }

    static func locations(for p: Production) -> [String] {
        if let locs = p.sourceBook?.analysis?.locations, locs.count >= 3 { return locs.map { $0.uppercased() } }
        let g = (p.genres.joined(separator: " ") + " " + p.storyPrompt + " " + p.title).lowercased()
        if g.contains("swim") || g.contains("sport") || g.contains("synchronised") {
            return ["AQUATIC CENTRE - POOL DECK", "AQUATIC CENTRE - LOCKER ROOM", "COLLEGE CAMPUS - QUAD", "DORM ROOM", "AQUATIC CENTRE - STARTING BLOCKS", "COFFEE SHOP", "AQUATIC CENTRE - UNDERWATER", "COACH'S OFFICE"]
        }
        if g.contains("christmas") || g.contains("holiday") { return ["CHRISTMAS MARKET", "FAMILY HOME - LIVING ROOM", "SNOWY MAIN STREET", "COFFEE SHOP", "TRAIN STATION"] }
        return ["APARTMENT - LIVING ROOM", "CITY STREET", "RESTAURANT", "OFFICE", "ROOFTOP", "CAR"]
    }

    static func sceneList(production p: Production, episode: Episode, count: Int, startingAt start: Int) -> [PlannedScene] {
        let locs = locations(for: p)
        let cast = leads(p)
        let chapters = p.sourceBook?.sortedChapters ?? []
        var out: [PlannedScene] = []
        guard start < count else { return out }
        for k in start..<count {
            let progress = Double(k) / Double(max(1, count))
            let beat = beats[min(beats.count - 1, Int(progress * Double(beats.count)))]
            let loc = locs[k % locs.count]
            let ie = (loc.contains("STREET") || loc.contains("QUAD") || loc.contains("MARKET") || loc.contains("ROOFTOP")) ? "EXT." : "INT."
            let time = ["DAY", "DAY", "EVENING", "NIGHT", "MORNING"][k % 5]
            var summary = String(format: beat.1, (cast.first ?? "the lead").capitalized)
            var chars = Array(cast.prefix(k % 3 == 0 ? 1 : 2))
            if !chapters.isEmpty {
                let epCount = max(1, p.episodes.count)
                let base = Double(episode.number - 1) / Double(epCount)
                let ci = min(chapters.count - 1, Int((base + progress / Double(epCount)) * Double(chapters.count)))
                let ch = chapters[ci]
                summary = TextUtils.extractiveSummary(ch.text, maxSentences: 1)
                if !ch.characterMentions.isEmpty { chars = Array(ch.characterMentions.prefix(3)).map { $0.uppercased() } }
                summary = String(summary.prefix(220)) + " [src: \(ch.title)]"
            }
            out.append(PlannedScene(heading: "\(ie) \(loc) - \(time)", summary: summary, chars: chars))
        }
        return out
    }

    static func sceneScreenplay(scene: SceneItem, production p: Production) -> String {
        var elements: [ScriptElement] = [.heading(scene.heading)]
        let src = scene.summary.components(separatedBy: " [src: ").first ?? scene.summary
        if let chapterTitle = TextUtils.matches("\\[src: (.+)\\]", in: scene.summary).first?[1],
           let ch = p.sourceBook?.sortedChapters.first(where: { $0.title == chapterTitle }) {
            // Faithful draft: action from the source, dialogue lifted from the source's own quotes.
            elements.append(.action(TextUtils.extractiveSummary(ch.text, maxSentences: 3)))
            let paragraphs = ch.text.components(separatedBy: "\n").filter { $0.contains("\"") || $0.contains("“") }
            for para in paragraphs.prefix(8) {
                guard let quote = TextUtils.matches("[\"“]([^\"”]{4,240})[\"”]", in: para).first?[1] else { continue }
                let speaker = ch.characterMentions.first(where: { para.contains($0) }) ?? scene.characterNames.first ?? "VOICE"
                elements.append(.character(speaker.uppercased()))
                elements.append(.dialogue(quote))
            }
        } else {
            elements.append(.action(src))
            for (i, name) in scene.characterNames.prefix(2).enumerated() {
                elements.append(.character(name))
                elements.append(.parenthetical(i == 0 ? "(beat)" : "(quietly)"))
                elements.append(.dialogue("[DIALOGUE — writer pass needed: \(name.capitalized) reacts to: \(src.prefix(80))]"))
            }
        }
        return FountainWriter.render(elements)
    }
}
