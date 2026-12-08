import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif

/// Errors raised by the SQLite layer.
public struct DatabaseError: Error, CustomStringConvertible {
    public let message: String
    public let code: Int32
    public var description: String { "SQLite error \(code): \(message)" }
}

/// A bound SQL value.
public enum SQLValue: Equatable, Sendable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)

    public var stringValue: String? { if case .text(let s) = self { return s }; return nil }
    public var intValue: Int64? {
        switch self {
        case .integer(let i): return i
        case .real(let d): return Int64(d)
        default: return nil
        }
    }
    public var doubleValue: Double? {
        switch self {
        case .real(let d): return d
        case .integer(let i): return Double(i)
        default: return nil
        }
    }
    public var dataValue: Data? { if case .blob(let d) = self { return d }; return nil }
}

public typealias SQLRow = [String: SQLValue]

private let SQLITE_TRANSIENT_PTR = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Thin, synchronous SQLite wrapper. Writes use WAL journaling so a crash
/// (app killed, out of memory) never corrupts committed production data.
public final class Database: @unchecked Sendable {
    private var handle: OpaquePointer?
    private let lock = NSRecursiveLock()
    public let path: String

    public init(path: String) throws {
        self.path = path
        if path != ":memory:" {
            let dir = (path as NSString).deletingLastPathComponent
            if !dir.isEmpty { try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true) }
        }
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(path, &handle, flags, nil)
        guard rc == SQLITE_OK else {
            let msg = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            sqlite3_close(handle)
            throw DatabaseError(message: msg, code: rc)
        }
        sqlite3_busy_timeout(handle, 5000)
        try execute("PRAGMA journal_mode=WAL;")
        try execute("PRAGMA foreign_keys=ON;")
        try execute("PRAGMA synchronous=NORMAL;")
    }

    deinit { sqlite3_close_v2(handle) }

    private func error(_ rc: Int32) -> DatabaseError {
        DatabaseError(message: String(cString: sqlite3_errmsg(handle)), code: rc)
    }

    /// Execute one or more statements without results.
    public func execute(_ sql: String) throws {
        lock.lock(); defer { lock.unlock() }
        var err: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(handle, sql, nil, nil, &err)
        if rc != SQLITE_OK {
            let msg = err.map { String(cString: $0) } ?? "exec failed"
            sqlite3_free(err)
            throw DatabaseError(message: msg, code: rc)
        }
    }

    /// Run a parameterised statement that returns no rows.
    @discardableResult
    public func run(_ sql: String, _ params: [SQLValue] = []) throws -> Int64 {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare(sql, params)
        defer { sqlite3_finalize(stmt) }
        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_DONE || rc == SQLITE_ROW else { throw error(rc) }
        return sqlite3_last_insert_rowid(handle)
    }

    /// Run a query and return all rows.
    public func query(_ sql: String, _ params: [SQLValue] = []) throws -> [SQLRow] {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare(sql, params)
        defer { sqlite3_finalize(stmt) }
        var rows: [SQLRow] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw error(rc) }
            var row: SQLRow = [:]
            for i in 0..<sqlite3_column_count(stmt) {
                let name = String(cString: sqlite3_column_name(stmt, i))
                switch sqlite3_column_type(stmt, i) {
                case SQLITE_INTEGER: row[name] = .integer(sqlite3_column_int64(stmt, i))
                case SQLITE_FLOAT: row[name] = .real(sqlite3_column_double(stmt, i))
                case SQLITE_TEXT: row[name] = .text(String(cString: sqlite3_column_text(stmt, i)))
                case SQLITE_BLOB:
                    let n = Int(sqlite3_column_bytes(stmt, i))
                    if let p = sqlite3_column_blob(stmt, i), n > 0 { row[name] = .blob(Data(bytes: p, count: n)) } else { row[name] = .blob(Data()) }
                default: row[name] = .null
                }
            }
            rows.append(row)
        }
        return rows
    }

    private var transactionDepth = 0

    /// Atomic block. Re-entrant: nested calls become SAVEPOINTs inside the outer transaction.
    public func transaction<T>(_ body: () throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        let depth = transactionDepth
        let savepoint = "sp\(depth)"
        try execute(depth == 0 ? "BEGIN IMMEDIATE;" : "SAVEPOINT \(savepoint);")
        transactionDepth += 1
        defer { transactionDepth -= 1 }
        do {
            let result = try body()
            try execute(depth == 0 ? "COMMIT;" : "RELEASE \(savepoint);")
            return result
        } catch {
            if depth == 0 { try? execute("ROLLBACK;") } else { try? execute("ROLLBACK TO \(savepoint); RELEASE \(savepoint);") }
            throw error
        }
    }

    public var changes: Int { Int(sqlite3_changes(handle)) }

    private func prepare(_ sql: String, _ params: [SQLValue]) throws -> OpaquePointer? {
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK else { throw error(rc) }
        for (idx, p) in params.enumerated() {
            let i = Int32(idx + 1)
            let brc: Int32
            switch p {
            case .null: brc = sqlite3_bind_null(stmt, i)
            case .integer(let v): brc = sqlite3_bind_int64(stmt, i, v)
            case .real(let v): brc = sqlite3_bind_double(stmt, i, v)
            case .text(let v): brc = sqlite3_bind_text(stmt, i, v, -1, SQLITE_TRANSIENT_PTR)
            case .blob(let v):
                brc = v.withUnsafeBytes { buf in
                    sqlite3_bind_blob(stmt, i, buf.baseAddress, Int32(v.count), SQLITE_TRANSIENT_PTR)
                }
            }
            if brc != SQLITE_OK { sqlite3_finalize(stmt); throw error(brc) }
        }
        return stmt
    }
}
