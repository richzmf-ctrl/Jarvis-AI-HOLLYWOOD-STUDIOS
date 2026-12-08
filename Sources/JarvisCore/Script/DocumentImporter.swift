import Foundation

public enum ImportFormat: String, Codable, CaseIterable, Sendable {
    case fountain, txt, epub, docx, pdf
    public static func from(filename: String) -> ImportFormat? {
        switch (filename as NSString).pathExtension.lowercased() {
        case "fountain", "spmd": return .fountain
        case "txt", "text", "md": return .txt
        case "epub": return .epub
        case "docx": return .docx
        case "pdf": return .pdf
        default: return nil
        }
    }
}

public enum ImportError: Error, CustomStringConvertible {
    case unsupportedFormat(String), pdfExtractorUnavailable, emptyDocument, malformed(String)
    public var description: String {
        switch self {
        case .unsupportedFormat(let f): return "Unsupported file type: \(f)"
        case .pdfExtractorUnavailable: return "PDF text extraction requires PDFKit (iOS/macOS); not available on this platform."
        case .emptyDocument: return "The document contains no extractable text."
        case .malformed(let m): return "Malformed document: \(m)"
        }
    }
}

/// Platform hook: iOS/macOS supply a PDFKit implementation.
public protocol PDFTextExtracting { func extractText(from data: Data) throws -> String }

public struct ImportedDocument: Sendable {
    public enum Kind: String, Sendable { case screenplay, prose }
    public let format: ImportFormat
    public let text: String
    public let kind: Kind
    public let screenplay: Screenplay?
    public let chapters: [Chapter]
    public struct Chapter: Equatable, Sendable { public let title: String; public let text: String }
    public var wordCount: Int { text.split { $0.isWhitespace }.count }
}

public struct DocumentImporter {
    public var pdfExtractor: PDFTextExtracting?
    public init(pdfExtractor: PDFTextExtracting? = nil) { self.pdfExtractor = pdfExtractor }

    public func importDocument(filename: String, data: Data) throws -> ImportedDocument {
        guard let format = ImportFormat.from(filename: filename) else {
            throw ImportError.unsupportedFormat((filename as NSString).pathExtension)
        }
        var chapters: [ImportedDocument.Chapter] = []
        let text: String
        switch format {
        case .fountain, .txt: text = String(decoding: data, as: UTF8.self)
        case .docx: text = try Self.docxText(data)
        case .epub: chapters = try Self.epubChapters(data); text = chapters.map { $0.title + "\n\n" + $0.text }.joined(separator: "\n\n")
        case .pdf:
            guard let ex = pdfExtractor else { throw ImportError.pdfExtractorUnavailable }
            text = try ex.extractText(from: data)
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ImportError.emptyDocument }
        let sp = FountainParser.parse(text)
        let cues = sp.elements.filter { if case .character = $0 { return true }; return false }.count
        let isScreenplay = format == .fountain || (sp.sceneCount >= 1 && cues >= 2)
        if chapters.isEmpty && !isScreenplay { chapters = Self.splitChapters(text) }
        return ImportedDocument(format: format, text: text, kind: isScreenplay ? .screenplay : .prose,
                                screenplay: isScreenplay ? sp : nil, chapters: chapters)
    }

    // MARK: DOCX

    static func docxText(_ data: Data) throws -> String {
        let zip = try ZipArchive(data: data)
        let xml = String(decoding: try zip.extract("word/document.xml"), as: UTF8.self)
        var s = xml.replacingOccurrences(of: "</w:p>", with: "\n")
        s = s.replacingOccurrences(of: "<w:tab/>", with: "\t").replacingOccurrences(of: "<w:br/>", with: "\n")
        return decodeEntities(stripTags(s)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: EPUB

    static func epubChapters(_ data: Data) throws -> [ImportedDocument.Chapter] {
        let zip = try ZipArchive(data: data)
        let container = String(decoding: try zip.extract("META-INF/container.xml"), as: UTF8.self)
        guard let opfPath = firstAttribute("full-path", in: container) else { throw ImportError.malformed("no rootfile") }
        let opf = String(decoding: try zip.extract(opfPath), as: UTF8.self)
        let base = (opfPath as NSString).deletingLastPathComponent
        // manifest id -> href
        var manifest: [String: String] = [:]
        for item in matches(#"<item\b[^>]*>"#, in: opf) {
            if let id = firstAttribute("id", in: item), let href = firstAttribute("href", in: item) { manifest[id] = href }
        }
        let spine = matches(#"<itemref\b[^>]*>"#, in: opf).compactMap { firstAttribute("idref", in: $0) }
        var chapters: [ImportedDocument.Chapter] = []
        for idref in spine {
            guard let href = manifest[idref]?.removingPercentEncoding ?? manifest[idref] else { continue }
            let path = base.isEmpty ? href : base + "/" + href
            guard let html = try? zip.extract(path) else { continue }
            let h = String(decoding: html, as: UTF8.self)
            let title = matches(#"<h[1-3][^>]*>[\s\S]*?</h[1-3]>"#, in: h).first.map { decodeEntities(stripTags($0)).trimmingCharacters(in: .whitespacesAndNewlines) }
                ?? matches(#"<title>[\s\S]*?</title>"#, in: h).first.map { decodeEntities(stripTags($0)) } ?? idref
            var body = htmlToText(h)
            if body.hasPrefix(title) { body = String(body.dropFirst(title.count)).trimmingCharacters(in: .whitespacesAndNewlines) }
            if !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { chapters.append(.init(title: title, text: body)) }
        }
        guard !chapters.isEmpty else { throw ImportError.emptyDocument }
        return chapters
    }

    static func htmlToText(_ html: String) -> String {
        var s = html
        if let r = s.range(of: #"<body[^>]*>"#, options: .regularExpression) { s = String(s[r.upperBound...]) }
        s = s.replacingOccurrences(of: #"<(script|style)[\s\S]*?</\1>"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"</(p|div|h[1-6]|li|blockquote)>|<br\s*/?>"#, with: "\n", options: .regularExpression)
        s = decodeEntities(stripTags(s))
        let paragraphs = s.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return paragraphs.joined(separator: "\n\n")
    }

    static func splitChapters(_ text: String) -> [ImportedDocument.Chapter] {
        let lines = text.components(separatedBy: "\n")
        var chapters: [ImportedDocument.Chapter] = []
        var title = "Opening", buf: [String] = []
        for l in lines {
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.range(of: #"^(chapter|prologue|epilogue|part)\b"#, options: [.regularExpression, .caseInsensitive]) != nil && t.count < 80 {
                if !buf.joined().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    chapters.append(.init(title: title, text: buf.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)))
                }
                title = t; buf = []
            } else { buf.append(l) }
        }
        if !buf.joined().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            chapters.append(.init(title: title, text: buf.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        return chapters
    }

    // MARK: Helpers

    static func stripTags(_ s: String) -> String { s.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression) }

    static func decodeEntities(_ s: String) -> String {
        var out = s
        for (k, v) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'"),
                       ("&rsquo;", "\u{2019}"), ("&lsquo;", "\u{2018}"), ("&ldquo;", "\u{201C}"), ("&rdquo;", "\u{201D}"),
                       ("&mdash;", "\u{2014}"), ("&ndash;", "\u{2013}"), ("&hellip;", "\u{2026}")] {
            out = out.replacingOccurrences(of: k, with: v)
        }
        // numeric entities
        while let r = out.range(of: #"&#x?[0-9A-Fa-f]+;"#, options: .regularExpression) {
            let ent = out[r].dropFirst(2).dropLast()
            let scalar: UInt32? = ent.hasPrefix("x") || ent.hasPrefix("X") ? UInt32(ent.dropFirst(), radix: 16) : UInt32(ent)
            out.replaceSubrange(r, with: scalar.flatMap { Unicode.Scalar($0) }.map { String(Character($0)) } ?? "")
        }
        return out.replacingOccurrences(of: "&amp;", with: "&")
    }

    static func matches(_ pattern: String, in s: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }

    static func firstAttribute(_ name: String, in s: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: "\\b\(name)\\s*=\\s*[\"']([^\"']*)[\"']") else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: m.range(at: 1))
    }
}
