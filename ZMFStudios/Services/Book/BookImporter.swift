import Foundation
import PDFKit
import Vision
import ZIPFoundation
import UIKit

enum BookImportError: LocalizedError {
    case unsupported(String)
    case drmProtected
    case unreadable(String)
    var errorDescription: String? {
        switch self {
        case .unsupported(let e):
            if e == "pages" { return "Pages files can't be read directly. In Pages choose Export To › PDF or Word, then import that file." }
            if e == "doc" { return "Old Word .doc files can't be read on iPhone. Save it as .docx or PDF and import that." }
            return "Unsupported file type “\(e)”. Use \(DocumentTypes.summary)."
        case .drmProtected: return "This EPUB is DRM-protected. ZMF Studios does not circumvent DRM — import a DRM-free copy you have rights to."
        case .unreadable(let s): return "Could not read the book: \(s)"
        }
    }
}

struct ImportedBook {
    var title: String
    var author: String
    var format: String
    var pageCount: Int
    var chapters: [BookSection]
}

struct BookSection: Hashable {
    var title: String
    var text: String
}

/// Reads the entire accessible book. Text is split into chapters and persisted; it is never loaded into one model prompt.
enum BookImporter {
    static func importBook(at url: URL, progress: ((Double) -> Void)? = nil) async throws -> ImportedBook {
        let ext = sniff(url)
        let name = url.deletingPathExtension().lastPathComponent
        switch ext {
        case "pdf": return try await importPDF(url, progress: progress)
        case "epub": return try importEPUB(url)
        case "docx": return try importDOCX(url)
        case "odt": return try importODT(url)
        case "rtf", "rtfd", "html", "htm", "xhtml": return try importAttributed(url, format: ext.uppercased())
        case "txt", "md", "markdown", "text": return importPlain(try readText(url), title: name, format: ext == "txt" || ext == "text" ? "TXT" : "Markdown")
        case "fountain", "spmd": return importFountain(try readText(url), title: name)
        default:
            // Unknown extension: accept it if it is readable text.
            if let t = try? readText(url), t.count > 40, !t.contains("\u{0}") { return importPlain(t, title: name, format: "Text") }
            throw BookImportError.unsupported(ext.isEmpty ? "no extension" : ext)
        }
    }

    /// The real format: the extension, corrected by the file's first bytes (files shared from other apps are often misnamed).
    static func sniff(_ url: URL) -> String {
        var isDir: ObjCBool = false
        let ext = url.pathExtension.lowercased()
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("META-INF/container.xml").path) { return "epub" }
            return ext
        }
        guard let h = try? FileHandle(forReadingFrom: url) else { return ext }
        defer { try? h.close() }
        let head = (try? h.read(upToCount: 64)) ?? Data()
        if head.starts(with: Array("%PDF".utf8)) { return "pdf" }
        if head.starts(with: [0x50, 0x4B, 0x03, 0x04]) {
            let s = String(decoding: head, as: UTF8.self)
            if s.contains("application/epub+zip") { return "epub" }
            if s.contains("opendocument.text") { return "odt" }
            if ["docx", "epub", "odt"].contains(ext) { return ext }
            if let a = try? Archive(url: url, accessMode: .read, pathEncoding: nil) {
                if a["word/document.xml"] != nil { return "docx" }
                if a["META-INF/container.xml"] != nil { return "epub" }
                if a["content.xml"] != nil { return "odt" }
            }
        }
        if head.starts(with: Array("{\\rtf".utf8)) { return "rtf" }
        return ext
    }

    // MARK: Word (.docx) and OpenDocument (.odt) — zip + XML, read directly

    static func zipEntry(_ url: URL, _ path: String) throws -> String {
        guard let archive = try? Archive(url: url, accessMode: .read, pathEncoding: nil), let entry = archive[path] else {
            throw BookImportError.unreadable("\(path) not found — is the file damaged?")
        }
        var data = Data()
        _ = try archive.extract(entry) { data.append($0) }
        return String(decoding: data, as: UTF8.self)
    }

    static func importDOCX(_ url: URL) throws -> ImportedBook {
        let xml = try zipEntry(url, "word/document.xml")
        var s = xml.replacingOccurrences(of: "<w:tab/>", with: "\t")
        s = TextUtils.replace("<w:br[^>]*/>", in: s, with: "\n")
        s = TextUtils.replace("</w:p>", in: s, with: "\n")
        s = TextUtils.replace("<[^>]+>", in: s, with: "")
        s = decodeEntities(s)
        let core = (try? zipEntry(url, "docProps/core.xml")) ?? ""
        let title = TextUtils.matches("<dc:title>([^<]+)</dc:title>", in: core).first?[1] ?? url.deletingPathExtension().lastPathComponent
        var book = importPlain(s, title: title, format: "Word")
        book.author = TextUtils.matches("<dc:creator>([^<]+)</dc:creator>", in: core).first?[1] ?? ""
        return book
    }

    static func importODT(_ url: URL) throws -> ImportedBook {
        var s = try zipEntry(url, "content.xml")
        s = TextUtils.replace("<text:tab/>", in: s, with: "\t")
        s = TextUtils.replace("<text:line-break/>", in: s, with: "\n")
        s = TextUtils.replace("</text:(p|h)>", in: s, with: "\n")
        s = TextUtils.replace("<[^>]+>", in: s, with: "")
        return importPlain(decodeEntities(s), title: url.deletingPathExtension().lastPathComponent, format: "OpenDocument")
    }

    static func decodeEntities(_ s: String) -> String {
        var t = s
        for (k, v) in ["&lt;": "<", "&gt;": ">", "&quot;": "\"", "&apos;": "'", "&#39;": "'", "&amp;": "&"] { t = t.replacingOccurrences(of: k, with: v) }
        return t
    }

    // MARK: RTF / HTML (Apple's text system)

    static func importAttributed(_ url: URL, format: String) throws -> ImportedBook {
        let type: NSAttributedString.DocumentType = format.hasPrefix("RTF") ? (format == "RTFD" ? .rtfd : .rtf) : .html
        if type == .html, let raw = try? readText(url) {
            return importPlain(TextUtils.stripHTML(raw), title: url.deletingPathExtension().lastPathComponent, format: "HTML")
        }
        let a = try NSAttributedString(url: url, options: [.documentType: type], documentAttributes: nil)
        return importPlain(a.string, title: url.deletingPathExtension().lastPathComponent, format: format)
    }

    static func readText(_ url: URL) throws -> String {
        if let s = try? String(contentsOf: url, encoding: .utf8) { return s }
        if let s = try? String(contentsOf: url, encoding: .isoLatin1) { return s }
        throw BookImportError.unreadable("unknown text encoding")
    }

    // MARK: PDF (PDFKit, with on-device OCR for scanned pages)

    static func importPDF(_ url: URL, progress: ((Double) -> Void)?) async throws -> ImportedBook {
        guard let doc = PDFDocument(url: url) else { throw BookImportError.unreadable("invalid PDF") }
        if doc.isLocked { throw BookImportError.unreadable("PDF is password-protected") }
        var pages: [String] = []
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            var text = page.string ?? ""
            if text.trimmingCharacters(in: .whitespacesAndNewlines).count < 20 {
                text = ocr(page: page)
            }
            pages.append(text)
            progress?(Double(i + 1) / Double(max(1, doc.pageCount)))
            if i % 20 == 0 { await Task.yield() }
        }
        let title = (doc.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String) ?? url.deletingPathExtension().lastPathComponent
        let author = (doc.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String) ?? ""
        var book = importPlain(pages.joined(separator: "\n\n"), title: title, format: "PDF")
        book.author = author
        book.pageCount = doc.pageCount
        return book
    }

    static func ocr(page: PDFPage) -> String {
        let bounds = page.bounds(for: .mediaBox)
        let scale: CGFloat = 2
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        let image = page.thumbnail(of: size, for: .mediaBox)
        guard let cg = image.cgImage else { return "" }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cg)
        try? handler.perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    // MARK: EPUB (DRM-free only)

    static func importEPUB(_ url: URL) throws -> ImportedBook {
        var isDir: ObjCBool = false
        let folder = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
        let tmp = folder ? url : MediaStore.temp.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { if !folder { try? FileManager.default.removeItem(at: tmp) } }
        if !folder {
            try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            do { try FileManager.default.unzipItem(at: url, to: tmp) }
            catch { throw BookImportError.unreadable("this EPUB could not be opened (\(error.localizedDescription))") }
        }

        let encryption = tmp.appendingPathComponent("META-INF/encryption.xml")
        if let enc = try? String(contentsOf: encryption, encoding: .utf8) {
            // Font obfuscation (IDPF/Adobe) is allowed; any other encrypted resource means DRM.
            let algorithms = TextUtils.matches("Algorithm=\"([^\"]+)\"", in: enc).map { $0[1] }
            let fontOnly = algorithms.allSatisfy { $0.contains("obfuscation") || $0.contains("idpf.org/2008/embedding") || $0.contains("ns.adobe.com/pdf/enc#RC") }
            if !algorithms.isEmpty && !fontOnly { throw BookImportError.drmProtected }
        }
        if FileManager.default.fileExists(atPath: tmp.appendingPathComponent("META-INF/rights.xml").path) { throw BookImportError.drmProtected }

        guard let container = try? String(contentsOf: tmp.appendingPathComponent("META-INF/container.xml"), encoding: .utf8) else {
            throw BookImportError.unreadable("not a valid EPUB (META-INF/container.xml missing)")
        }
        guard let opfPath = TextUtils.matches("full-path=\"([^\"]+)\"", in: container).first?[1] else {
            throw BookImportError.unreadable("missing OPF rootfile")
        }
        let opfURL = tmp.appendingPathComponent(opfPath)
        let opf = try String(contentsOf: opfURL, encoding: .utf8)
        let base = opfURL.deletingLastPathComponent()

        var manifest: [String: String] = [:]
        for tag in TextUtils.matches("<(?:opf:)?item\\b[^>]*>", in: opf).map({ $0[0] }) {
            if let id = TextUtils.matches("\\bid=\"([^\"]+)\"", in: tag).first?[1],
               let href = TextUtils.matches("\\bhref=\"([^\"]+)\"", in: tag).first?[1] {
                manifest[id] = href.removingPercentEncoding ?? href
            }
        }
        let spine = TextUtils.matches("<(?:opf:)?itemref\\b[^>]*idref=\"([^\"]+)\"", in: opf).map { $0[1] }
        let title = TextUtils.matches("<dc:title[^>]*>([^<]+)</dc:title>", in: opf).first?[1] ?? url.deletingPathExtension().lastPathComponent
        let author = TextUtils.matches("<dc:creator[^>]*>([^<]+)</dc:creator>", in: opf).first?[1] ?? ""

        var chapters: [BookSection] = []
        for idref in spine {
            guard let href = manifest[idref]?.components(separatedBy: "#").first else { continue }
            let file = base.appendingPathComponent(href)
            guard let html = (try? String(contentsOf: file, encoding: .utf8)) ?? (try? String(contentsOf: file, encoding: .isoLatin1)) else { continue }
            let text = TextUtils.stripHTML(html)
            guard TextUtils.wordCount(text) > 30 else { continue }
            let heading = TextUtils.matches("(?is)<h[1-3][^>]*>(.*?)</h[1-3]>", in: html).first.map { TextUtils.stripHTML($0[1]) }
            let chapterTitle = (heading?.isEmpty == false ? heading! : "Section \(chapters.count + 1)")
            chapters.append(BookSection(title: String(chapterTitle.prefix(80)), text: text))
        }
        guard !chapters.isEmpty else { throw BookImportError.unreadable("no readable text in EPUB spine") }
        return ImportedBook(title: title, author: author, format: "EPUB", pageCount: chapters.reduce(0) { $0 + TextUtils.wordCount($1.text) } / 275, chapters: chapters)
    }

    // MARK: Plain text

    static func importPlain(_ text: String, title: String, format: String) -> ImportedBook {
        let chapters = splitChapters(text)
        return ImportedBook(title: title, author: "", format: format, pageCount: TextUtils.wordCount(text) / 275, chapters: chapters)
    }

    static func importFountain(_ text: String, title: String) -> ImportedBook {
        let doc = FountainParser.parse(text)
        let t = doc.titlePage["title"] ?? title
        // Treat each scene as a "chapter" so analysis and adaptation work the same way.
        let chapters = doc.scenes.enumerated().map { (i, s) in BookSection(title: s.heading.isEmpty ? "Scene \(i + 1)" : s.heading, text: s.rawText) }
        return ImportedBook(title: t, author: doc.titlePage["author"] ?? "", format: "Fountain", pageCount: 0, chapters: chapters.isEmpty ? [BookSection(title: "Script", text: text)] : chapters)
    }

    /// Detects "Chapter 1", "CHAPTER ONE", "Prologue", "Part II" headings; otherwise chunks by ~3,000 words.
    static func splitChapters(_ text: String) -> [BookSection] {
        let pattern = "(?m)^[ \\t]*((?:chapter|CHAPTER|Chapter)\\s+[\\w\\-]+[^\\n]{0,60}|PROLOGUE|Prologue|EPILOGUE|Epilogue|(?:PART|Part)\\s+[\\w]+[^\\n]{0,40})[ \\t]*$"
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [BookSection(title: "Full Text", text: text)] }
        let ns = text as NSString
        let found = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
        if found.count >= 2 {
            var result: [BookSection] = []
            let preface = ns.substring(to: found[0].range.location).trimmingCharacters(in: .whitespacesAndNewlines)
            if TextUtils.wordCount(preface) > 200 { result.append(BookSection(title: "Opening", text: preface)) }
            for (i, m) in found.enumerated() {
                let start = m.range.location + m.range.length
                let end = i + 1 < found.count ? found[i + 1].range.location : ns.length
                let body = ns.substring(with: NSRange(location: start, length: end - start)).trimmingCharacters(in: .whitespacesAndNewlines)
                let heading = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                if TextUtils.wordCount(body) > 20 { result.append(BookSection(title: heading, text: body)) }
            }
            if !result.isEmpty { return result }
        }
        // Fallback: ~3,000-word sections on paragraph boundaries.
        let parts = TextUtils.chunk(text, limit: 18_000)
        return parts.enumerated().map { BookSection(title: "Section \($0.offset + 1)", text: $0.element) }
    }
}
