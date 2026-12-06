import Foundation

/// Capability packs let J.A.R.V.I.S. gain abilities after installation without a new app build: skills (Skill Forge
/// workflows over built-in tools), world templates, asset/SFX presets and model descriptors. Packs are DATA — iOS does
/// not allow downloading new executable code — so anything needing new native code is routed to an app update build.
public struct PackFile: Codable, Equatable, Sendable {
    public enum Role: String, Codable, Sendable { case skill, worldTemplate, asset, sfxPreset, imageModel, document }
    public var path: String          // install path inside the pack folder
    public var url: String?          // download URL (nil for packs authored on device)
    public var sha256: String
    public var bytes: Int
    public var role: Role
    public init(path: String, url: String?, sha256: String, bytes: Int, role: Role) { self.path = path; self.url = url; self.sha256 = sha256; self.bytes = bytes; self.role = role }
}

public struct CapabilityPack: Codable, Equatable, Sendable {
    public var id: String
    public var version: String
    public var title: String
    public var summary: String
    public var provides: [String]
    public var minAppVersion: String
    public var license: String
    public var author: String               // "ZMF Hollywood Studios", "J.A.R.V.I.S. (on device)", …
    public var files: [PackFile]
    public init(id: String, version: String, title: String, summary: String, provides: [String], minAppVersion: String = "0.2.0", license: String,
                author: String, files: [PackFile]) {
        self.id = id; self.version = version; self.title = title; self.summary = summary; self.provides = provides; self.minAppVersion = minAppVersion
        self.license = license; self.author = author; self.files = files
    }
    public var totalBytes: Int { files.reduce(0) { $0 + $1.bytes } }
}

public struct PackCatalog: Codable, Sendable {
    public var schema: Int; public var packs: [CapabilityPack]; public var appUpdates: [String: String]?
    public init(schema: Int, packs: [CapabilityPack], appUpdates: [String: String]? = nil) { self.schema = schema; self.packs = packs; self.appUpdates = appUpdates }
}

public struct InstalledPack: StoredRecord {
    public static let kind = "pack"
    public static let scope = "capabilities"
    public var id: String           // pack id
    public var projectID: String
    public var pack: CapabilityPack
    public var installedAt: Date
    public var skillIDs: [String]
}

public struct WorldTemplate: Codable, Equatable, Sendable {
    public var id: String; public var title: String; public var keywords: [String]; public var recipe: WorldRecipe
    public init(id: String, title: String, keywords: [String], recipe: WorldRecipe) { self.id = id; self.title = title; self.keywords = keywords; self.recipe = recipe }
}

public enum PackError: Error, CustomStringConvertible, Equatable {
    case checksumMismatch(String), appTooOld(String), missingURL(String), badFile(String)
    public var description: String {
        switch self {
        case .checksumMismatch(let f): return "Checksum mismatch for \(f) — nothing was installed."
        case .appTooOld(let v): return "This pack needs app version \(v) or newer — build an update first."
        case .missingURL(let f): return "No download URL for \(f)."
        case .badFile(let f): return "\(f) is not a valid pack file."
        }
    }
}

public final class PackManager {
    let store: ProjectStore
    let forge: SkillForge?
    public let root: URL
    public let appVersion: String

    public init(store: ProjectStore, forge: SkillForge?, root: URL, appVersion: String) {
        self.store = store; self.forge = forge; self.root = root; self.appVersion = appVersion
    }

    static func versionAtLeast(_ a: String, _ b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) { let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0; if p != q { return p > q } }
        return true
    }

    public func installed() throws -> [InstalledPack] { try store.all(InstalledPack.self, projectID: InstalledPack.scope) }
    public func isInstalled(_ id: String) throws -> Bool { try installed().contains { $0.id == id } }

    /// Downloads (via `fetch`), verifies every file's SHA-256 BEFORE writing anything, then installs atomically.
    /// Skills are added as drafts, validated by Skill Forge, and stay inactive until the owner approves them.
    @discardableResult
    public func install(_ pack: CapabilityPack, contents provided: [String: Data] = [:], fetch: (URL) throws -> Data = { try Data(contentsOf: $0) }) throws -> InstalledPack {
        guard Self.versionAtLeast(appVersion, pack.minAppVersion) else { throw PackError.appTooOld(pack.minAppVersion) }
        var payload: [String: Data] = [:]
        for f in pack.files {
            let data: Data
            if let d = provided[f.path] { data = d }
            else { guard let s = f.url, let u = URL(string: s) else { throw PackError.missingURL(f.path) }; data = try fetch(u) }
            guard SHA256.hex(data) == f.sha256.lowercased() else { throw PackError.checksumMismatch(f.path) }
            payload[f.path] = data
        }
        let dir = root.appendingPathComponent(pack.id, isDirectory: true)
        let staging = root.appendingPathComponent(".staging-\(pack.id)", isDirectory: true)
        try? FileManager.default.removeItem(at: staging)
        for (path, data) in payload {
            let u = staging.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: u)
        }
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: staging, to: dir)
        var skillIDs: [String] = []
        if let forge {
            for f in pack.files where f.role == .skill {
                guard var m = try? JSONDecoder().decode(SkillManifest.self, from: payload[f.path]!) else { throw PackError.badFile(f.path) }
                if case .sourceProposal = m.implementation { m.status = .requiresSignedBuild } else { m.status = .draft }
                m.createdBy = "pack:\(pack.id)"
                try forge.put(m)
                if m.status == .draft, let report = try? forge.test(m), report.passed { m.status = .validated; try forge.put(m) }
                skillIDs.append(m.skillID)
            }
        }
        for f in pack.files where f.role == .worldTemplate {
            guard (try? JSONDecoder().decode(WorldTemplate.self, from: payload[f.path]!)) != nil else { throw PackError.badFile(f.path) }
        }
        let rec = InstalledPack(id: pack.id, projectID: InstalledPack.scope, pack: pack, installedAt: Date(), skillIDs: skillIDs)
        try store.save(rec)
        return rec
    }

    public func uninstall(_ id: String) throws {
        try? FileManager.default.removeItem(at: root.appendingPathComponent(id, isDirectory: true))
        try store.delete(InstalledPack.self, id: id)
    }

    public func worldTemplates() throws -> [WorldTemplate] {
        var out: [WorldTemplate] = []
        for p in try installed() {
            for f in p.pack.files where f.role == .worldTemplate {
                if let d = try? Data(contentsOf: root.appendingPathComponent(p.id).appendingPathComponent(f.path)),
                   let t = try? JSONDecoder().decode(WorldTemplate.self, from: d) { out.append(t) }
            }
        }
        return out
    }

    /// Picks the best installed template for a prompt (keyword overlap), if any.
    public func template(for prompt: String) throws -> WorldTemplate? {
        let words = Set(prompt.lowercased().split { !$0.isLetter }.map(String.init))
        return try worldTemplates().map { t in (t, t.keywords.filter { words.contains($0.lowercased()) }.count) }.filter { $0.1 > 0 }.max { $0.1 < $1.1 }?.0
    }

    /// J.A.R.V.I.S. authors a new pack on device from a world it planned (e.g. "add a volcano world"), so the ability
    /// persists and can be reused, versioned and shared.
    @discardableResult
    public func authorWorldTemplate(title: String, keywords: [String], recipe: WorldRecipe) throws -> InstalledPack {
        let id = "jarvis-world-" + title.lowercased().filter { $0.isLetter || $0.isNumber }.prefix(30)
        let t = WorldTemplate(id: String(id), title: title, keywords: keywords.map { $0.lowercased() }, recipe: recipe)
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
        let data = try enc.encode(t)
        let pack = CapabilityPack(id: String(id), version: "1.0.\(Int(Date().timeIntervalSince1970) % 100000)", title: "World: \(title)", summary: "Authored on device by J.A.R.V.I.S.",
                                  provides: ["world.template.\(id)"], license: "Owner", author: "J.A.R.V.I.S. (on device)",
                                  files: [PackFile(path: "template.json", url: nil, sha256: SHA256.hex(data), bytes: data.count, role: .worldTemplate)])
        return try install(pack, contents: ["template.json": data])
    }
}

/// Decides how J.A.R.V.I.S. obtains a capability it does not have yet.
public enum UpgradeAdvisor {
    public enum Path: Equatable, Sendable {
        case available(String)                       // already installed & active
        case composeWithSkillForge                   // can be built on device from existing tools
        case installPack(String)                     // a catalog pack provides it
        case needsAppUpdate(String)                  // requires new native code → cloud build (GitHub Actions) + re-sign
        case needsHardware(String)                   // beyond this device; e.g. needs a desktop GPU companion
    }
    public static let hardwareBound: [String: String] = [
        "video.generate.photoreal.fullbody": "Photoreal full-body video generation needs a desktop GPU with ~12–24 GB VRAM (optional Windows companion).",
        "voice.clone.neural": "Neural voice cloning beyond Apple Personal Voice needs the optional companion.",
    ]
    public static func resolve(capability: String, forge: SkillForge?, catalog: PackCatalog?, canCompose: Bool = false) -> Path {
        if let f = forge, let a = try? f.analyse(requiredCapabilities: [capability]), let s = a.available[capability] { return .available(s) }
        if let p = catalog?.packs.first(where: { $0.provides.contains(capability) }) { return .installPack(p.id) }
        if let h = hardwareBound[capability] { return .needsHardware(h) }
        if canCompose { return .composeWithSkillForge }
        return .needsAppUpdate("No pack or tool chain provides '\(capability)'. It needs new native code: J.A.R.V.I.S. can draft the change, the cloud builder compiles a new IPA, and you re-sign it with Signulous.")
    }
}
