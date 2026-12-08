import Foundation

enum TextUtils {
    static func matches(_ pattern: String, in text: String, options: NSRegularExpression.Options = []) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            (0..<m.numberOfRanges).map { i in
                let r = m.range(at: i)
                return r.location == NSNotFound ? "" : ns.substring(with: r)
            }
        }
    }

    static func replace(_ pattern: String, in text: String, with template: String, options: NSRegularExpression.Options = []) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return text }
        return re.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: template)
    }

    static func stripHTML(_ html: String) -> String {
        var s = replace("(?is)<(script|style|head)[^>]*>.*?</\\1>", in: html, with: "")
        s = replace("(?i)<br\\s*/?>", in: s, with: "\n")
        s = replace("(?i)</(p|div|h[1-6]|li|blockquote|section)>", in: s, with: "\n\n")
        s = replace("<[^>]+>", in: s, with: "")
        let entities = ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'",
                        "&rsquo;": "’", "&lsquo;": "‘", "&ldquo;": "“", "&rdquo;": "”", "&mdash;": "—", "&ndash;": "–", "&hellip;": "…"]
        for (k, v) in entities { s = s.replacingOccurrences(of: k, with: v) }
        s = replace("&#(\\d+);", in: s, with: "")
        s = replace("[ \\t]+", in: s, with: " ")
        s = replace("\\n{3,}", in: s, with: "\n\n")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func wordCount(_ s: String) -> Int { s.split(whereSeparator: { $0.isWhitespace }).count }

    static func sentences(_ text: String) -> [String] {
        var out: [String] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.bySentences, .localized]) { sub, _, _, _ in
            if let s = sub?.trimmingCharacters(in: .whitespacesAndNewlines), s.count > 3 { out.append(s) }
        }
        return out
    }

    static let stopwords: Set<String> = ["the","a","an","and","or","but","of","to","in","on","at","for","with","he","she","it","they","we","i","you","his","her","their","was","were","is","are","be","been","had","have","has","that","this","as","by","from","not","so","if","then","there","what","when","him","them","my","me","your","our","would","could","said","just","into","out","up","down","all","one","do","did","no","about","over","like","than","its","who","which"]

    /// Extractive summary: highest-scoring sentences by term frequency, kept in original order.
    static func extractiveSummary(_ text: String, maxSentences: Int) -> String {
        let sents = sentences(text)
        guard sents.count > maxSentences else { return sents.joined(separator: " ") }
        var freq: [String: Int] = [:]
        for w in text.lowercased().split(whereSeparator: { !$0.isLetter }) where w.count > 2 && !stopwords.contains(String(w)) {
            freq[String(w), default: 0] += 1
        }
        let scored = sents.enumerated().map { (i, s) -> (Int, Double) in
            let words = s.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
            let score = words.reduce(0.0) { $0 + Double(freq[$1] ?? 0) } / Double(max(8, words.count))
            return (i, score + (i == 0 ? 0.5 : 0))
        }
        let top = scored.sorted { $0.1 > $1.1 }.prefix(maxSentences).map(\.0).sorted()
        return top.map { sents[$0] }.joined(separator: " ")
    }

    /// Splits text into chunks below `limit` characters on paragraph boundaries.
    static func chunk(_ text: String, limit: Int) -> [String] {
        var chunks: [String] = []
        var current = ""
        for para in text.components(separatedBy: "\n\n") {
            if current.count + para.count + 2 > limit, !current.isEmpty {
                chunks.append(current)
                current = ""
            }
            if para.count > limit {
                var start = para.startIndex
                while start < para.endIndex {
                    let end = para.index(start, offsetBy: limit, limitedBy: para.endIndex) ?? para.endIndex
                    chunks.append(String(para[start..<end]))
                    start = end
                }
            } else {
                current += (current.isEmpty ? "" : "\n\n") + para
            }
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }
}
