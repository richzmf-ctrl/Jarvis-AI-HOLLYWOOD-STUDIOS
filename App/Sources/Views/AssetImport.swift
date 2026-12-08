import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import JarvisCore

/// Movie file transfer for PhotosPicker.
struct PickedMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { SentTransferredFile($0.url) } importing: { received in
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(received.file.pathExtension)")
            try FileManager.default.copyItem(at: received.file, to: dest)
            return PickedMovie(url: dest)
        }
    }
}

enum AssetImport {
    /// Saves a picked image into the project's media library.
    static func image(_ item: PhotosPickerItem, project: String, store: ProjectStore, kind: AssetKind, tags: [String]) async throws -> MediaAsset {
        guard let data = try await item.loadTransferable(type: Data.self) else { throw MediaError(description: "could not load image") }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jpg")
        try data.write(to: tmp)
        var a = try store.ingestFile(projectID: project, at: tmp, kind: kind, tags: tags, moveInsteadOfCopy: true)
        if let img = UIImage(data: data) { a.width = Int(img.size.width * img.scale); a.height = Int(img.size.height * img.scale); try store.save(a) }
        return a
    }

    static func movie(_ item: PhotosPickerItem, project: String, store: ProjectStore, kind: AssetKind, tags: [String]) async throws -> MediaAsset {
        guard let m = try await item.loadTransferable(type: PickedMovie.self) else { throw MediaError(description: "could not load video") }
        return try await file(m.url, project: project, store: store, kind: kind, tags: tags, move: true)
    }

    static func file(_ url: URL, project: String, store: ProjectStore, kind: AssetKind, tags: [String], move: Bool = false) async throws -> MediaAsset {
        var a = try store.ingestFile(projectID: project, at: url, kind: kind, tags: tags, moveInsteadOfCopy: move)
        if let i = try? await MediaProbe.info(try store.url(for: a)) {
            a.durationSeconds = i.duration; a.width = i.width > 0 ? i.width : nil; a.height = i.height > 0 ? i.height : nil; a.frameRate = i.fps > 0 ? i.fps : nil
            try store.save(a)
        }
        return a
    }
}
