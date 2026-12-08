// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import SQLite3
import Synchronization

/// A value stored in, or read from, an SQLite database.
public enum SQLiteValue: Equatable, Sendable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)
}

/// A thin wrapper around one SQLite connection.
///
/// The connection is opened in serialized mode and every statement is run while a mutex is held, so the class can be
/// shared across threads.
public final class SQLiteDatabase: @unchecked Sendable {
    public enum SQLiteError: Error {
        case open(String)
        case prepare(String)
        case step(String)
    }

    private static var transient: sqlite3_destructor_type {
        unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    }

    private let handle: Mutex<OpaquePointer>

    /// Open an existing database at `path`, creating it when it does not exist.
    public init(path: URL) throws {
        var database: OpaquePointer?
        let result: Int32 = sqlite3_open_v2(
            path.path(percentEncoded: false),
            &database,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
            nil
        )
        guard result == SQLITE_OK, let database else {
            let message: String = database.map { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 failed with code \(result)"
            sqlite3_close(database)
            throw SQLiteError.open(message)
        }
        sqlite3_busy_timeout(database, 5_000)
        handle = Mutex(database)
        let mode: [[SQLiteValue]]? = try? query("PRAGMA journal_mode=WAL")
        if case .text("wal")? = mode?.first?.first {
            _ = try? query("PRAGMA synchronous=NORMAL")
        }
    }

    deinit {
        let database: OpaquePointer = handle.withLock { $0 }
        sqlite3_close(database)
    }

    /// Run a statement that returns no rows.
    public func execute(_ sql: String) throws {
        try handle.withLock { database in
            let statement: OpaquePointer = try Self.prepare(sql, database: database)
            defer { sqlite3_finalize(statement) }
            guard sqlite3_step(statement) == SQLITE_DONE else {
                throw SQLiteError.step(String(cString: sqlite3_errmsg(database)))
            }
        }
    }

    /// Run a statement and return its rows, binding `values` to its parameters.
    public func query(_ sql: String, _ values: [SQLiteValue] = []) throws -> [[SQLiteValue]] {
        try handle.withLock { database in
            let statement: OpaquePointer = try Self.prepare(sql, database: database)
            defer { sqlite3_finalize(statement) }
            try Self.bind(values, to: statement, database: database)
            var rows: [[SQLiteValue]] = []
            while true {
                switch sqlite3_step(statement) {
                case SQLITE_ROW:
                    rows.append((0..<sqlite3_column_count(statement)).map { Self.value(in: statement, column: $0) })
                case SQLITE_DONE:
                    return rows
                default:
                    throw SQLiteError.step(String(cString: sqlite3_errmsg(database)))
                }
            }
        }
    }

    /// Run `body` inside a transaction, rolling back when it throws.
    public func runTransaction(_ body: () throws -> Void) throws {
        try execute("BEGIN")
        do {
            try body()
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
        try execute("COMMIT")
    }

    private static func prepare(_ sql: String, database: OpaquePointer) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw SQLiteError.prepare(String(cString: sqlite3_errmsg(database)))
        }
        return statement
    }

    private static func bind(_ values: [SQLiteValue], to statement: OpaquePointer, database: OpaquePointer) throws {
        for (offset, value) in values.enumerated() {
            let index: Int32 = Int32(offset + 1)
            let result: Int32 =
                switch value {
                case .null:
                    sqlite3_bind_null(statement, index)
                case .integer(let integer):
                    sqlite3_bind_int64(statement, index, integer)
                case .real(let real):
                    sqlite3_bind_double(statement, index, real)
                case .text(let text):
                    sqlite3_bind_text(statement, index, text, -1, transient)
                case .blob(let data):
                    data.isEmpty ? sqlite3_bind_zeroblob(statement, index, 0) : data.withUnsafeBytes { sqlite3_bind_blob(statement, index, $0.baseAddress, Int32(data.count), transient) }
                }
            guard result == SQLITE_OK else {
                throw SQLiteError.step(String(cString: sqlite3_errmsg(database)))
            }
        }
    }

    private static func value(in statement: OpaquePointer, column: Int32) -> SQLiteValue {
        switch sqlite3_column_type(statement, column) {
        case SQLITE_INTEGER:
            return .integer(sqlite3_column_int64(statement, column))
        case SQLITE_FLOAT:
            return .real(sqlite3_column_double(statement, column))
        case SQLITE_TEXT:
            guard let text = sqlite3_column_text(statement, column) else { return .text("") }
            return .text(String(cString: text))
        case SQLITE_BLOB:
            guard let bytes = sqlite3_column_blob(statement, column) else { return .blob(Data()) }
            return .blob(Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, column))))
        default:
            return .null
        }
    }
}
