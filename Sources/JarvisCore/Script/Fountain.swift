import Foundation

/// One element of a parsed screenplay.
public enum ScriptElement: Equatable, Sendable {
    case sceneHeading(String, sceneNumber: String?)
    case action(String)
    case character(name: String, extensions: [String], dual: Bool)
    case parenthetical(String)
    case dialogue(String)
    case transition(String)
    case centered(String)
    case section(String, depth: Int)
    case synopsis(String)
    case lyric(String)
    case pageBreak
}

public struct Screenplay: Equatable, Sendable {
    public var titlePage: [String: String]
    public var elements: [ScriptElement]
    public init(titlePage: [String: String] = [:], elements: [ScriptElement] = []) {
        self.titlePage = titlePage; self.elements = elements
    }
    public var sceneCount: Int { elements.filter { if case .sceneHeading = $0 { return true }; return false }.count }
}

/// Parser for the Fountain screenplay format (https://fountain.io/syntax), the
/// plain-text interchange format used by most screenwriting apps.
public enum FountainParser {
    static let headingPrefixes = ["INT./EXT.", "INT/EXT", "I/E.", "I/E", "INT.", "EXT.", "EST.", "INT ", "EXT ", "EST "]

    public static func isSceneHeading(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix(".") && t.count > 1 && !t.hasPrefix("..") { return true }
        let up = t.uppercased()
        return headingPrefixes.contains { up.hasPrefix($0) }
    }

    public static func parse(_ text: String) -> Screenplay {
        var source = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        source = stripBoneyardAndNotes(source)
        var lines = source.components(separatedBy: "\n")
        var titlePage: [String: String] = [:]

        // Title page: leading "Key: value" block terminated by a blank line.
        if let first = lines.first, first.range(of: #"^[A-Za-z][A-Za-z ]*:"#, options: .regularExpression) != nil,
           !isSceneHeading(first) {
            var lastKey: String?
            var consumed = 0
            for line in lines {
                consumed += 1
                if line.trimmingCharacters(in: .whitespaces).isEmpty { break }
                if let colon = line.firstIndex(of: ":"), !line.hasPrefix(" "), !line.hasPrefix("\t") {
                    let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
                    let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                    titlePage[key] = value; lastKey = key
                } else if let k = lastKey {
                    let v = line.trimmingCharacters(in: .whitespaces)
                    titlePage[k] = (titlePage[k].map { $0.isEmpty ? v : $0 + "\n" + v }) ?? v
                }
            }
            lines.removeFirst(consumed)
        }

        var elements: [ScriptElement] = []
        var i = 0
        var actionBuffer: [String] = []
        func flushAction() {
            let joined = actionBuffer.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !joined.isEmpty { elements.append(.action(joined)) }
            actionBuffer.removeAll()
        }
        func prevBlank(_ idx: Int) -> Bool { idx == 0 || lines[idx - 1].trimmingCharacters(in: .whitespaces).isEmpty }
        func nextNonBlank(_ idx: Int) -> Bool { idx + 1 < lines.count && !lines[idx + 1].trimmingCharacters(in: .whitespaces).isEmpty }

        while i < lines.count {
            let raw = lines[i]
            let line = raw.trimmingCharacters(in: .whitespaces)

            if line.isEmpty { flushAction(); i += 1; continue }

            if line.hasPrefix("!") { actionBuffer.append(String(line.dropFirst())); i += 1; continue }

            if line.range(of: #"^={3,}$"#, options: .regularExpression) != nil { flushAction(); elements.append(.pageBreak); i += 1; continue }

            if line.hasPrefix("#") {
                flushAction()
                let depth = line.prefix(while: { $0 == "#" }).count
                elements.append(.section(String(line.dropFirst(depth)).trimmingCharacters(in: .whitespaces), depth: depth))
                i += 1; continue
            }
            if line.hasPrefix("=") && !line.hasPrefix("==") {
                flushAction(); elements.append(.synopsis(String(line.dropFirst()).trimmingCharacters(in: .whitespaces))); i += 1; continue
            }
            if line.hasPrefix("~") { flushAction(); elements.append(.lyric(String(line.dropFirst()).trimmingCharacters(in: .whitespaces))); i += 1; continue }

            if line.hasPrefix(">") && line.hasSuffix("<") && line.count > 2 {
                flushAction()
                elements.append(.centered(String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)))
                i += 1; continue
            }

            if prevBlank(i) && isSceneHeading(line) {
                flushAction()
                var heading = line.hasPrefix(".") ? String(line.dropFirst()) : line
                var number: String?
                if let m = heading.range(of: #"\s*#([^#]+)#\s*$"#, options: .regularExpression) {
                    number = heading[m].trimmingCharacters(in: CharacterSet(charactersIn: "# "))
                    heading.removeSubrange(m)
                }
                elements.append(.sceneHeading(heading.trimmingCharacters(in: .whitespaces).uppercased(), sceneNumber: number))
                i += 1; continue
            }

            if line.hasPrefix(">") || (prevBlank(i) && !nextNonBlank(i) && line == line.uppercased() && line.hasSuffix("TO:")) {
                flushAction()
                elements.append(.transition(line.hasPrefix(">") ? String(line.dropFirst()).trimmingCharacters(in: .whitespaces) : line))
                i += 1; continue
            }

            // Character cue: blank line before, uppercase (or forced with @), dialogue follows.
            if prevBlank(i) && nextNonBlank(i) && isCharacterCue(line) {
                flushAction()
                var cue = line
                var dual = false
                if cue.hasSuffix("^") { dual = true; cue = String(cue.dropLast()).trimmingCharacters(in: .whitespaces) }
                if cue.hasPrefix("@") { cue = String(cue.dropFirst()) }
                var exts: [String] = []
                while let open = cue.lastIndex(of: "("), cue.hasSuffix(")") {
                    exts.insert(String(cue[cue.index(after: open)..<cue.index(before: cue.endIndex)]), at: 0)
                    cue = String(cue[..<open]).trimmingCharacters(in: .whitespaces)
                }
                elements.append(.character(name: cue.trimmingCharacters(in: .whitespaces), extensions: exts, dual: dual))
                i += 1
                var dialogueLines: [String] = []
                func flushDialogue() {
                    if !dialogueLines.isEmpty { elements.append(.dialogue(dialogueLines.joined(separator: "\n"))); dialogueLines.removeAll() }
                }
                while i < lines.count {
                    let d = lines[i].trimmingCharacters(in: .whitespaces)
                    if d.isEmpty && lines[i] != "  " { break }
                    if d.hasPrefix("(") && d.hasSuffix(")") { flushDialogue(); elements.append(.parenthetical(d)) }
                    else { dialogueLines.append(d) }
                    i += 1
                }
                flushDialogue()
                continue
            }

            actionBuffer.append(raw)
            i += 1
        }
        flushAction()
        return Screenplay(titlePage: titlePage, elements: elements)
    }

    static func isCharacterCue(_ line: String) -> Bool {
        if line.hasPrefix("@") { return line.count > 1 }
        var core = line
        if core.hasSuffix("^") { core = String(core.dropLast()) }
        if let p = core.firstIndex(of: "(") { core = String(core[..<p]) }
        core = core.trimmingCharacters(in: .whitespaces)
        guard !core.isEmpty, core.count <= 40 else { return false }
        guard core.rangeOfCharacter(from: .letters) != nil else { return false }
        if core.hasSuffix(":") || core.hasSuffix(".") && core.count < 4 { return false }
        return core == core.uppercased() && !isSceneHeading(core)
    }

    static func stripBoneyardAndNotes(_ s: String) -> String {
        var out = s
        while let start = out.range(of: "/*"), let end = out.range(of: "*/", range: start.upperBound..<out.endIndex) {
            out.removeSubrange(start.lowerBound..<end.upperBound)
        }
        while let start = out.range(of: "[["), let end = out.range(of: "]]", range: start.upperBound..<out.endIndex) {
            out.removeSubrange(start.lowerBound..<end.upperBound)
        }
        return out
    }

    /// Serialises a screenplay back to Fountain text.
    public static func write(_ sp: Screenplay) -> String {
        var out = ""
        for key in sp.titlePage.keys.sorted() { out += "\(key.capitalized): \(sp.titlePage[key]!)\n" }
        if !sp.titlePage.isEmpty { out += "\n" }
        for el in sp.elements {
            switch el {
            case .sceneHeading(let h, let n): out += "\n" + (isSceneHeading(h) ? h : "." + h) + (n.map { " #\($0)#" } ?? "") + "\n\n"
            case .action(let a): out += a + "\n\n"
            case .character(let n, let e, let d): out += n + e.map { " (\($0))" }.joined() + (d ? " ^" : "") + "\n"
            case .parenthetical(let p): out += p + "\n"
            case .dialogue(let d): out += d + "\n\n"
            case .transition(let t): out += "> " + t + "\n\n"
            case .centered(let c): out += "> " + c + " <\n\n"
            case .section(let s, let depth): out += String(repeating: "#", count: depth) + " " + s + "\n\n"
            case .synopsis(let s): out += "= " + s + "\n\n"
            case .lyric(let l): out += "~" + l + "\n"
            case .pageBreak: out += "===\n\n"
            }
        }
        return out
    }
}
