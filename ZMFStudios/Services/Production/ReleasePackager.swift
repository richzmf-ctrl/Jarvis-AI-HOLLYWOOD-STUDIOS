import Foundation
import SwiftData
import ZIPFoundation

/// Automatic release package: film, trailer, poster, subtitles (SRT), screenplay, cast list and metadata,
/// zipped into one file the user can share or save to Files.
enum ReleasePackager {
    static func srt(for production: Production) -> String {
        var out = ""
        var index = 1
        var t = 7.0 // after opening cards
        func stamp(_ s: Double) -> String {
            let ms = Int((s - floor(s)) * 1000), total = Int(s)
            return String(format: "%02d:%02d:%02d,%03d", total / 3600, (total % 3600) / 60, total % 60, ms)
        }
        for shot in production.allShots {
            let d = shot.approvedTake.map { $0.outPoint > $0.inPoint ? $0.outPoint - $0.inPoint : shot.intendedSeconds } ?? min(2, shot.intendedSeconds)
            if !shot.dialogue.isEmpty {
                out += "\(index)\n\(stamp(t)) --> \(stamp(t + d))\n\(shot.dialogue)\n\n"
                index += 1
            }
            t += d
        }
        return out
    }

    static func metadata(_ p: Production) -> [String: Any] {
        [
            "title": p.title, "format": p.format, "genres": p.genres, "logline": p.logline, "synopsis": p.synopsis,
            "aspectRatio": p.aspectRatio, "targetMinutes": p.targetMinutes, "episodes": p.sortedEpisodes.map { $0.code + " " + $0.title },
            "cast": p.characters.map { ["character": $0.name, "actor": $0.actor?.displayName ?? "Uncast", "role": $0.roleType] },
            "finalCutStatus": p.finalCutReport, "studio": "ZMF Hollywood Studios", "generator": "ZMF Studios 0.1.0 (local, on-device)",
            "notice": "Simulated studio metrics, reviews and awards are fictional.",
        ]
    }

    @MainActor
    static func build(_ p: Production) throws -> URL {
        let blockers = ConsentGuard.blockers(for: p, use: .export)
        guard blockers.isEmpty else { throw LanguageEngineError.unavailable("Export blocked by consent: " + blockers.joined(separator: "; ")) }
        let safe = p.title.replacingOccurrences(of: "[^A-Za-z0-9]+", with: "_", options: .regularExpression)
        let dir = MediaStore.temp.appendingPathComponent("\(safe)_Release", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func copy(_ rel: String?, as name: String) {
            guard let src = MediaStore.url(rel), FileManager.default.fileExists(atPath: src.path) else { return }
            try? FileManager.default.copyItem(at: src, to: dir.appendingPathComponent(name + "." + src.pathExtension))
        }
        copy(p.finalCutFile, as: "\(safe)_FinalCut")
        copy(p.trailerFile, as: "\(safe)_Trailer")
        copy(p.posterFile, as: "\(safe)_Poster")
        try srt(for: p).write(to: dir.appendingPathComponent("\(safe).en.srt"), atomically: true, encoding: .utf8)
        try (p.latestScreenplay?.fountainText ?? ScreenplayAssembler.fountain(for: p)).write(to: dir.appendingPathComponent("\(safe).fountain"), atomically: true, encoding: .utf8)
        let cast = p.characters.map { "\($0.name) — \($0.actor?.displayName ?? "Uncast") (\($0.roleType))" }.joined(separator: "\n")
        try cast.write(to: dir.appendingPathComponent("CastList.txt"), atomically: true, encoding: .utf8)
        let json = try JSONSerialization.data(withJSONObject: metadata(p), options: [.prettyPrinted, .sortedKeys])
        try json.write(to: dir.appendingPathComponent("metadata.json"))
        let zip = MediaStore.exports.appendingPathComponent("\(safe)_ReleasePackage.zip")
        try? FileManager.default.removeItem(at: zip)
        try FileManager.default.zipItem(at: dir, to: zip)
        try? FileManager.default.removeItem(at: dir)
        return zip
    }
}

/// Local backups. The SwiftData store plus all media are zipped into Documents/ZMF/Backups (visible in the Files app).
enum BackupService {
    static func makeBackup(context: ModelContext) throws -> URL {
        try context.save()
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let staging = MediaStore.temp.appendingPathComponent("backup-\(stamp)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let storeDir = MediaStore.storeURL.deletingLastPathComponent()
        let storeName = MediaStore.storeURL.lastPathComponent
        let dbDir = staging.appendingPathComponent("Database", isDirectory: true)
        try FileManager.default.createDirectory(at: dbDir, withIntermediateDirectories: true)
        for suffix in ["", "-wal", "-shm"] {
            let f = storeDir.appendingPathComponent(storeName + suffix)
            if FileManager.default.fileExists(atPath: f.path) { try FileManager.default.copyItem(at: f, to: dbDir.appendingPathComponent(storeName + suffix)) }
        }
        for folder in ["Images", "Audio", "Video", "Books"] {
            let src = MediaStore.root.appendingPathComponent(folder)
            if FileManager.default.fileExists(atPath: src.path) { try FileManager.default.copyItem(at: src, to: staging.appendingPathComponent(folder)) }
        }
        let out = MediaStore.backups.appendingPathComponent("ZMF-Backup-\(stamp).zip")
        try FileManager.default.zipItem(at: staging, to: out)
        try? FileManager.default.removeItem(at: staging)
        return out
    }

    /// Restore is staged: files are unpacked and swapped in on next launch to avoid replacing an open database.
    static func stageRestore(from zip: URL) throws {
        let scoped = zip.startAccessingSecurityScopedResource()
        defer { if scoped { zip.stopAccessingSecurityScopedResource() } }
        let pending = MediaStore.root.appendingPathComponent("PendingRestore", isDirectory: true)
        try? FileManager.default.removeItem(at: pending)
        try FileManager.default.createDirectory(at: pending, withIntermediateDirectories: true)
        try FileManager.default.unzipItem(at: zip, to: pending)
    }

    /// Called before the ModelContainer opens.
    static func applyPendingRestoreIfNeeded() {
        let pending = MediaStore.root.appendingPathComponent("PendingRestore", isDirectory: true)
        guard let top = try? FileManager.default.contentsOfDirectory(at: pending, includingPropertiesForKeys: nil).first else { return }
        let fm = FileManager.default
        let db = top.appendingPathComponent("Database")
        if fm.fileExists(atPath: db.path) {
            let storeDir = MediaStore.storeURL.deletingLastPathComponent()
            for f in (try? fm.contentsOfDirectory(at: db, includingPropertiesForKeys: nil)) ?? [] {
                let dest = storeDir.appendingPathComponent(f.lastPathComponent)
                try? fm.removeItem(at: dest)
                try? fm.moveItem(at: f, to: dest)
            }
        }
        for folder in ["Images", "Audio", "Video", "Books"] {
            let src = top.appendingPathComponent(folder)
            guard fm.fileExists(atPath: src.path) else { continue }
            let dest = MediaStore.root.appendingPathComponent(folder)
            try? fm.removeItem(at: dest)
            try? fm.moveItem(at: src, to: dest)
        }
        try? fm.removeItem(at: pending)
    }
}
