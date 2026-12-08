import Foundation

/// Long-term and project memory: facts, decisions, scene summaries and character notes, retrieved with BM25
/// so feature-length work fits a small model's context window.
public struct MemoryItem: StoredRecord {
    public static let kind = "memory"
    public static let globalScope = "memory-global"
    public enum Kind: String, Codable, Sendable { case fact, decision, sceneSummary, character, universe, preference }
    public var id: String
    public var projectID: String
    public var kind: Kind
    public var text: String
    public var tags: [String]
    public var createdAt: Date
    public init(projectID: String, kind: Kind, text: String, tags: [String] = []) {
        id = newID("mem"); self.projectID = projectID; self.kind = kind; self.text = text; self.tags = tags; createdAt = Date()
    }
}

public final class ProductionMemory {
    let store: ProjectStore
    public init(store: ProjectStore) { self.store = store }

    @discardableResult
    public func remember(_ text: String, kind: MemoryItem.Kind, projectID: String?, tags: [String] = []) throws -> MemoryItem {
        let m = MemoryItem(projectID: projectID ?? MemoryItem.globalScope, kind: kind, text: text, tags: tags)
        try store.save(m); return m
    }

    static func tokens(_ s: String) -> [String] {
        let stop: Set<String> = ["the", "a", "an", "and", "or", "of", "to", "in", "on", "is", "it", "his", "her", "for", "with", "at", "as", "be", "that", "this"]
        return s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 1 && !stop.contains($0) }
    }

    /// BM25 over the project's memories plus global memories.
    public func recall(_ query: String, projectID: String?, limit: Int = 8, kinds: Set<MemoryItem.Kind>? = nil) throws -> [MemoryItem] {
        var items = try store.all(MemoryItem.self, projectID: MemoryItem.globalScope)
        if let p = projectID { items += try store.all(MemoryItem.self, projectID: p) }
        if let k = kinds { items = items.filter { k.contains($0.kind) } }
        guard !items.isEmpty else { return [] }
        let docs = items.map { Self.tokens($0.text + " " + $0.tags.joined(separator: " ")) }
        let avg = Double(docs.map(\.count).reduce(0, +)) / Double(docs.count)
        var df: [String: Int] = [:]
        for d in docs { for t in Set(d) { df[t, default: 0] += 1 } }
        let q = Self.tokens(query), N = Double(docs.count)
        let scored = items.indices.map { i -> (Int, Double) in
            var tf: [String: Int] = [:]; for t in docs[i] { tf[t, default: 0] += 1 }
            var s = 0.0
            for t in q {
                guard let f = tf[t] else { continue }
                let idf = log(1 + (N - Double(df[t]!) + 0.5) / (Double(df[t]!) + 0.5))
                s += idf * Double(f) * 2.2 / (Double(f) + 1.2 * (0.25 + 0.75 * Double(docs[i].count) / max(1, avg)))
            }
            return (i, s)
        }
        return scored.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }.prefix(limit).map { items[$0.0] }
    }

    /// Extractive summary used when no model is available: first action sentence + key dialogue.
    public static func summarise(scene: String, maxWords: Int = 60) -> String {
        let sp = FountainParser.parse(scene)
        var parts: [String] = [], speaker = ""
        for el in sp.elements {
            switch el {
            case .sceneHeading(let h, _): parts.append(h)
            case .action(let a): if parts.count < 3 { parts.append(String(a.split(separator: ".").first ?? "")) }
            case .character(let n, _, _): speaker = n
            case .dialogue(let d): if parts.count < 5 { parts.append("\(speaker): \(d.split(separator: ".").first ?? "")") }
            default: break
            }
        }
        return parts.joined(separator: " / ").split(separator: " ").prefix(maxWords).joined(separator: " ")
    }
}

/// Bridges async model calls into synchronous, checkpointed job steps.
public func runBlocking<T: Sendable>(_ body: @escaping @Sendable () async throws -> T) throws -> T {
    let box = ResultBox<T>(), sem = DispatchSemaphore(value: 0)
    Task.detached { do { box.result = .success(try await body()) } catch { box.result = .failure(error) }; sem.signal() }
    sem.wait()
    return try box.result!.get()
}

final class ResultBox<T>: @unchecked Sendable { var result: Result<T, Error>?; init() {} }
