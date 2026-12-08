import PDFKit
import JarvisCore

struct PDFKitExtractor: PDFTextExtracting {
    func extractText(from data: Data) throws -> String {
        guard let doc = PDFDocument(data: data) else { throw ImportError.malformed("unreadable PDF") }
        return (0..<doc.pageCount).compactMap { doc.page(at: $0)?.string }.joined(separator: "\n")
    }
}
