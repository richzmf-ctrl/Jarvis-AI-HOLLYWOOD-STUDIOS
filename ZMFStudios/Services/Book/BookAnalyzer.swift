import Foundation
import NaturalLanguage

/// Builds the persistent book database: chapters → summaries → part summaries → book summary,
/// plus characters, relationships (co-occurrence), locations, themes, timeline and dialogue references.
/// Uses Apple's on-device NaturalLanguage framework for entity extraction and the local LLM (when available)
/// for abstractive summaries. Never sends the whole book to a model.
enum BookAnalyzer {
    struct ChapterFacts {
        var people: [String: Int]
        var places: [String: Int]
        var quotes: [String]
        var keyEvent: String
    }

    static func entities(in text: String) -> ChapterFacts {
        var people: [String: Int] = [:]
        var places: [String: Int] = [:]
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        let opts: NLTagger.Options = [.omitPunctuation, .omitWhitespace, .joinNames]
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType, options: opts) { tag, range in
            let token = String(text[range]).trimmingCharacters(in: .punctuationCharacters)
            guard token.count > 1 else { return true }
            if tag == .personalName { people[token, default: 0] += 1 }
            if tag == .placeName { places[token, default: 0] += 1 }
            return true
        }
        if people.isEmpty && places.isEmpty { people = properNounFallback(text) }
        let quotes = TextUtils.matches("[\"“]([^\"”]{12,220})[\"”]", in: text).map { $0[1] }
        let event = TextUtils.extractiveSummary(text, maxSentences: 1)
        return ChapterFacts(people: people, places: places, quotes: Array(quotes.prefix(6)), keyEvent: event)
    }

    /// Used when the NaturalLanguage name tagger has no model (e.g. some simulators): repeated capitalised
    /// words that are not sentence-initial and not common words are treated as character names.
    static func properNounFallback(_ text: String) -> [String: Int] {
        var counts: [String: Int] = [:]
        for sentence in TextUtils.sentences(text) {
            let words = sentence.split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init)
            for (i, w) in words.enumerated() where i > 0 {
                guard let first = w.first, first.isUppercase, w.count > 2, w != w.uppercased() else { continue }
                if TextUtils.stopwords.contains(w.lowercased()) { continue }
                counts[w, default: 0] += 1
            }
            if let w = words.first, w.count > 2, w.first?.isUppercase == true, !TextUtils.stopwords.contains(w.lowercased()), counts[w] != nil {
                counts[w, default: 0] += 1
            }
        }
        return counts.filter { $0.value >= 2 }
    }

    static let themeLexicon: [String: [String]] = [
        "Love & Romance": ["love", "kiss", "heart", "romance", "desire"],
        "Competition & Ambition": ["race", "win", "compete", "champion", "medal", "trial", "rival"],
        "Family": ["mother", "father", "sister", "brother", "family", "mom", "dad"],
        "Friendship & Loyalty": ["friend", "loyal", "trust", "teammate"],
        "Grief & Loss": ["death", "funeral", "grief", "loss", "mourn"],
        "Identity & Self-Acceptance": ["myself", "who i am", "hide", "secret", "truth", "accept"],
        "Betrayal": ["betray", "lie", "lied", "cheat"],
        "Redemption": ["forgive", "sorry", "second chance", "redeem"],
        "Pressure & Expectation": ["pressure", "expect", "coach", "scholarship", "failure"],
        "Holiday & Season": ["christmas", "snow", "holiday", "winter", "summer"],
    ]

    static func themes(in text: String) -> [String] {
        let lower = text.lowercased()
        let scored = themeLexicon.map { (theme, words) -> (String, Int) in
            (theme, words.reduce(0) { $0 + lower.components(separatedBy: $1).count - 1 })
        }
        return scored.filter { $0.1 >= 3 }.sorted { $0.1 > $1.1 }.prefix(5).map(\.0)
    }

    /// Analyses every chapter. `summarize` is called with chunks that fit the engine's context budget.
    @MainActor static func analyze(chapters: [Chapter], engine: any LanguageEngine, maxTokens: Int,
                        progress: @escaping (Double, String) -> Void) async -> BookAnalysis {
        var analysis = BookAnalysis()
        analysis.engine = engine.isGenerative ? engine.name : "Extractive (NaturalLanguage) — no generative model"
        var characterCounts: [String: Int] = [:]
        var firstSeen: [String: Int] = [:]
        var co: [String: [String: Int]] = [:]
        var placeCounts: [String: Int] = [:]
        var fullTextForThemes = ""

        for (i, chapter) in chapters.enumerated() {
            progress(Double(i) / Double(max(1, chapters.count)), "Analysing \(chapter.title)")
            let facts = entities(in: chapter.text)
            let topPeople = facts.people.sorted { $0.value > $1.value }.prefix(8).map(\.key)
            chapter.characterMentions = topPeople
            chapter.locations = facts.places.sorted { $0.value > $1.value }.prefix(5).map(\.key)
            for (p, c) in facts.people {
                characterCounts[p, default: 0] += c
                if firstSeen[p] == nil { firstSeen[p] = chapter.index }
            }
            for a in topPeople { for b in topPeople where a != b { co[a, default: [:]][b, default: 0] += 1 } }
            for (p, c) in facts.places { placeCounts[p, default: 0] += c }
            analysis.timeline.append(.init(chapter: chapter.index, text: facts.keyEvent))
            for q in facts.quotes.prefix(2) { analysis.dialogueSamples.append(.init(chapter: chapter.index, text: q)) }
            fullTextForThemes += String(chapter.text.prefix(20_000)) + "\n"

            // Level 1: chapter summary (hierarchical; chunked to the model's budget).
            chapter.summary = await summarize(chapter.text, title: chapter.title, engine: engine, maxTokens: maxTokens)
            chapter.summaryEngine = engine.isGenerative ? engine.name : "Extractive"
        }

        // Level 2: part summaries over groups of chapter summaries.
        let groups = stride(from: 0, to: chapters.count, by: 8).map { Array(chapters[$0..<min($0 + 8, chapters.count)]) }
        for (gi, group) in groups.enumerated() {
            progress(0.9, "Summarising part \(gi + 1) of \(groups.count)")
            let joined = group.map { "\($0.title): \($0.summary)" }.joined(separator: "\n")
            analysis.partSummaries.append(await summarize(joined, title: "Part \(gi + 1)", engine: engine, maxTokens: maxTokens))
        }
        // Level 3: whole-book summary from part summaries.
        analysis.bookSummary = await summarize(analysis.partSummaries.joined(separator: "\n"), title: "Book", engine: engine, maxTokens: maxTokens)

        let minMentions = max(3, chapters.count / 4)
        analysis.characters = characterCounts.filter { $0.value >= minMentions }.sorted { $0.value > $1.value }.prefix(30).map { name, count in
            let partners = (co[name] ?? [:]).sorted { $0.value > $1.value }.prefix(4).map(\.key)
            return .init(name: name, mentions: count, firstChapter: firstSeen[name] ?? 0, coOccurs: Array(partners))
        }
        analysis.locations = placeCounts.sorted { $0.value > $1.value }.prefix(20).map(\.key)
        analysis.themes = themes(in: fullTextForThemes)
        progress(1, "Analysis complete")
        return analysis
    }

    static func summarize(_ text: String, title: String, engine: any LanguageEngine, maxTokens: Int) async -> String {
        guard engine.isGenerative else { return TextUtils.extractiveSummary(text, maxSentences: 4) }
        let chunks = TextUtils.chunk(text, limit: engine.promptBudgetCharacters)
        var partials: [String] = []
        for chunk in chunks {
            let s = try? await engine.generate(
                system: "You are a precise story analyst. Summarise only what the text says. Never invent events. Keep names exactly as written.",
                prompt: "Summarise this excerpt of \(title) in 3–5 sentences, naming who does what, where.\n\n\(chunk)",
                maxTokens: min(300, maxTokens), temperature: 0.2)
            partials.append(s ?? TextUtils.extractiveSummary(chunk, maxSentences: 3))
        }
        if partials.count == 1 { return partials[0] }
        let merged = partials.joined(separator: "\n")
        if merged.count < engine.promptBudgetCharacters, let s = try? await engine.generate(
            system: "You merge partial summaries into one faithful summary. Do not add events.",
            prompt: "Merge these consecutive summaries of \(title) into one 4–6 sentence summary:\n\n\(merged)",
            maxTokens: min(350, maxTokens), temperature: 0.2) {
            return s
        }
        return TextUtils.extractiveSummary(merged, maxSentences: 5)
    }
}
