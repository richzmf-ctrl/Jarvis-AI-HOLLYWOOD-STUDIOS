import Foundation

/// Immutable copy of an imported source (book, script, notes). Never overwritten:
/// adaptations reference it by id and the database rejects UPDATE/DELETE on it.
public struct SourceDocument: Equatable, Sendable {
    public let id: String
    public let projectID: String
    public let filename: String
    public let format: String
    public let sha256: String
    public let content: Data
    public let extractedText: String
    public let importedAt: Date
}

/// The local production database: one SQLite file holding every project's records.
public final class ProjectStore: @unchecked Sendable {
    public let db: Database
    public let rootDirectory: URL   // project media lives in rootDirectory/<projectID>/
    public static let schemaVersion = 1

    private let encoder: JSONEncoder = {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys]; return e
    }()
    private let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()

    public init(rootDirectory: URL) throws {
        self.rootDirectory = rootDirectory
        try FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        db = try Database(path: rootDirectory.appendingPathComponent("jarvis.sqlite").path)
        try migrate()
    }

    /// In-memory store for tests.
    public init(inMemory: Void = ()) throws {
        rootDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("jarvis-mem-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        db = try Database(path: ":memory:")
        try migrate()
    }

    private func migrate() throws {
        try db.execute("""
        CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS records (
            id TEXT PRIMARY KEY, project_id TEXT NOT NULL, kind TEXT NOT NULL,
            json TEXT NOT NULL, created_at REAL NOT NULL, updated_at REAL NOT NULL);
        CREATE INDEX IF NOT EXISTS idx_records_project_kind ON records(project_id, kind);
        CREATE TABLE IF NOT EXISTS record_history (
            seq INTEGER PRIMARY KEY AUTOINCREMENT, id TEXT NOT NULL, kind TEXT NOT NULL,
            json TEXT NOT NULL, replaced_at REAL NOT NULL);
        CREATE TABLE IF NOT EXISTS source_documents (
            id TEXT PRIMARY KEY, project_id TEXT NOT NULL, filename TEXT NOT NULL, format TEXT NOT NULL,
            sha256 TEXT NOT NULL, content BLOB NOT NULL, extracted_text TEXT NOT NULL, imported_at REAL NOT NULL);
        CREATE TRIGGER IF NOT EXISTS source_documents_immutable_u BEFORE UPDATE ON source_documents
            BEGIN SELECT RAISE(ABORT, 'source documents are immutable'); END;
        CREATE TRIGGER IF NOT EXISTS source_documents_immutable_d BEFORE DELETE ON source_documents
            WHEN (SELECT value FROM meta WHERE key='allow_source_delete') IS NOT 'yes'
            BEGIN SELECT RAISE(ABORT, 'source documents are immutable'); END;
        CREATE TABLE IF NOT EXISTS jobs (
            id TEXT PRIMARY KEY, project_id TEXT NOT NULL, kind TEXT NOT NULL, title TEXT NOT NULL,
            state TEXT NOT NULL, params TEXT NOT NULL, step_count INTEGER NOT NULL, completed_steps INTEGER NOT NULL,
            checkpoint TEXT, error TEXT, attempts INTEGER NOT NULL DEFAULT 0, needs_user TEXT,
            created_at REAL NOT NULL, updated_at REAL NOT NULL, heartbeat REAL);
        CREATE TABLE IF NOT EXISTS job_events (
            seq INTEGER PRIMARY KEY AUTOINCREMENT, job_id TEXT NOT NULL, at REAL NOT NULL, message TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS skills (
            skill_id TEXT NOT NULL, version TEXT NOT NULL, manifest TEXT NOT NULL, status TEXT NOT NULL,
            created_at REAL NOT NULL, PRIMARY KEY (skill_id, version));
        CREATE TABLE IF NOT EXISTS skill_runs (
            seq INTEGER PRIMARY KEY AUTOINCREMENT, skill_id TEXT NOT NULL, version TEXT NOT NULL,
            at REAL NOT NULL, success INTEGER NOT NULL, duration_ms REAL NOT NULL, note TEXT);
        CREATE TABLE IF NOT EXISTS network_audit (
            seq INTEGER PRIMARY KEY AUTOINCREMENT, at REAL NOT NULL, host TEXT NOT NULL, purpose TEXT NOT NULL,
            allowed INTEGER NOT NULL, reason TEXT NOT NULL);
        """)
        try db.run("INSERT OR IGNORE INTO meta(key,value) VALUES('schema_version', ?)", [.text(String(Self.schemaVersion))])
    }

    // MARK: Generic records

    public func save<R: StoredRecord>(_ record: R, now: Date = Date()) throws {
        let json = String(decoding: try encoder.encode(record), as: UTF8.self)
        try db.transaction {
            let existing = try db.query("SELECT json FROM records WHERE id=?", [.text(record.id)])
            if let old = existing.first?["json"]?.stringValue {
                if old == json { return }
                try db.run("INSERT INTO record_history(id,kind,json,replaced_at) VALUES(?,?,?,?)",
                           [.text(record.id), .text(R.kind), .text(old), .real(now.timeIntervalSince1970)])
                try db.run("UPDATE records SET json=?, updated_at=? WHERE id=?",
                           [.text(json), .real(now.timeIntervalSince1970), .text(record.id)])
            } else {
                try db.run("INSERT INTO records(id,project_id,kind,json,created_at,updated_at) VALUES(?,?,?,?,?,?)",
                           [.text(record.id), .text(record.projectID), .text(R.kind), .text(json),
                            .real(now.timeIntervalSince1970), .real(now.timeIntervalSince1970)])
            }
        }
    }

    public func fetch<R: StoredRecord>(_ type: R.Type, id: String) throws -> R? {
        guard let json = try db.query("SELECT json FROM records WHERE id=? AND kind=?", [.text(id), .text(R.kind)])
            .first?["json"]?.stringValue else { return nil }
        return try decoder.decode(R.self, from: Data(json.utf8))
    }

    public func all<R: StoredRecord>(_ type: R.Type, projectID: String? = nil) throws -> [R] {
        let rows: [SQLRow]
        if let p = projectID {
            rows = try db.query("SELECT json FROM records WHERE kind=? AND project_id=? ORDER BY created_at, id", [.text(R.kind), .text(p)])
        } else {
            rows = try db.query("SELECT json FROM records WHERE kind=? ORDER BY created_at, id", [.text(R.kind)])
        }
        return try rows.compactMap { $0["json"]?.stringValue }.map { try decoder.decode(R.self, from: Data($0.utf8)) }
    }

    public func delete<R: StoredRecord>(_ type: R.Type, id: String) throws {
        try db.run("DELETE FROM records WHERE id=? AND kind=?", [.text(id), .text(R.kind)])
    }

    public func historyCount(id: String) throws -> Int {
        Int(try db.query("SELECT COUNT(*) AS n FROM record_history WHERE id=?", [.text(id)]).first?["n"]?.intValue ?? 0)
    }

    // MARK: Projects

    public func projects() throws -> [Project] { try all(Project.self).sorted { $0.updatedAt > $1.updatedAt } }

    public func projectDirectory(_ projectID: String) throws -> URL {
        let url = rootDirectory.appendingPathComponent(projectID, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: Source documents (immutable)

    @discardableResult
    public func importSource(projectID: String, filename: String, format: String, content: Data,
                             extractedText: String, now: Date = Date()) throws -> SourceDocument {
        let hash = SHA256.hex(content)
        if let existing = try sourceDocuments(projectID: projectID).first(where: { $0.sha256 == hash }) { return existing }
        let doc = SourceDocument(id: newID("src"), projectID: projectID, filename: filename, format: format,
                                 sha256: hash, content: content, extractedText: extractedText, importedAt: now)
        try db.run("INSERT INTO source_documents VALUES(?,?,?,?,?,?,?,?)",
                   [.text(doc.id), .text(projectID), .text(filename), .text(format), .text(hash), .blob(content),
                    .text(extractedText), .real(now.timeIntervalSince1970)])
        return doc
    }

    public func sourceDocuments(projectID: String) throws -> [SourceDocument] {
        try db.query("SELECT * FROM source_documents WHERE project_id=? ORDER BY imported_at", [.text(projectID)]).map {
            SourceDocument(id: $0["id"]!.stringValue!, projectID: projectID, filename: $0["filename"]!.stringValue!,
                           format: $0["format"]!.stringValue!, sha256: $0["sha256"]!.stringValue!,
                           content: $0["content"]?.dataValue ?? Data(), extractedText: $0["extracted_text"]!.stringValue!,
                           importedAt: Date(timeIntervalSince1970: $0["imported_at"]!.doubleValue!))
        }
    }

    /// The production's designated screenplay, or the most recently imported screenplay if none is designated.
    public func primaryScreenplay(projectID: String) throws -> SourceDocument? {
        let docs = try sourceDocuments(projectID: projectID)
        if let id = try fetch(Project.self, id: projectID)?.primaryScriptSourceID, let d = docs.first(where: { $0.id == id }) { return d }
        return docs.last { $0.format == "fountain" || FountainParser.parse($0.extractedText).sceneCount > 0 }
    }

    // MARK: Media assets

    /// Copies a file into the project's media folder and registers it (original is never modified).
    public func ingestFile(projectID: String, at url: URL, kind: AssetKind, tags: [String] = [],
                           derivedFrom: String? = nil, moveInsteadOfCopy: Bool = false) throws -> MediaAsset {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let hash = SHA256.hex(data)
        let dir = try projectDirectory(projectID).appendingPathComponent("media", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ext = url.pathExtension.isEmpty ? "bin" : url.pathExtension
        let rel = "media/\(hash.prefix(16)).\(ext)"
        let dest = try projectDirectory(projectID).appendingPathComponent(rel)
        if !FileManager.default.fileExists(atPath: dest.path) {
            if moveInsteadOfCopy { try FileManager.default.moveItem(at: url, to: dest) }
            else { try FileManager.default.copyItem(at: url, to: dest) }
        }
        let asset = MediaAsset(projectID: projectID, kind: kind, relativePath: rel, originalFilename: url.lastPathComponent,
                               sha256: hash, byteSize: Int64(data.count), derivedFrom: derivedFrom, tags: tags)
        try save(asset)
        return asset
    }

    public func url(for asset: MediaAsset) throws -> URL {
        try projectDirectory(asset.projectID).appendingPathComponent(asset.relativePath)
    }

    // MARK: Backup

    /// Writes a consistent copy of the database using SQLite's VACUUM INTO (safe while in use).
    public func backup(to url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        try db.run("VACUUM INTO ?", [.text(url.path)])
    }
}
