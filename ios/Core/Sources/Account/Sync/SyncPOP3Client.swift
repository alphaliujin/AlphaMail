// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import IMAP
import POP3

/// The POP3 operations the sync engine needs.
///
/// POP3 has no UIDs or folders: the sync downloads every message the server keeps, keyed by the `UIDL` each message
/// reports.
public protocol SyncPOP3Client: Sendable {
    func list() async throws -> [(index: Int, size: Int)]
    func uidl() async throws -> [Int: String]
    func retrieve(_ index: Int) async throws -> String
    /// Close the client's connection, when it owns one.
    func disconnect()
}

extension SyncPOP3Client {
    /// A client without its own connection has nothing to close.
    public func disconnect() {}
}

/// Adapts ``POP3Client`` to ``SyncPOP3Client``.
///
/// The sync connection is dedicated to the sync engine and is not shared with the UI, so neither side's commands
/// interleave with the other's. The adapter wraps the client so ``MailSync`` can hold it as `any SyncPOP3Client`.
public final class POP3ClientAdapter: SyncPOP3Client, @unchecked Sendable {
    private let client: POP3Client

    public init(_ client: POP3Client) {
        self.client = client
    }

    public func list() async throws -> [(index: Int, size: Int)] {
        try await client.list()
    }

    public func uidl() async throws -> [Int: String] {
        try await client.uidl()
    }

    public func retrieve(_ index: Int) async throws -> String {
        try await client.retrieve(index)
    }

    public func disconnect() {
        client.disconnect()
    }
}

extension MailStore {
    private static let pop3MappingSchema: String = """
        CREATE TABLE IF NOT EXISTS pop3_messages (
          account_id TEXT NOT NULL, mailbox TEXT NOT NULL, uidl TEXT NOT NULL, uid INTEGER NOT NULL,
          PRIMARY KEY (account_id, mailbox, uidl)
        )
        """

    /// The UIDL to local UID mapping of a POP3 mailbox. The table is created on first use.
    func pop3Mapping(in mailbox: Mailbox) throws -> [String: UID] {
        try preparePOP3Mapping()
        let rows: [[SQLiteValue]] = try database.query(
            "SELECT uidl, uid FROM pop3_messages WHERE account_id = ? AND mailbox = ?",
            [.text(accountID), .text(mailbox.name)]
        )
        var mapping: [String: UID] = [:]
        for row in rows {
            guard let uidl: String = row[0].text, let uid: Int64 = row[1].integer else {
                continue
            }
            mapping[uidl] = UID(rawValue: UInt32(truncatingIfNeeded: uid))
        }
        return mapping
    }

    /// Mapped messages whose row or content is missing, so they must be downloaded again.
    func pop3EntriesNeedingContent(in mailbox: Mailbox) throws -> [(uidl: String, uid: UID)] {
        try preparePOP3Mapping()
        let rows: [[SQLiteValue]] = try database.query(
            """
            SELECT pm.uidl, pm.uid
            FROM pop3_messages AS pm
            LEFT JOIN messages AS m
              ON m.account_id = pm.account_id AND m.mailbox = pm.mailbox AND m.uid = pm.uid
            LEFT JOIN contents AS c
              ON c.account_id = m.account_id AND c.content_key = m.content_key
            WHERE pm.account_id = ? AND pm.mailbox = ?
              AND (m.uid IS NULL OR COALESCE(c.content_state, 0) < 2)
            """,
            [.text(accountID), .text(mailbox.name)]
        )
        return rows.compactMap { row in
            guard let uidl: String = row[0].text, let uid: Int64 = row[1].integer else {
                return nil
            }
            return (uidl, UID(rawValue: UInt32(truncatingIfNeeded: uid)))
        }
    }

    /// The next unused local UID of a mailbox: one more than its highest UID, starting at 1.
    func allocatePOP3UID(in mailbox: Mailbox) throws -> UID {
        let rows: [[SQLiteValue]] = try database.query(
            "SELECT COALESCE(MAX(uid), 0) + 1 FROM messages WHERE account_id = ? AND mailbox = ?",
            [.text(accountID), .text(mailbox.name)]
        )
        return UID(rawValue: UInt32(truncatingIfNeeded: rows.first?.first?.integer ?? 1))
    }

    /// Record which local UID a UIDL was stored under.
    func insertPOP3Mapping(uidl: String, uid: UID, in mailbox: Mailbox) throws {
        try preparePOP3Mapping()
        try run(
            "INSERT OR REPLACE INTO pop3_messages (account_id, mailbox, uidl, uid) VALUES (?, ?, ?, ?)",
            [.text(accountID), .text(mailbox.name), .text(uidl), .integer(Int64(uid.rawValue))]
        )
    }

    /// Delete messages and their UIDL mapping rows in one transaction.
    func deletePOP3Messages(in mailbox: Mailbox, uids: Set<UID>) throws {
        try preparePOP3Mapping()
        guard !uids.isEmpty else {
            return
        }
        try database.runTransaction {
            try deleteMessages(in: mailbox, uids: uids)
            var values: [SQLiteValue] = [.text(accountID), .text(mailbox.name)]
            values += uids.sorted { $0.rawValue < $1.rawValue }.map { .integer(Int64($0.rawValue)) }
            let placeholders: String = Array(repeating: "?", count: uids.count).joined(separator: ", ")
            try run(
                "DELETE FROM pop3_messages WHERE account_id = ? AND mailbox = ? AND uid IN (\(placeholders))",
                values
            )
        }
    }

    /// Delete message rows that have no UIDL mapping row, such as leftovers of an interrupted download.
    func deletePOP3MessagesWithoutMapping(in mailbox: Mailbox) throws {
        try preparePOP3Mapping()
        try run(
            """
            DELETE FROM messages
            WHERE account_id = ? AND mailbox = ?
              AND uid NOT IN (SELECT uid FROM pop3_messages WHERE account_id = ? AND mailbox = ?)
            """,
            [.text(accountID), .text(mailbox.name), .text(accountID), .text(mailbox.name)]
        )
    }

    func preparePOP3Mapping() throws {
        try database.execute(Self.pop3MappingSchema)
    }
}
