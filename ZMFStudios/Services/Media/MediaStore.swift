import Foundation
import UIKit

/// All media lives in the app sandbox with complete file protection. Nothing is uploaded.
enum MediaStore {
    static var root: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("ZMF", isDirectory: true)
        ensure(url)
        return url
    }
    static var storeURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        ensure(dir)
        return dir.appendingPathComponent("ZMFStudios.store")
    }
    static func dir(_ name: String) -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        ensure(url)
        return url
    }
    static var images: URL { dir("Images") }
    static var audio: URL { dir("Audio") }
    static var video: URL { dir("Video") }
    static var books: URL { dir("Books") }
    static var exports: URL { dir("Exports") }
    static var models: URL { dir("Models") }
    static var backups: URL { dir("Backups") }
    static var temp: URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ZMFRender", isDirectory: true)
        ensure(url)
        return url
    }

    static func ensure(_ url: URL) {
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                     attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        }
    }

    /// Resolve a stored relative file name ("Images/abc.jpg") to an absolute URL.
    static func url(_ relative: String?) -> URL? {
        guard let relative, !relative.isEmpty else { return nil }
        return root.appendingPathComponent(relative)
    }

    static func relative(_ url: URL) -> String {
        let base = root.standardizedFileURL.path
        let p = url.standardizedFileURL.path
        return p.hasPrefix(base) ? String(p.dropFirst(base.count + 1)) : url.lastPathComponent
    }

    static func newURL(in folder: URL, ext: String) -> URL {
        folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
    }

    @discardableResult
    static func saveJPEG(_ image: UIImage, quality: CGFloat = 0.9) -> String? {
        guard let data = image.jpegData(compressionQuality: quality) else { return nil }
        let url = newURL(in: images, ext: "jpg")
        do { try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) } catch { return nil }
        return relative(url)
    }

    static func importFile(from source: URL, into folder: URL) throws -> String {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let dest = newURL(in: folder, ext: source.pathExtension.isEmpty ? "dat" : source.pathExtension.lowercased())
        try FileManager.default.copyItem(at: source, to: dest)
        return relative(dest)
    }

    static func image(_ relative: String?) -> UIImage? {
        guard let url = url(relative) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    static func delete(_ relative: String?) {
        guard let url = url(relative) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    static func folderSize(_ url: URL) -> Int64 {
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let f as URL in e { total += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return total
    }
}
