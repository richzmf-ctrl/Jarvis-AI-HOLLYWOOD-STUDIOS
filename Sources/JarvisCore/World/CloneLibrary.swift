import Foundation

/// A consented digital actor clone (3D body + photo texture) stored on device.
public struct ActorClone: Codable, Equatable, Identifiable, Sendable {
    public enum Consent: String, Codable, Sendable { case isMe, writtenConsent }
    public enum Method: String, Codable, Sendable {
        case photos = "Photo Clone", video = "Turn-around Video Clone", photogrammetry = "Photogrammetry Scan", objectCapture = "Object Capture Scan", imported = "Imported Scan"
    }
    public var id: String
    public var name: String
    public var heightM: Double
    public var consent: Consent
    public var consentNote: String
    public var consentedAt: Date
    public var method: Method
    /// Model path relative to the library root.
    public var modelFile: String
    public var notes: [String]
    public var createdAt: Date
}

public enum CloneError: Error, LocalizedError, Equatable {
    case consentRequired, missingModel, unknownClone(String), invalidHeight
    public var errorDescription: String? {
        switch self {
        case .consentRequired: return "A clone can only be made of you, or of someone who gave written consent (record who and when)."
        case .missingModel: return "The clone's 3D model file is missing."
        case .unknownClone(let id): return "No clone with id \(id)."
        case .invalidHeight: return "Height must be between 0.5 m and 2.5 m."
        }
    }
}

/// On-device library of actor clones. Index file: `clones.json` in `root`; each clone's files in `root/<id>/`.
public final class CloneLibrary: @unchecked Sendable {
    public let root: URL
    let lock = NSLock()
    public init(root: URL) { self.root = root; try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
    var indexURL: URL { root.appendingPathComponent("clones.json") }

    public func all() -> [ActorClone] {
        lock.lock(); defer { lock.unlock() }
        guard let d = try? Data(contentsOf: indexURL) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return ((try? dec.decode([ActorClone].self, from: d)) ?? []).filter { FileManager.default.fileExists(atPath: root.appendingPathComponent($0.modelFile).path) }
    }

    func write(_ list: [ActorClone]) throws {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(list).write(to: indexURL, options: .atomic)
    }

    public func folder(for id: String) -> URL { root.appendingPathComponent(id) }
    public func modelURL(_ c: ActorClone) -> URL { root.appendingPathComponent(c.modelFile) }

    /// Moves a built model (and any sibling files in its folder) into the library. Consent is mandatory.
    @discardableResult
    public func add(name: String, heightM: Double, consent: ActorClone.Consent?, consentNote: String, method: ActorClone.Method,
                    modelAt src: URL, notes: [String] = [], now: Date = Date()) throws -> ActorClone {
        guard let consent else { throw CloneError.consentRequired }
        if consent == .writtenConsent && consentNote.trimmingCharacters(in: .whitespaces).count < 3 { throw CloneError.consentRequired }
        guard heightM >= 0.5, heightM <= 2.5 else { throw CloneError.invalidHeight }
        guard FileManager.default.fileExists(atPath: src.path) else { throw CloneError.missingModel }
        let id = UUID().uuidString.lowercased()
        let dir = folder(for: id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Bring the whole build folder (model + texture) so relative texture references keep working.
        let srcDir = src.deletingLastPathComponent()
        for f in (try? FileManager.default.contentsOfDirectory(at: srcDir, includingPropertiesForKeys: nil)) ?? [] {
            let ext = f.pathExtension.lowercased()
            guard ["usdz", "scn", "png", "jpg", "jpeg", "heic"].contains(ext) else { continue }
            try FileManager.default.copyItem(at: f, to: dir.appendingPathComponent(f.lastPathComponent))
        }
        let clone = ActorClone(id: id, name: name.isEmpty ? "Clone" : name, heightM: heightM, consent: consent, consentNote: consentNote,
                               consentedAt: now, method: method, modelFile: "\(id)/\(src.lastPathComponent)", notes: notes, createdAt: now)
        lock.lock(); defer { lock.unlock() }
        var list = (try? Data(contentsOf: indexURL)).flatMap { d -> [ActorClone]? in let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601; return try? dec.decode([ActorClone].self, from: d) } ?? []
        list.append(clone)
        try write(list)
        return clone
    }

    /// Photos stored with a clone for Clone Cinema (portrait close-ups first, then other photos).
    public func photos(_ c: ActorClone) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder(for: c.id), includingPropertiesForKeys: nil)) ?? []
        let pics = files.filter { ["jpg", "jpeg", "heic", "png"].contains($0.pathExtension.lowercased()) && !$0.lastPathComponent.contains("texture") }
        return pics.sorted { a, b in
            let pa = a.lastPathComponent.hasPrefix("portrait"), pb = b.lastPathComponent.hasPrefix("portrait")
            return pa != pb ? pa : a.lastPathComponent < b.lastPathComponent
        }
    }

    /// Adds a photo (e.g. a front-facing portrait for Clone Cinema) to an existing clone.
    @discardableResult
    public func addPhoto(_ c: ActorClone, data: Data, name: String) throws -> URL {
        let url = folder(for: c.id).appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return url
    }

    public func remove(_ id: String) throws {
        lock.lock(); defer { lock.unlock() }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        var list = (try? Data(contentsOf: indexURL)).flatMap { try? dec.decode([ActorClone].self, from: $0) } ?? []
        guard list.contains(where: { $0.id == id }) else { throw CloneError.unknownClone(id) }
        list.removeAll { $0.id == id }
        try write(list)
        try? FileManager.default.removeItem(at: folder(for: id))
    }

    /// Casts clones into a world: `assignments` maps character index → clone id. Paths are stored relative to
    /// `relativeTo` (the app's Documents folder) so they survive app updates.
    public func cast(into r: inout WorldRecipe, assignments: [Int: String], relativeTo docs: URL) {
        let clones = Dictionary(uniqueKeysWithValues: all().map { ($0.id, $0) })
        for (i, id) in assignments where i < r.characters.count {
            guard let c = clones[id] else { continue }
            let full = modelURL(c).standardizedFileURL.path, base = docs.standardizedFileURL.path + "/"
            r.characters[i].scanFile = full.hasPrefix(base) ? String(full.dropFirst(base.count)) : full
            r.characters[i].heightM = c.heightM
            r.characters[i].name = c.name
            r.notes.append("\(c.name) is played by a consented digital clone (\(c.method.rawValue)).")
        }
    }
}
