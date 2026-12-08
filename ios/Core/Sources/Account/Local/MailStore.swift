// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// The metadata stored for one mailbox.
public struct StoredMailbox: Sendable, Equatable {
    /// The mailbox's full name, as used by IMAP.
    public let name: String
    /// The mailbox's standardized role, when one is known.
    public let role: Mailbox.Role?
    /// The mailbox's UIDVALIDITY, when it has been synced.
    public let uidValidity: UIDValidity?
    /// The UID the server will assign to the next message, when it is known.
    public let uidNext: UID?
    /// The mailbox's highest known CONDSTORE modification sequence, when it is known.
    public let highestModSeq: UInt64?
    /// When the mailbox was last synced.
    public let lastSync: Date?
}

/// An error raised by ``MailStore``.
public enum MailStoreError: Error {
    /// An email was stored before it had an IMAP UID, so it has no primary key.
    case missingUID
}

/// The identifier for an email's content, independent of the mailbox it is stored in.
///
/// Gmail delivers the same message to several mailboxes, so content is stored once per key instead of once per row.
public enum ContentKey {
    private static let trimCharacters: Foundation.CharacterSet = Foundation.CharacterSet(charactersIn: "<>").union(.whitespacesAndNewlines)

    /// The content key for an email.
    ///
    /// Uses the last message id with surrounding whitespace and angle brackets removed. The id is not lowercased, so
    /// the same message deduplicates across mailboxes while different messages stay distinct. An email without a
    /// message id falls back to `<mailbox name>:<uid>`.
    ///
    /// - Parameter email: The email to make a key for.
    /// - Returns: The content key.
    public static func forEmail(_ email: Email) -> String {
        let messageID: String = (email.messageID.last ?? "").trimmingCharacters(in: Self.trimCharacters)
        return messageID.isEmpty ? "\(email.mailboxName ?? ""):\(email.uid?.rawValue ?? 0)" : messageID
    }
}

/// The metadata store for one account, backed by SQLite.
///
/// Message headers, flags and dates are stored in the `messages` table, with one row per message per mailbox. Content,
/// such as raw messages and bodies, is tracked in the `contents` table and shared by every row with the same
/// ``ContentKey``. Message files are not managed here.
public actor MailStore {
    /// The most content one account keeps on disk before the least recently used content is evicted.
    public static let defaultContentLimit: Int = 2 * 1024 * 1024 * 1024

    private static let storedFlags: [(flag: Flag, bit: Int64)] = [
        (.seen, 1 << 0),
        (.flagged, 1 << 1),
        (.answered, 1 << 2),
        (.deleted, 1 << 3),
        (.draft, 1 << 4)
    ]

    private static let schema: [String] = [
        """
        CREATE TABLE IF NOT EXISTS mailboxes (
          account_id TEXT NOT NULL, name TEXT NOT NULL, role TEXT,
          uid_validity INTEGER NOT NULL DEFAULT 0, uid_next INTEGER,
          highest_modseq INTEGER, last_sync REAL,
          PRIMARY KEY (account_id, name)
        )
        """,
        """
        CREATE TABLE IF NOT EXISTS messages (
          account_id TEXT NOT NULL, mailbox TEXT NOT NULL, uid INTEGER NOT NULL,
          content_key TEXT NOT NULL,
          message_id TEXT, thread_id TEXT, in_reply_to TEXT,
          addresses BLOB,
          subject TEXT, sent REAL, received REAL,
          flags INTEGER,
          size INTEGER, has_attachments INTEGER,
          PRIMARY KEY (account_id, mailbox, uid)
        )
        """,
        "CREATE INDEX IF NOT EXISTS messages_received ON messages(account_id, mailbox, received DESC)",
        "CREATE INDEX IF NOT EXISTS messages_content_key ON messages(account_id, content_key)",
        """
        CREATE TABLE IF NOT EXISTS contents (
          account_id TEXT NOT NULL, content_key TEXT NOT NULL,
          content_state INTEGER, content_path TEXT, last_accessed REAL,
          PRIMARY KEY (account_id, content_key)
        )
        """
    ]

    /// The `messages` columns, in the order ``email(from:in:uidValidity:)`` expects.
    static let messageColumns: String = "uid, message_id, thread_id, in_reply_to, addresses, subject, sent, received, flags"

    /// ``messageColumns`` qualified with the `messages` table's alias `m`, for queries that join other tables.
    static let messageColumnsQualified: String = "m.uid, m.message_id, m.thread_id, m.in_reply_to, m.addresses, m.subject, m.sent, m.received, m.flags"

    let accountID: String
    let database: SQLiteDatabase
    let directory: URL

    /// Make a store for one account.
    ///
    /// - Parameters:
    ///   - accountID: The account whose mail is stored.
    ///   - directory: Where to store the database. Defaults to
    ///     `Application Support/AlphaMail/Accounts/<accountID>`.
    public init(accountID: UUID, directory: URL? = nil) throws {
        let directory: URL =
            directory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AlphaMail", isDirectory: true)
            .appendingPathComponent("Accounts", isDirectory: true)
            .appendingPathComponent(accountID.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var excluded: URLResourceValues = URLResourceValues()
        excluded.isExcludedFromBackup = true
        var accountDirectory: URL = directory
        try? accountDirectory.setResourceValues(excluded)
        self.accountID = accountID.uuidString
        self.directory = directory
        let databaseURL: URL = directory.appendingPathComponent("AlphaMail.sqlite")
        self.database = try SQLiteDatabase(path: databaseURL)
        #if os(iOS)
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: databaseURL.path(percentEncoded: false)
        )
        #endif
        for statement in Self.schema {
            try database.execute(statement)
        }
    }

    /// Save or replace a mailbox's sync state.
    public func upsert(
        mailbox: Mailbox,
        uidValidity: UIDValidity?,
        uidNext: UID?,
        highestModSeq: UInt64?,
        lastSync: Date?
    ) throws {
        try run(
            """
            INSERT OR REPLACE INTO mailboxes (account_id, name, role, uid_validity, uid_next, highest_modseq, last_sync)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            """,
            [
                .text(accountID),
                .text(mailbox.name),
                mailbox.role.map { .text($0.rawValue) } ?? .null,
                uidValidity.map { .integer(Int64($0)) } ?? .integer(0),
                uidNext.map { .integer(Int64($0.rawValue)) } ?? .null,
                highestModSeq.map { .integer(Int64(bitPattern: $0)) } ?? .null,
                lastSync.map { .real($0.timeIntervalSince1970) } ?? .null
            ]
        )
    }

    /// The saved sync state for a mailbox, or `nil` when it has never been synced.
    public func mailbox(named name: String) throws -> StoredMailbox? {
        let rows: [[SQLiteValue]] = try database.query(
            "SELECT name, role, uid_validity, uid_next, highest_modseq, last_sync FROM mailboxes WHERE account_id = ? AND name = ?",
            [.text(accountID), .text(name)]
        )
        guard let row: [SQLiteValue] = rows.first else {
            return nil
        }
        return StoredMailbox(
            name: row[0].text ?? name,
            role: row[1].text.flatMap(Mailbox.Role.init(rawValue:)),
            uidValidity: row[2].integer.flatMap { UIDValidity(exactly: $0) },
            uidNext: row[3].integer.flatMap { UInt32(exactly: $0).map(UID.init(rawValue:)) },
            highestModSeq: row[4].integer.map { UInt64(bitPattern: $0) },
            lastSync: row[5].real.map(Date.init(timeIntervalSince1970:))
        )
    }

    /// Add or replace messages in a mailbox and make sure their content is tracked.
    ///
    /// - Parameters:
    ///   - emails: The messages to store. Every message must have a UID.
    ///   - mailbox: The mailbox they were fetched from.
    ///   - preservingFlags: When a message already has a row, keep its stored flags instead of taking the email's.
    ///     POP3 heals use this: its flags exist only locally, and a re-downloaded message carries none.
    public func insert(_ emails: [Email], in mailbox: Mailbox, preservingFlags: Bool = false) throws {
        try database.runTransaction {
            for email in emails {
                try insert(email, in: mailbox, preservingFlags: preservingFlags)
            }
        }
    }

    private func insert(_ email: Email, in mailbox: Mailbox, preservingFlags: Bool) throws {
        guard let uid: UID = email.uid else {
            throw MailStoreError.missingUID
        }
        let contentKey: String = ContentKey.forEmail(email)
        try run(
            "INSERT OR IGNORE INTO contents (account_id, content_key, content_state) VALUES (?, ?, 0)",
            [.text(accountID), .text(contentKey)]
        )
        let storedFlags: Int64
        if preservingFlags, let stored: Set<Flag> = try flags(in: mailbox, uid: uid) {
            storedFlags = Self.mask(of: stored)
        } else {
            storedFlags = Self.mask(of: email.flags)
        }
        try run(
            """
            INSERT OR REPLACE INTO messages
              (account_id, mailbox, uid, content_key, message_id, thread_id, in_reply_to, addresses, subject, sent, received, flags)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            [
                .text(accountID),
                .text(mailbox.name),
                .integer(Int64(uid.rawValue)),
                .text(contentKey),
                Self.json(email.messageID),
                Self.json(email.threadID),
                Self.json(email.inReplyTo),
                .blob(try JSONEncoder().encode(StoredAddresses(email))),
                email.subject.map(SQLiteValue.text) ?? .null,
                email.sent.map { .real($0.timeIntervalSince1970) } ?? .null,
                email.received.map { .real($0.timeIntervalSince1970) } ?? .null,
                .integer(storedFlags)
            ]
        )
    }

    /// Delete messages from one mailbox. Rows in other mailboxes are untouched.
    public func deleteMessages(in mailbox: Mailbox, uids: Set<UID>) throws {
        guard !uids.isEmpty else {
            return
        }
        var values: [SQLiteValue] = [.text(accountID), .text(mailbox.name)]
        values += uids.sorted { $0.rawValue < $1.rawValue }.map { .integer(Int64($0.rawValue)) }
        let placeholders: String = Array(repeating: "?", count: uids.count).joined(separator: ", ")
        try run(
            "DELETE FROM messages WHERE account_id = ? AND mailbox = ? AND uid IN (\(placeholders))",
            values
        )
    }

    /// Delete a mailbox and its messages.
    public func deleteMailbox(_ mailbox: Mailbox) throws {
        try database.runTransaction {
            try run(
                "DELETE FROM messages WHERE account_id = ? AND mailbox = ?",
                [.text(accountID), .text(mailbox.name)]
            )
            try run(
                "DELETE FROM mailboxes WHERE account_id = ? AND name = ?",
                [.text(accountID), .text(mailbox.name)]
            )
        }
    }

    /// The messages in a mailbox, newest first.
    ///
    /// Only headers are restored: `body` is `nil`, labels and the blob id are empty, and only the standard
    /// seen, flagged, answered, deleted and draft flags are kept. A POP3 message's row restores the UIDL as its id, so
    /// actions taken on the list reach the same message on the server.
    public func messages(in mailbox: Mailbox, limit: Int = Int.max, offset: Int = 0) throws -> [Email] {
        try preparePOP3Mapping()
        let uidValidity: UIDValidity? = try self.mailbox(named: mailbox.name)?.uidValidity
        let rows: [[SQLiteValue]] = try database.query(
            """
            SELECT m.uid, m.message_id, m.thread_id, m.in_reply_to, m.addresses, m.subject, m.sent, m.received,
                m.flags, pm.uidl
            FROM messages AS m
            LEFT JOIN pop3_messages AS pm
              ON pm.account_id = m.account_id AND pm.mailbox = m.mailbox AND pm.uid = m.uid
            WHERE m.account_id = ? AND m.mailbox = ?
            ORDER BY m.received DESC, m.uid DESC
            LIMIT ? OFFSET ?
            """,
            [
                .text(accountID),
                .text(mailbox.name),
                .integer(Int64(limit)),
                .integer(Int64(offset))
            ]
        )
        return rows.map {
            email(from: Array($0.prefix(9)), in: mailbox, uidValidity: uidValidity, id: $0[9].text)
        }
    }

    /// The flags stored for one message, or `nil` when the mailbox has no such row.
    public func flags(in mailbox: Mailbox, uid: UID) throws -> Set<Flag>? {
        let rows: [[SQLiteValue]] = try database.query(
            "SELECT flags FROM messages WHERE account_id = ? AND mailbox = ? AND uid = ?",
            [.text(accountID), .text(mailbox.name), .integer(Int64(uid.rawValue))]
        )
        guard let mask: Int64 = rows.first?.first?.integer else {
            return nil
        }
        return Self.flags(from: mask)
    }

    /// Restore an email from a `messages` row selected as ``messageColumns``.
    ///
    /// - Parameter id: The email's id. POP3 rows pass their UIDL; others default to the mailbox-qualified UID.
    func email(from row: [SQLiteValue], in mailbox: Mailbox, uidValidity: UIDValidity?, id: String? = nil) -> Email {
        let uid: UID = UID(rawValue: UInt32(truncatingIfNeeded: row[0].integer ?? 0))
        let addresses: StoredAddresses =
            row[4].blob.flatMap { try? JSONDecoder().decode(StoredAddresses.self, from: $0) } ?? StoredAddresses()
        return Email(
            from: addresses.from.map(\.address),
            sender: addresses.sender.map(\.address),
            replyTo: addresses.replyTo.map(\.address),
            to: addresses.to.map(\.address),
            bcc: addresses.bcc.map(\.address),
            cc: addresses.cc.map(\.address),
            received: row[7].real.map(Date.init(timeIntervalSince1970:)),
            sent: row[6].real.map(Date.init(timeIntervalSince1970:)),
            messageID: Self.strings(row[1]),
            threadID: Self.strings(row[2]),
            inReplyTo: Self.strings(row[3]),
            subject: row[5].text,
            flags: Self.flags(from: row[8].integer ?? 0),
            uid: uid,
            mailboxName: mailbox.name,
            uidValidity: uidValidity,
            id: id ?? "\(mailbox.name):\(uid.rawValue)"
        )
    }

    /// The UIDs of the messages saved for a mailbox.
    public func localUIDs(in mailbox: Mailbox) throws -> Set<UID> {
        let rows: [[SQLiteValue]] = try database.query(
            "SELECT uid FROM messages WHERE account_id = ? AND mailbox = ?",
            [.text(accountID), .text(mailbox.name)]
        )
        return Set(
            rows.compactMap { row in
                row.first?.integer.map { UID(rawValue: UInt32(truncatingIfNeeded: $0)) }
            }
        )
    }

    /// Replace the standard flags saved for one message.
    public func setFlags(_ flags: Set<Flag>, in mailbox: Mailbox, uid: UID) throws {
        try run(
            "UPDATE messages SET flags = ? WHERE account_id = ? AND mailbox = ? AND uid = ?",
            [.integer(Self.mask(of: flags)), .text(accountID), .text(mailbox.name), .integer(Int64(uid.rawValue))]
        )
    }

    /// The number of saved messages in every mailbox.
    public func messageCount() throws -> Int {
        let rows: [[SQLiteValue]] = try database.query(
            "SELECT COUNT(*) FROM messages WHERE account_id = ?",
            [.text(accountID)]
        )
        return rows.first?.first?.integer.map(Int.init) ?? 0
    }

    func run(_ sql: String, _ values: [SQLiteValue] = []) throws {
        _ = try database.query(sql, values)
    }

    static func mask(of flags: Set<Flag>) -> Int64 {
        storedFlags.reduce(0) { mask, entry in
            flags.contains(entry.flag) ? mask | entry.bit : mask
        }
    }

    static func flags(from mask: Int64) -> Set<Flag> {
        Set(storedFlags.compactMap { mask & $0.bit != 0 ? $0.flag : nil })
    }

    private static func json(_ strings: [String]) -> SQLiteValue {
        guard !strings.isEmpty, let data: Data = try? JSONEncoder().encode(strings) else {
            return .null
        }
        return .text(String(decoding: data, as: UTF8.self))
    }

    private static func strings(_ value: SQLiteValue) -> [String] {
        guard let text: String = value.text,
            let strings: [String] = try? JSONDecoder().decode([String].self, from: Data(text.utf8))
        else {
            return []
        }
        return strings
    }
}

struct StoredAddress: Codable {
    let value: String
    let label: String?

    init(_ address: EmailAddress) {
        self.value = address.value
        self.label = address.label
    }

    var address: EmailAddress {
        EmailAddress(value, label: label)
    }
}

struct StoredAddresses: Codable {
    var from: [StoredAddress] = []
    var sender: [StoredAddress] = []
    var replyTo: [StoredAddress] = []
    var to: [StoredAddress] = []
    var cc: [StoredAddress] = []
    var bcc: [StoredAddress] = []

    init() {}

    init(_ email: Email) {
        self.from = email.from.flatMap(\.addresses).map(StoredAddress.init)
        self.sender = email.sender.flatMap(\.addresses).map(StoredAddress.init)
        self.replyTo = email.replyTo.flatMap(\.addresses).map(StoredAddress.init)
        self.to = email.to.flatMap(\.addresses).map(StoredAddress.init)
        self.cc = email.cc.flatMap(\.addresses).map(StoredAddress.init)
        self.bcc = email.bcc.flatMap(\.addresses).map(StoredAddress.init)
    }
}

extension SQLiteValue {
    var integer: Int64? {
        if case .integer(let value) = self {
            return value
        }
        return nil
    }

    var real: Double? {
        if case .real(let value) = self {
            return value
        }
        return nil
    }

    var text: String? {
        if case .text(let value) = self {
            return value
        }
        return nil
    }

    var blob: Data? {
        if case .blob(let value) = self {
            return value
        }
        return nil
    }
}
