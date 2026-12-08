import Foundation

/// Minimal but correct Fountain screenplay model, parser and writer.
enum ScriptElement: Equatable {
    case heading(String)
    case action(String)
    case character(String)
    case parenthetical(String)
    case dialogue(String)
    case transition(String)
}

struct FountainScene {
    var heading: String
    var elements: [ScriptElement]
    var rawText: String
}

struct FountainDocument {
    var titlePage: [String: String] = [:]
    var scenes: [FountainScene] = []
}

enum FountainParser {
    static let headingPrefixes = ["INT.", "EXT.", "INT/EXT", "INT./EXT.", "EXT./INT.", "I/E", "EST."]

    static func isHeading(_ line: String) -> Bool {
        let up = line.trimmingCharacters(in: .whitespaces).uppercased()
        if up.hasPrefix(".") && !up.hasPrefix("..") { return true }
        return headingPrefixes.contains { up.hasPrefix($0 + " ") || up.hasPrefix($0) && up.count > $0.count + 1 }
    }

    static func isTransition(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix(">") && !t.hasSuffix("<") { return true }
        return t == t.uppercased() && t.hasSuffix("TO:") && t.count < 30
    }

    static func isCharacterCue(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("@") { return true }
        guard !t.isEmpty, t.count < 40, t.rangeOfCharacter(from: .letters) != nil else { return false }
        let base = t.components(separatedBy: "(").first ?? t
        return base == base.uppercased() && !isHeading(t) && !isTransition(t)
    }

    static func parse(_ text: String) -> FountainDocument {
        var doc = FountainDocument()
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")

        // Title page: key: value lines before the first blank line.
        if let first = lines.first, first.contains(":"), !isHeading(first) {
            var i = 0
            while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                let parts = lines[i].split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if parts.count == 2 { doc.titlePage[parts[0].lowercased()] = parts[1] }
                i += 1
            }
            lines = Array(lines.dropFirst(i))
        }

        var current: FountainScene? = nil
        var rawLines: [String] = []
        var preamble: [ScriptElement] = []
        var i = 0
        func append(_ e: ScriptElement) {
            if current != nil { current!.elements.append(e) } else { preamble.append(e) }
        }
        func closeScene() {
            if var c = current {
                c.rawText = rawLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                doc.scenes.append(c)
            }
            rawLines = []
        }

        while i < lines.count {
            let line = lines[i]
            let t = line.trimmingCharacters(in: .whitespaces)
            let prevBlank = i == 0 || lines[i - 1].trimmingCharacters(in: .whitespaces).isEmpty
            if t.isEmpty { rawLines.append(line); i += 1; continue }

            if prevBlank && isHeading(t) {
                closeScene()
                let h = t.hasPrefix(".") ? String(t.dropFirst()) : t
                current = FountainScene(heading: h.uppercased(), elements: [.heading(h.uppercased())], rawText: "")
                rawLines.append(line)
                i += 1
                continue
            }
            rawLines.append(line)
            if prevBlank && isTransition(t) {
                append(.transition(t.hasPrefix(">") ? String(t.dropFirst()).trimmingCharacters(in: .whitespaces) : t))
                i += 1
                continue
            }
            let nextNonBlank = i + 1 < lines.count && !lines[i + 1].trimmingCharacters(in: .whitespaces).isEmpty
            if prevBlank && nextNonBlank && isCharacterCue(t) {
                append(.character(t.hasPrefix("@") ? String(t.dropFirst()) : t))
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                    let d = lines[i].trimmingCharacters(in: .whitespaces)
                    rawLines.append(lines[i])
                    if d.hasPrefix("(") && d.hasSuffix(")") { append(.parenthetical(d)) } else { append(.dialogue(d)) }
                    i += 1
                }
                continue
            }
            append(.action(t))
            i += 1
        }
        closeScene()
        if doc.scenes.isEmpty && !preamble.isEmpty {
            doc.scenes.append(FountainScene(heading: "", elements: preamble, rawText: text))
        }
        return doc
    }
}

enum FountainWriter {
    static func titlePage(title: String, credit: String = "Written by", author: String, draftDate: Date = Date()) -> String {
        let df = DateFormatter(); df.dateStyle = .medium
        return "Title: \(title)\nCredit: \(credit)\nAuthor: \(author)\nDraft date: \(df.string(from: draftDate))\n\n"
    }

    static func render(_ elements: [ScriptElement]) -> String {
        var out: [String] = []
        for e in elements {
            switch e {
            case .heading(let h): out.append("\n" + h.uppercased() + "\n")
            case .action(let a): out.append(a + "\n")
            case .character(let c): out.append(c.uppercased())
            case .parenthetical(let p): out.append(p.hasPrefix("(") ? p : "(\(p))")
            case .dialogue(let d): out.append(d + "\n")
            case .transition(let t): out.append("\n> " + t.uppercased() + "\n")
            }
        }
        return out.joined(separator: "\n").replacingOccurrences(of: "\n\n\n", with: "\n\n")
    }
}

/// Estimates screen time from screenplay content rather than trusting a label.
enum RuntimeEstimator {
    static let dialogueWordsPerSecond = 2.5      // ~150 wpm, typical screen dialogue
    static let actionWordsPerSecond = 1.6        // action lines play slower than they read
    static let headingSeconds = 3.0              // establishing / scene transition
    static let transitionSeconds = 1.5
    static let beatSeconds = 1.5

    static func seconds(for elements: [ScriptElement]) -> Double {
        var total = 0.0
        for e in elements {
            switch e {
            case .heading: total += headingSeconds
            case .action(let a): total += Double(TextUtils.wordCount(a)) / actionWordsPerSecond
            case .dialogue(let d): total += Double(TextUtils.wordCount(d)) / dialogueWordsPerSecond
            case .parenthetical(let p):
                let l = p.lowercased()
                if l.contains("beat") || l.contains("pause") || l.contains("silence") { total += beatSeconds }
            case .transition: total += transitionSeconds
            case .character: break
            }
        }
        return total
    }

    static func seconds(forFountain text: String) -> Double {
        FountainParser.parse(text).scenes.reduce(0) { $0 + seconds(for: $1.elements) }
    }

    static func format(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}
