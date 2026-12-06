import Foundation

/// Every outbound connection JARVIS could make must pass through this gate.
/// Default policy: production is fully offline. Only two classes of traffic can ever be allowed:
///   1. The owner's paired companion computer on the local network (private address ranges only).
///   2. A download the owner explicitly authorised (model weights, dependency, update), one host at a time.
/// Cloud AI providers are never on any allow list; the gate refuses rather than redirecting.
public final class NetworkGate: @unchecked Sendable {
    public enum Purpose: String, Codable, Sendable { case companionProcessing, authorisedDownload, updateCheck }
    public enum Decision: Equatable, Sendable { case allowed, denied(String) }

    private let store: ProjectStore?
    private let lock = NSLock()
    public private(set) var airplaneMode: Bool
    private var authorisedDownloads: Set<String> = []
    private var pairedCompanions: Set<String> = []

    public init(store: ProjectStore?, airplaneMode: Bool = true) { self.store = store; self.airplaneMode = airplaneMode }

    public func setAirplaneMode(_ on: Bool) { lock.lock(); airplaneMode = on; lock.unlock() }
    public func authoriseDownload(host: String) { lock.lock(); authorisedDownloads.insert(host.lowercased()); lock.unlock() }
    public func revokeDownloads() { lock.lock(); authorisedDownloads.removeAll(); lock.unlock() }
    public func pairCompanion(host: String) throws {
        guard Self.isPrivateHost(host) else { throw GateError.notPrivate(host) }
        lock.lock(); pairedCompanions.insert(host.lowercased()); lock.unlock()
    }

    public enum GateError: Error, Equatable { case notPrivate(String), denied(String) }

    public func evaluate(host rawHost: String, purpose: Purpose) -> Decision {
        let host = rawHost.lowercased()
        lock.lock(); defer { lock.unlock() }
        let decision: Decision
        if Self.isPrivateHost(host) {
            decision = (purpose == .companionProcessing && pairedCompanions.contains(host)) ? .allowed
                : .denied("local host \(host) is not a paired companion")
        } else if airplaneMode {
            decision = .denied("offline production mode: external network disabled")
        } else if purpose == .authorisedDownload && authorisedDownloads.contains(host) {
            decision = .allowed
        } else {
            decision = .denied("no explicit owner authorisation for \(host) (\(purpose.rawValue))")
        }
        audit(host: host, purpose: purpose, decision: decision)
        return decision
    }

    public func require(host: String, purpose: Purpose) throws {
        if case .denied(let why) = evaluate(host: host, purpose: purpose) { throw GateError.denied(why) }
    }

    private func audit(host: String, purpose: Purpose, decision: Decision) {
        let allowed: Bool, reason: String
        switch decision { case .allowed: allowed = true; reason = "allowed"; case .denied(let r): allowed = false; reason = r }
        _ = try? store?.db.run("INSERT INTO network_audit(at,host,purpose,allowed,reason) VALUES(?,?,?,?,?)",
                               [.real(Date().timeIntervalSince1970), .text(host), .text(purpose.rawValue), .integer(allowed ? 1 : 0), .text(reason)])
    }

    /// Hosts that ever received an allowed request (for the privacy report).
    public func allowedHostsLog() throws -> [String] {
        try store?.db.query("SELECT DISTINCT host FROM network_audit WHERE allowed=1").compactMap { $0["host"]?.stringValue } ?? []
    }

    public static func isPrivateHost(_ host: String) -> Bool {
        let h = host.lowercased()
        if h == "localhost" || h.hasSuffix(".local") { return true }
        let parts = h.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4, parts.allSatisfy({ (0...255).contains($0) }) else { return false }
        switch (parts[0], parts[1]) {
        case (10, _), (127, _): return true
        case (192, 168): return true
        case (172, 16...31): return true
        case (169, 254): return true
        default: return false
        }
    }
}
