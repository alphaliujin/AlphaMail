// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import CryptoKit
import Foundation

/// How much of an email's content is cached locally.
public enum ContentState: Int, Sendable {
    /// Only the email's metadata is stored.
    case metadata = 0
    /// Only the email's body is stored, as JSON.
    case body = 1
    /// The complete raw message is stored.
    case complete = 2
}

/// Content that still needs to be fetched for an email.
public struct ContentBackfill: Sendable, Equatable {
    /// The email's content key.
    public let key: String
    /// The newest received date of the mailbox rows that reference the content.
    public let received: Date?

    /// Make a backfill entry.
    public init(key: String, received: Date?) {
        self.key = key
        self.received = received
    }
}

/// The body stored for an email when only its text parts were fetched.
private struct StoredContentBody: Codable {
    let html: String?
    let text: String?
}

/// Content storage for ``MailStore``.
///
/// Complete raw messages are stored as `.eml` files and bodies as `.json` files, one file per content key so mail
/// that appears in several mailboxes is stored once. Files are named with the SHA-256 digest of their content key.
extension MailStore {
    private var mailDirectory: URL { directory.appendingPathComponent("Mail", isDirectory: true) }

    /// Save the complete raw message for an email.
    ///
    /// - Parameters:
    ///   - data: The raw message.
    ///   - email: The email the message belongs to.
    public func saveRawMessage(_ data: Data, for email: Email) throws {
        try saveContent(data, for: email, state: .complete)
    }

    /// Save only the body of an email, for mail whose attachments are not cached.
    ///
    /// - Parameters:
    ///   - html: The HTML body.
    ///   - text: The plain text body.
    ///   - email: The email the body belongs to.
    public func saveBody(html: String?, text: String?, for email: Email) throws {
        try saveContent(JSONEncoder().encode(StoredContentBody(html: html, text: text)), for: email, state: .body)
    }

    /// The content cached for an email.
    ///
    /// - Parameter email: The email to look up.
    /// - Returns: How much of the email's content is stored.
    public func contentState(for email: Email) throws -> ContentState {
        let rows: [[SQLiteValue]] = try database.query(
            "SELECT content_state FROM contents WHERE account_id = ? AND content_key = ?",
            [.text(accountID), .text(ContentKey.forEmail(email))]
        )
        guard let row: [SQLiteValue] = rows.first else {
            return .metadata
        }
        return ContentState(rawValue: Int(row[0].integer ?? 0)) ?? .metadata
    }

    /// The cached content for an email.
    ///
    /// A missing content file is treated as a cache miss: the email's row is reset to ``ContentState/metadata`` so the
    /// backfill can fetch it again.
    ///
    /// - Parameter email: The email to read.
    /// - Returns: The email with its body, or `nil` when only metadata is cached.
    public func emailContent(for email: Email) throws -> Email? {
        let key: String = ContentKey.forEmail(email)
        let rows: [[SQLiteValue]] = try database.query(
            "SELECT content_state, content_path FROM contents WHERE account_id = ? AND content_key = ?",
            [.text(accountID), .text(key)]
        )
        guard let row: [SQLiteValue] = rows.first,
            let state: ContentState = ContentState(rawValue: Int(row[0].integer ?? 0)),
            state != .metadata
        else {
            return nil
        }
        let url: URL = contentURL(for: key, state: state, path: row[1].text)
        guard let data: Data = try? Data(contentsOf: url) else {
            try resetContent(key)
            return nil
        }
        switch state {
        case .complete:
            guard
                let parsed: Email = Email(
                    rawMessage: data,
                    uid: email.id,
                    mailboxName: email.mailboxName ?? "INBOX"
                )
            else {
                return nil
            }
            return Email(
                from: parsed.from,
                sender: parsed.sender,
                replyTo: parsed.replyTo,
                to: parsed.to,
                bcc: parsed.bcc,
                cc: parsed.cc,
                received: parsed.received,
                sent: parsed.sent,
                messageID: parsed.messageID,
                threadID: parsed.threadID,
                inReplyTo: parsed.inReplyTo,
                subject: parsed.subject,
                body: parsed.body,
                flags: parsed.flags.union(email.flags),
                labels: parsed.labels,
                blobID: parsed.blobID,
                uid: email.uid,
                mailboxName: email.mailboxName,
                uidValidity: email.uidValidity,
                id: email.id
            )
        case .body:
            let body: StoredContentBody = try JSONDecoder().decode(StoredContentBody.self, from: data)
            var result: Email = email
            result.body = EmailBody(html: body.html, text: body.text, attachments: [])
            result.hasUncachedAttachments = try hasAttachments(for: email)
            return result
        case .metadata:
            return nil
        }
    }

    /// Record whether a message has attachments, from its body structure.
    ///
    /// - Parameters:
    ///   - hasAttachments: Whether the message has attachments.
    ///   - email: The message to mark.
    public func setHasAttachments(_ hasAttachments: Bool, for email: Email) throws {
        guard let uid: UID = email.uid, let mailbox: String = email.mailboxName else {
            return
        }
        try run(
            "UPDATE messages SET has_attachments = ? WHERE account_id = ? AND mailbox = ? AND uid = ?",
            [.integer(hasAttachments ? 1 : 0), .text(accountID), .text(mailbox), .integer(Int64(uid.rawValue))]
        )
    }

    private func hasAttachments(for email: Email) throws -> Bool {
        guard let uid: UID = email.uid, let mailbox: String = email.mailboxName else {
            return false
        }
        let rows: [[SQLiteValue]] = try database.query(
            "SELECT has_attachments FROM messages WHERE account_id = ? AND mailbox = ? AND uid = ?",
            [.text(accountID), .text(mailbox), .integer(Int64(uid.rawValue))]
        )
        return rows.first?.first?.integer == 1
    }

    /// Re-parse the raw messages whose stored headers are missing or stale, so mail saved by an older build shows
    /// decoded subjects and display names.
    ///
    /// The first call after this build refreshes every stored message once, because older builds cut subjects at the
    /// first RFC 2047 encoded word, which no filter can recognize. Later calls refresh only messages whose stored
    /// subject is empty or still encoded.
    public func refreshStoredHeaders() throws {
        let version: Int = try database.query("PRAGMA user_version").first?.first?.integer.map(Int.init) ?? 0
        let refreshAll: Bool = version < Self.headersVersion
        let rows: [[SQLiteValue]]
        if refreshAll {
            rows = try database.query(
                """
                SELECT DISTINCT c.content_key, c.content_path
                FROM contents AS c
                JOIN messages AS m ON m.account_id = c.account_id AND m.content_key = c.content_key
                WHERE c.account_id = ? AND c.content_state = ?
                """,
                [.text(accountID), .integer(Int64(ContentState.complete.rawValue))]
            )
        } else {
            rows = try database.query(
                """
                SELECT DISTINCT c.content_key, c.content_path
                FROM contents AS c
                JOIN messages AS m ON m.account_id = c.account_id AND m.content_key = c.content_key
                WHERE c.account_id = ? AND c.content_state = ?
                  AND (m.subject LIKE ? OR m.subject = ? OR CAST(m.addresses AS TEXT) LIKE ?)
                """,
                [
                    .text(accountID),
                    .integer(Int64(ContentState.complete.rawValue)),
                    .text("=?%"),
                    .text(""),
                    .text("%=?%")
                ]
            )
        }
        for row in rows {
            guard let key: String = row[0].text else {
                continue
            }
            let url: URL = contentURL(for: key, state: .complete, path: row[1].text)
            guard let data: Data = try? Data(contentsOf: url),
                let parsed: Email = Email(rawMessage: data, uid: "", mailboxName: "INBOX")
            else {
                continue
            }
            try run(
                "UPDATE messages SET addresses = ?, subject = ? WHERE account_id = ? AND content_key = ?",
                [
                    .blob(try JSONEncoder().encode(StoredAddresses(parsed))),
                    parsed.subject.map(SQLiteValue.text) ?? .null,
                    .text(accountID),
                    .text(key)
                ]
            )
            try indexBody(
                subject: parsed.subject,
                text: MailSync.indexedText(text: parsed.body?.text, html: parsed.body?.html(.none)),
                for: key
            )
        }
        if refreshAll {
            try database.execute("PRAGMA user_version = \(Self.headersVersion)")
        }
    }

    private static let headersVersion: Int = 1

    /// The content that still needs to be fetched, newest mail first.
    ///
    /// - Parameter limit: The maximum number of entries to return.
    /// - Returns: One entry per content key whose state is less than ``ContentState/complete``, ordered by the newest
    ///   received date of the mailbox rows that reference it.
    public func contentsNeedingBackfill(limit: Int) throws -> [ContentBackfill] {
        guard limit > 0 else {
            return []
        }
        let rows: [[SQLiteValue]] = try database.query(
            """
            SELECT c.content_key, MAX(m.received)
            FROM contents AS c
            LEFT JOIN messages AS m
              ON m.account_id = c.account_id AND m.content_key = c.content_key
            WHERE c.account_id = ? AND COALESCE(c.content_state, 0) < 2
            GROUP BY c.content_key
            ORDER BY 2 DESC
            LIMIT ?
            """,
            [.text(accountID), .integer(Int64(limit))]
        )
        return rows.compactMap { row in
            row[0].text.map { ContentBackfill(key: $0, received: row[1].real.map(Date.init(timeIntervalSince1970:))) }
        }
    }

    /// Record that an email's content was just read.
    ///
    /// - Parameter key: The content key of the email that was read.
    public func markAccessed(_ key: String) throws {
        try run(
            "UPDATE contents SET last_accessed = ? WHERE account_id = ? AND content_key = ?",
            [.real(Date.now.timeIntervalSince1970), .text(accountID), .text(key)]
        )
    }

    /// The number of bytes used by cached content files.
    public func storageUsage() throws -> Int {
        guard FileManager.default.fileExists(atPath: mailDirectory.path(percentEncoded: false)) else {
            return 0
        }
        let files: [URL] = try FileManager.default.contentsOfDirectory(
            at: mailDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        )
        return try files.reduce(0) { total, url in
            let values: URLResourceValues = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values.isRegularFile == true else {
                return total
            }
            return total + (values.fileSize ?? 0)
        }
    }

    /// Delete the least recently accessed content files until their total size is within `limit`.
    ///
    /// Evict cached content until the account's cache is back under the default limit.
    public func enforceContentLimit(exceeding limit: Int = MailStore.defaultContentLimit) throws {
        try? evictIfNeeded(exceeding: limit)
    }

    /// Evicted content is reset to ``ContentState/metadata``; the message's metadata rows are kept.
    ///
    /// - Parameter limit: The number of bytes to keep.
    public func evictIfNeeded(exceeding limit: Int) throws {
        var usage: Int = try storageUsage()
        guard usage > limit else {
            return
        }
        let rows: [[SQLiteValue]] = try database.query(
            """
            SELECT content_key, content_state, content_path
            FROM contents
            WHERE account_id = ? AND COALESCE(content_state, 0) > 0
            ORDER BY last_accessed ASC, content_key ASC
            """,
            [.text(accountID)]
        )
        for row in rows {
            guard let key: String = row[0].text,
                let state: ContentState = ContentState(rawValue: Int(row[1].integer ?? 0)),
                state != .metadata
            else {
                continue
            }
            let url: URL = contentURL(for: key, state: state, path: row[2].text)
            let size: Int = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
                try FileManager.default.removeItem(at: url)
            }
            try resetContent(key)
            usage -= size
            if usage <= limit {
                return
            }
        }
    }

    /// Delete every cached content file. Message metadata is kept.
    public func clearAllContent() throws {
        if FileManager.default.fileExists(atPath: mailDirectory.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: mailDirectory)
        }
        try run("UPDATE contents SET content_state = 0, content_path = NULL WHERE account_id = ?", [.text(accountID)])
    }

    /// Delete the content of messages that no mailbox row references anymore.
    public func reclaimUnreferencedContent() throws {
        let rows: [[SQLiteValue]] = try database.query(
            """
            SELECT c.content_key, c.content_path
            FROM contents AS c
            WHERE c.account_id = ?
              AND NOT EXISTS (
                SELECT 1 FROM messages AS m
                WHERE m.account_id = c.account_id AND m.content_key = c.content_key
              )
            """,
            [.text(accountID)]
        )
        for row in rows {
            guard let key: String = row[0].text else {
                continue
            }
            try removeContentFiles(for: key, path: row[1].text)
            try run(
                "DELETE FROM contents WHERE account_id = ? AND content_key = ?",
                [.text(accountID), .text(key)]
            )
        }
    }

    private static func digest(of key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", Int($0)) }.joined()
    }

    private func fileName(for key: String, state: ContentState) -> String {
        "\(Self.digest(of: key)).\(state == .complete ? "eml" : "json")"
    }

    private func contentURL(for key: String, state: ContentState, path: String?) -> URL {
        guard let path, !path.isEmpty else {
            return mailDirectory.appendingPathComponent(fileName(for: key, state: state))
        }
        return mailDirectory.appendingPathComponent(path)
    }

    private func saveContent(_ data: Data, for email: Email, state: ContentState) throws {
        let key: String = ContentKey.forEmail(email)
        let name: String = fileName(for: key, state: state)
        try FileManager.default.createDirectory(at: mailDirectory, withIntermediateDirectories: true)
        try data.write(
            to: mailDirectory.appendingPathComponent(name),
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )
        let otherURL: URL = mailDirectory.appendingPathComponent(
            fileName(for: key, state: state == .complete ? .body : .complete)
        )
        if FileManager.default.fileExists(atPath: otherURL.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: otherURL)
        }
        try run(
            "INSERT OR IGNORE INTO contents (account_id, content_key, content_state) VALUES (?, ?, 0)",
            [.text(accountID), .text(key)]
        )
        try run(
            """
            UPDATE contents SET content_state = ?, content_path = ?, last_accessed = ?
            WHERE account_id = ? AND content_key = ?
            """,
            [
                .integer(Int64(state.rawValue)),
                .text(name),
                .real(Date.now.timeIntervalSince1970),
                .text(accountID),
                .text(key)
            ]
        )
    }

    private func resetContent(_ key: String) throws {
        try run(
            "UPDATE contents SET content_state = 0, content_path = NULL WHERE account_id = ? AND content_key = ?",
            [.text(accountID), .text(key)]
        )
    }

    private func removeContentFiles(for key: String, path: String?) throws {
        var urls: Set<URL> = [
            mailDirectory.appendingPathComponent(fileName(for: key, state: .complete)),
            mailDirectory.appendingPathComponent(fileName(for: key, state: .body))
        ]
        if let path, !path.isEmpty {
            urls.insert(mailDirectory.appendingPathComponent(path))
        }
        for url in urls where FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: url)
        }
    }
}
