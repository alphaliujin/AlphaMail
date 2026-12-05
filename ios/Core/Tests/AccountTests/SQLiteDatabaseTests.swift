// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Account
import Foundation
import Testing

struct SQLiteDatabaseTests {
    private struct TransactionFailure: Error {}

    @Test func database_roundTripsValues() throws {
        let db: SQLiteDatabase = try SQLiteDatabase(path: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".sqlite"))
        try db.execute("CREATE TABLE t (a INTEGER, b TEXT, c BLOB)")
        try db.execute("INSERT INTO t VALUES (1, 'hello', x'0102')")
        let rows: [[SQLiteValue]] = try db.query("SELECT a, b, c FROM t")
        #expect(rows == [[.integer(1), .text("hello"), .blob(Data([1, 2]))]])
    }

    @Test func database_transaction_rollsBackOnError() throws {
        let db: SQLiteDatabase = try SQLiteDatabase(path: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".sqlite"))
        try db.execute("CREATE TABLE t (a INTEGER)")

        #expect(throws: TransactionFailure.self) {
            try db.runTransaction {
                try db.execute("INSERT INTO t VALUES (1)")
                throw TransactionFailure()
            }
        }

        let rows: [[SQLiteValue]] = try db.query("SELECT a FROM t")
        #expect(rows.isEmpty)
    }
}
