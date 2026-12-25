import CSQLite
import Darwin
import Foundation

enum SQLiteValue: Equatable, Sendable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)

    static func optional(_ value: String?) -> Self { value.map(Self.text) ?? .null }
    static func optional(_ value: UUID?) -> Self { value.map { .text($0.uuidString) } ?? .null }
    static func optional(_ value: Int64?) -> Self { value.map(Self.integer) ?? .null }
    static func optional(_ value: Double?) -> Self { value.map(Self.real) ?? .null }
    static func boolean(_ value: Bool) -> Self { .integer(value ? 1 : 0) }
}

struct SQLiteFailure: Error, LocalizedError {
    let code: Int32
    let message: String

    var errorDescription: String? { "SQLite (\(code)): \(message)" }
}

struct SQLiteRow {
    let values: [String: SQLiteValue]

    func string(_ name: String) throws -> String {
        guard case .text(let value) = values[name] else { throw LibraryError.invalidStoredValue(name) }
        return value
    }

    func integer(_ name: String) throws -> Int64 {
        guard case .integer(let value) = values[name] else { throw LibraryError.invalidStoredValue(name) }
        return value
    }

    func uuid(_ name: String) throws -> UUID {
        guard let value = UUID(uuidString: try string(name)) else { throw LibraryError.invalidStoredValue(name) }
        return value
    }

    func optionalString(_ name: String) throws -> String? {
        values[name] == .null ? nil : try string(name)
    }

    func optionalUUID(_ name: String) throws -> UUID? {
        values[name] == .null ? nil : try uuid(name)
    }

    func optionalInteger(_ name: String) throws -> Int64? {
        values[name] == .null ? nil : try integer(name)
    }

    func optionalDouble(_ name: String) throws -> Double? {
        switch values[name] {
        case .null: return nil
        case .integer(let value): return Double(value)
        case .real(let value): return value
        default: throw LibraryError.invalidStoredValue(name)
        }
    }

    func enumValue<T: RawRepresentable>(_ name: String, as type: T.Type) throws -> T where T.RawValue == String {
        guard let result = T(rawValue: try string(name)) else { throw LibraryError.invalidStoredValue(name) }
        return result
    }

    func metadata() throws -> RecordMetadata {
        let deletedAt: Date?
        if values["deleted_at"] == .null { deletedAt = nil }
        else { deletedAt = try RecordTimestamp.decode(string("deleted_at")) }
        return try RecordMetadata(
            createdAt: RecordTimestamp.decode(string("created_at")),
            updatedAt: RecordTimestamp.decode(string("updated_at")),
            revision: integer("revision"), originDeviceID: uuid("origin_device_id"), deletedAt: deletedAt
        )
    }
}

/// A row added, changed or deleted, as SQLite itself reports it.
struct SQLiteChange { let number: Int64; let table: String; let row: Int64; let isDeletion: Bool }

/// The rows changed through one connection, for the tables asked for. Whoever keeps something read from them remembers
/// `last` and asks later what came after it.
final class SQLiteChangeLog {
    /// Every change counts, whatever its table: compared with SQLite's own count, it shows that none went unreported.
    private(set) var last: Int64 = 0
    var tables: Set<String> = [] { didSet { changes = []; forgotten = last } }
    private var changes: [SQLiteChange] = [], forgotten: Int64 = 0
    private var lastByTable: [String: Int64] = [:]
    /// Past an import it is quicker to read everything again.
    private static let most = 20_000

    fileprivate func note(_ table: UnsafePointer<CChar>?, row: Int64, isDeletion: Bool) {
        last += 1
        guard let table else { return }
        let name = String(cString: table); lastByTable[name] = last
        guard tables.contains(name) else { return }
        if changes.count >= Self.most { changes = []; forgotten = last }
        else { changes.append(SQLiteChange(number: last, table: name, row: row, isDeletion: isDeletion)) }
    }
    /// Nil when some of them are no longer known.
    func since(_ number: Int64) -> [SQLiteChange]? {
        guard number >= forgotten else { return nil }
        var start = changes.endIndex
        while start > 0, changes[start - 1].number > number { start -= 1 }
        return Array(changes[start...])
    }
    /// The last change in any of these.
    func last(in tables: [String]) -> Int64 { tables.compactMap { lastByTable[$0] }.max() ?? 0 }
    /// Those up to `number` are not asked for any more.
    func forget(through number: Int64) {
        guard number > forgotten else { return }
        changes.removeAll { $0.number <= number }; forgotten = number
    }
}

/// Confined to LibraryStore's actor. No UI or caller may share the connection across threads.
final class SQLiteConnection {
    private var handle: OpaquePointer?
    let log = SQLiteChangeLog()

    init(url: URL, readOnly: Bool = false) throws {
        var opened: OpaquePointer?
        let flags = (readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE) | SQLITE_OPEN_FULLMUTEX
        let result = sqlite3_open_v2(url.path, &opened, flags, nil)
        guard result == SQLITE_OK, let opened else {
            let message = opened.map { String(cString: sqlite3_errmsg($0)) } ?? "Unable to open database."
            if let opened { sqlite3_close_v2(opened) }
            throw SQLiteFailure(code: result, message: message)
        }
        handle = opened
        sqlite3_extended_result_codes(opened, 1)
        sqlite3_busy_timeout(opened, 5_000)
        // The log lives as long as this connection, which closes the handle before it goes.
        sqlite3_update_hook(opened, { log, operation, _, table, row in
            guard let log else { return }
            Unmanaged<SQLiteChangeLog>.fromOpaque(log).takeUnretainedValue().note(table, row: row, isDeletion: operation == SQLITE_DELETE)
        }, Unmanaged.passUnretained(log).toOpaque())
        do {
            try execute("PRAGMA foreign_keys = ON")
            try execute("PRAGMA trusted_schema = OFF")
            if !readOnly { try execute("PRAGMA synchronous = FULL") }
        } catch {
            sqlite3_close_v2(opened)
            handle = nil
            throw error
        }
    }

    deinit { if let handle { sqlite3_close_v2(handle) } }

    var changedRowCount: Int { handle.map { Int(sqlite3_changes($0)) } ?? 0 }
    /// Rows changed through this connection since it opened; grows with every write and never goes back.
    var totalChanges: Int64 { handle.map { sqlite3_total_changes64($0) } ?? 0 }
    /// Something is being written that may still be taken back.
    var isWriting: Bool { handle.map { sqlite3_txn_state($0, "main") == SQLITE_TXN_WRITE } ?? false }

    /// SQLite's online backup API includes committed WAL state; never copy the live DB file.
    func snapshot(to url: URL) throws {
        guard let handle else { throw LibraryError.closed }
        var destination: OpaquePointer?
        let opened = sqlite3_open_v2(url.path, &destination, SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil)
        guard opened == SQLITE_OK, let destination else {
            if let destination { sqlite3_close_v2(destination) }; throw failure(opened)
        }
        var destinationIsOpen = true
        defer { if destinationIsOpen { sqlite3_close_v2(destination) } }
        guard let backup = sqlite3_backup_init(destination, "main", handle, "main") else {
            throw SQLiteFailure(code: sqlite3_errcode(destination), message: String(cString: sqlite3_errmsg(destination)))
        }
        var finished = false
        defer { if !finished { sqlite3_backup_finish(backup) } }
        var busyAttempts = 0
        while true {
            try Task.checkCancellation()
            let code = sqlite3_backup_step(backup, 128)
            if code == SQLITE_DONE { break }
            if code == SQLITE_OK { continue }
            if (code == SQLITE_BUSY || code == SQLITE_LOCKED) && busyAttempts < 100 {
                busyAttempts += 1; usleep(20_000); continue
            }
            throw SQLiteFailure(code: code, message: String(cString: sqlite3_errmsg(destination)))
        }
        let result = sqlite3_backup_finish(backup); finished = true
        guard result == SQLITE_OK else { throw SQLiteFailure(code: result, message: String(cString: sqlite3_errmsg(destination))) }
        // Reopen the copied database so the pager reads the snapshot's journal mode.
        // The original destination connection can retain its pre-backup mode in memory.
        guard sqlite3_close(destination) == SQLITE_OK else { throw LibraryBackupError.changed }
        destinationIsOpen = false
        let normalized = try SQLiteConnection(url: url)
        do {
            guard try normalized.query("PRAGMA journal_mode=DELETE").first?.string("journal_mode") == "delete" else { throw LibraryBackupError.changed }
            try normalized.close()
        } catch { try? normalized.close(); throw error }
    }

    func close() throws {
        guard let handle else { return }
        let result = sqlite3_close(handle)
        guard result == SQLITE_OK else { throw failure(result) }
        self.handle = nil
    }

    private func failure(_ code: Int32) -> SQLiteFailure {
        SQLiteFailure(code: code, message: handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Closed database.")
    }

    private func prepare(_ sql: String, bindings: [SQLiteValue]) throws -> OpaquePointer {
        guard let handle else { throw LibraryError.closed }
        var statement: OpaquePointer?
        let result = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard result == SQLITE_OK, let statement else { throw failure(result) }
        do {
            guard sqlite3_bind_parameter_count(statement) == bindings.count else {
                throw SQLiteFailure(code: SQLITE_MISUSE, message: "Incorrect parameter count.")
            }
            for (offset, value) in bindings.enumerated() {
                let index = Int32(offset + 1)
                let result: Int32
                switch value {
                case .null: result = sqlite3_bind_null(statement, index)
                case .integer(let value): result = sqlite3_bind_int64(statement, index, value)
                case .real(let value): result = sqlite3_bind_double(statement, index, value)
                case .text(let value):
                    result = value.withCString {
                        sqlite3_bind_text(statement, index, $0, Int32(value.utf8.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                    }
                }
                guard result == SQLITE_OK else { throw failure(result) }
            }
            return statement
        } catch {
            sqlite3_finalize(statement)
            throw error
        }
    }

    func execute(_ sql: String, _ bindings: [SQLiteValue] = []) throws {
        let statement = try prepare(sql, bindings: bindings)
        defer { sqlite3_finalize(statement) }
        let result = sqlite3_step(statement)
        guard result == SQLITE_DONE else { throw failure(result) }
    }

    /// Reserved for trusted, source-controlled migration SQL. User values always use bound parameters.
    func executeScript(_ sql: String) throws {
        guard let handle else { throw LibraryError.closed }
        let result = sqlite3_exec(handle, sql, nil, nil, nil)
        guard result == SQLITE_OK else { throw failure(result) }
    }

    func query(_ sql: String, _ bindings: [SQLiteValue] = []) throws -> [SQLiteRow] {
        let statement = try prepare(sql, bindings: bindings)
        defer { sqlite3_finalize(statement) }
        var rows: [SQLiteRow] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { return rows }
            guard result == SQLITE_ROW else { throw failure(result) }
            var values: [String: SQLiteValue] = [:]
            for index in 0..<sqlite3_column_count(statement) {
                let name = String(cString: sqlite3_column_name(statement, index))
                switch sqlite3_column_type(statement, index) {
                case SQLITE_INTEGER: values[name] = .integer(sqlite3_column_int64(statement, index))
                case SQLITE_FLOAT: values[name] = .real(sqlite3_column_double(statement, index))
                case SQLITE_TEXT:
                    guard let bytes = sqlite3_column_text(statement, index) else { throw failure(SQLITE_CORRUPT) }
                    values[name] = .text(String(decoding: UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(statement, index))), as: UTF8.self))
                case SQLITE_NULL: values[name] = .null
                default: throw SQLiteFailure(code: SQLITE_MISMATCH, message: "Unexpected SQLite column type.")
                }
            }
            rows.append(SQLiteRow(values: values))
        }
    }

    func transaction<T>(_ operation: () throws -> T) throws -> T {
        try transaction(begin: "BEGIN IMMEDIATE TRANSACTION", operation)
    }

    func readTransaction<T>(_ operation: () throws -> T) throws -> T {
        try transaction(begin: "BEGIN DEFERRED TRANSACTION", operation)
    }

    private func transaction<T>(begin: String, _ operation: () throws -> T) throws -> T {
        guard let handle else { throw LibraryError.closed }
        guard sqlite3_get_autocommit(handle) != 0 else {
            throw SQLiteFailure(code: SQLITE_MISUSE, message: "Nested transactions are not supported.")
        }
        try execute(begin)
        do {
            let value = try operation()
            try execute("COMMIT")
            return value
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }
}
