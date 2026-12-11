#if canImport(SQLite3)
import Foundation
import SQLite3

// The least of SQLite the reader needs: open a copy read-only, run a statement with named
// parameters, take each value with its storage class, and register `origin_of`. Nothing
// here writes; the connection is opened read-only and `query_only`.

/// A value of a column with its storage class, as Python's `sqlite3` hands it over: NULL
/// is `None`, INTEGER an `int`, REAL a `float`, TEXT a `str`, BLOB `bytes`.
enum SQLValue: Sendable, Equatable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob([UInt8])
}

/// An error of SQLite, in its own words (`sqlite3_errmsg`), which are the words Python's
/// `sqlite3` raises with.
struct SQLiteError: Error, Sendable {
    let code: Int32
    let message: String
}

/// What Python's `sqlite3` makes of a user-defined function that raised.
let functionRaised = "user-defined function raised exception"

final class SQLiteDatabase {
    private let handle: OpaquePointer

    /// The database at `path`, read-only. Like Python's `connect`, opening reads nothing: a
    /// file that is not a database is refused by the first statement.
    init(readOnly path: String) throws(SQLiteError) {
        var db: OpaquePointer?
        let rc = sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil)
        guard rc == SQLITE_OK, let db else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "out of memory"
            sqlite3_close_v2(db)
            throw SQLiteError(code: rc, message: message)
        }
        handle = db
    }

    deinit { sqlite3_close_v2(handle) }

    /// Every row of `sql`, each value with its storage class. `parameters` are bound by
    /// name, without the colon: an `Int64` as INTEGER and a `Double` as REAL, as Python
    /// binds an `int` and a `float`.
    func rows(_ sql: String, _ parameters: [String: SQLValue] = [:]) throws(SQLiteError) -> [[SQLValue]] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw failure()
        }
        defer { sqlite3_finalize(stmt) }
        let count = sqlite3_bind_parameter_count(stmt)
        if count > 0 {
            for i in 1...count {
                guard let raw = sqlite3_bind_parameter_name(stmt, i) else { continue }
                let name = String(String(cString: raw).dropFirst())
                guard let value = parameters[name] else {
                    throw SQLiteError(code: SQLITE_RANGE,
                                      message: "You did not supply a value for binding parameter :\(name).")
                }
                let rc: Int32
                switch value {
                case .null: rc = sqlite3_bind_null(stmt, i)
                case .integer(let n): rc = sqlite3_bind_int64(stmt, i, n)
                case .real(let x): rc = sqlite3_bind_double(stmt, i, x)
                case .text(let s): rc = sqlite3_bind_text(stmt, i, s, -1, transient)
                case .blob(let b):
                    rc = b.withUnsafeBytes { sqlite3_bind_blob(stmt, i, $0.baseAddress, Int32(b.count), transient) }
                }
                guard rc == SQLITE_OK else { throw failure() }
            }
        }
        var out: [[SQLValue]] = []
        let columns = sqlite3_column_count(stmt)
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw failure() }
            var row: [SQLValue] = []
            row.reserveCapacity(Int(columns))
            for c in 0..<columns { row.append(Self.value(stmt, c)) }
            out.append(row)
        }
        return out
    }

    /// The names of a table's columns (`PRAGMA table_info`): none for a table that is not
    /// there.
    func columns(of table: String) throws(SQLiteError) -> Set<String> {
        var names = Set<String>()
        for row in try rows("PRAGMA table_info(\(table))") {
            if case .text(let name) = row[1] { names.insert(name) }
        }
        return names
    }

    /// `con.create_function("origin_of", 2, origin_of)`: Python's `origin_of` in SQL, raising
    /// where Python's would.
    func registerOriginOf() throws(SQLiteError) {
        let rc = sqlite3_create_function_v2(
            handle, "origin_of", 2, SQLITE_UTF8, nil,
            { context, argc, argv in
                guard let context, let argv, argc == 2 else { return }
                do {
                    let origin = try PythonOrigin.of(SQLiteDatabase.value(argv[0]),
                                                     captured: SQLiteDatabase.value(argv[1]))
                    sqlite3_result_text(context, origin.rawValue, -1, transient)
                } catch {
                    sqlite3_result_error(context, functionRaised, -1)
                }
            }, nil, nil, nil)
        guard rc == SQLITE_OK else { throw failure() }
    }

    private func failure() -> SQLiteError {
        SQLiteError(code: sqlite3_errcode(handle), message: String(cString: sqlite3_errmsg(handle)))
    }

    private static func value(_ stmt: OpaquePointer, _ c: Int32) -> SQLValue {
        switch sqlite3_column_type(stmt, c) {
        case SQLITE_INTEGER: return .integer(sqlite3_column_int64(stmt, c))
        case SQLITE_FLOAT: return .real(sqlite3_column_double(stmt, c))
        case SQLITE_TEXT:
            let n = Int(sqlite3_column_bytes(stmt, c))
            guard let p = sqlite3_column_text(stmt, c) else { return .text("") }
            return .text(String(decoding: UnsafeBufferPointer(start: p, count: n), as: UTF8.self))
        case SQLITE_BLOB:
            let n = Int(sqlite3_column_bytes(stmt, c))
            guard let p = sqlite3_column_blob(stmt, c) else { return .blob([]) }
            return .blob(Array(UnsafeRawBufferPointer(start: p, count: n)))
        default: return .null
        }
    }

    fileprivate static func value(_ v: OpaquePointer?) -> SQLValue {
        switch sqlite3_value_type(v) {
        case SQLITE_INTEGER: return .integer(sqlite3_value_int64(v))
        case SQLITE_FLOAT: return .real(sqlite3_value_double(v))
        case SQLITE_TEXT:
            let n = Int(sqlite3_value_bytes(v))
            guard let p = sqlite3_value_text(v) else { return .text("") }
            return .text(String(decoding: UnsafeBufferPointer(start: p, count: n), as: UTF8.self))
        case SQLITE_BLOB:
            let n = Int(sqlite3_value_bytes(v))
            guard let p = sqlite3_value_blob(v) else { return .blob([]) }
            return .blob(Array(UnsafeRawBufferPointer(start: p, count: n)))
        default: return .null
        }
    }
}

/// `SQLITE_TRANSIENT`: SQLite copies the text before the call returns. A macro Swift does
/// not import.
private var transient: sqlite3_destructor_type { unsafeBitCast(-1, to: sqlite3_destructor_type.self) }
#endif
