import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Every document type ZMF Studios can read. `.content`/`.data` are included so no file is ever greyed out in the
/// picker — unsupported formats get a clear message instead of being impossible to choose.
enum DocumentTypes {
    static let docx = UTType("org.openxmlformats.wordprocessingml.document") ?? UTType(filenameExtension: "docx") ?? .data
    static let odt = UTType("org.oasis-open.opendocument.text") ?? UTType(filenameExtension: "odt") ?? .data
    static let markdown = UTType("net.daringfireball.markdown") ?? UTType(filenameExtension: "md") ?? .plainText
    /// Books' EPUBs synced from a Mac are often stored as folders ("org.idpf.epub-folder"), not zip files.
    static let epubFolder = UTType("org.idpf.epub-folder")

    static var readable: [UTType] {
        var t: [UTType] = [.pdf, .epub, docx, odt, .rtf, .rtfd, .plainText, .utf8PlainText, .text, .html, markdown, .zmfFountain, .content, .data]
        if let f = epubFolder { t.insert(f, at: 2) }
        return t
    }

    static let extensions = ["pdf", "epub", "docx", "odt", "rtf", "rtfd", "txt", "text", "md", "markdown", "html", "htm", "xhtml", "fountain", "spmd"]
    static let summary = "PDF, EPUB, Word (.docx), RTF, OpenDocument, TXT, Markdown, HTML or Fountain"
}

/// UIDocumentPickerViewController with `asCopy: true`: iOS downloads iCloud files first and hands the app its own copy,
/// so imports work for files in iCloud Drive, On My iPhone, Dropbox/Google Drive providers and EPUB folders alike.
struct DocumentPicker: UIViewControllerRepresentable {
    var types: [UTType] = DocumentTypes.readable
    var onPick: (URL) -> Void
    var onCancel: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let vc = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        vc.allowsMultipleSelection = false
        vc.shouldShowFileExtensions = true
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: DocumentPicker
        init(_ p: DocumentPicker) { parent = p }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let u = urls.first { parent.onPick(u) } else { parent.onCancel() }
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { parent.onCancel() }
    }
}

extension View {
    /// Presents the document picker; the picked file is already a local copy owned by the app.
    func documentPicker(isPresented: Binding<Bool>, types: [UTType] = DocumentTypes.readable, onPick: @escaping (URL) -> Void) -> some View {
        sheet(isPresented: isPresented) {
            DocumentPicker(types: types, onPick: { url in isPresented.wrappedValue = false; onPick(url) },
                           onCancel: { isPresented.wrappedValue = false })
                .ignoresSafeArea()
        }
    }
}

/// Documents shared to ZMF Studios from other apps ("Open in ZMF Studios" / share sheet / Files).
@Observable
@MainActor
final class DocumentInbox {
    static let shared = DocumentInbox()
    var pending: URL?

    /// Copies the incoming file into the app (the original may be temporary or security-scoped).
    func receive(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let dest = MediaStore.temp.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
        var err: NSError?
        var copied = false
        NSFileCoordinator().coordinate(readingItemAt: url, options: [.withoutChanges], error: &err) { src in
            copied = (try? FileManager.default.copyItem(at: src, to: dest)) != nil
        }
        pending = copied ? dest : url
    }
}
