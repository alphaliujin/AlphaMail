// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// Full-text search over the message content cached by ``MailStore``.
///
/// Content is indexed in an FTS5 table using the trigram tokenizer, which matches substrings of Chinese and English
/// text. Queries shorter than three characters cannot produce a trigram, so they fall back to a `LIKE` scan.
extension MailStore {
    private func prepareSearchIndex() throws {
        try database.execute(
            "CREATE VIRTUAL TABLE IF NOT EXISTS messages_fts USING fts5(content_key UNINDEXED, subject, body, tokenize='trigram')"
        )
    }

    /// Add or replace the search index entry for one email.
    ///
    /// - Parameters:
    ///   - subject: The email's subject.
    ///   - text: The email's plain text body.
    ///   - key: The content key of the email.
    public func indexBody(subject: String?, text: String?, for key: String) throws {
        try prepareSearchIndex()
        try run("DELETE FROM messages_fts WHERE content_key = ?", [.text(key)])
        try run(
            "INSERT INTO messages_fts (content_key, subject, body) VALUES (?, ?, ?)",
            [.text(key), subject.map(SQLiteValue.text) ?? .null, text.map(SQLiteValue.text) ?? .null]
        )
    }

    /// Search the cached message content of one mailbox, newest first.
    ///
    /// - Parameters:
    ///   - query: The text to search for, matched as a substring of the subject or body.
    ///   - mailbox: The mailbox to search.
    ///   - limit: The maximum number of messages to return.
    /// - Returns: Matching emails, ordered by received date, newest first.
    public func search(_ query: String, in mailbox: Mailbox, limit: Int = 200) throws -> [Email] {
        let query: String = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, limit > 0 else {
            return []
        }
        try prepareSearchIndex()
        try preparePOP3Mapping()
        let uidValidity: UIDValidity? = try self.mailbox(named: mailbox.name)?.uidValidity
        let matched: String
        let matchValues: [SQLiteValue]
        if query.count < 3 {
            let pattern: String = "%\(Self.likeEscaped(query))%"
            matched = "SELECT content_key FROM messages_fts WHERE messages_fts.subject LIKE ? ESCAPE '\\' OR messages_fts.body LIKE ? ESCAPE '\\'"
            matchValues = [.text(pattern), .text(pattern)]
        } else {
            matched = "SELECT content_key FROM messages_fts WHERE messages_fts MATCH ?"
            matchValues = [.text("\"\(query.replacingOccurrences(of: "\"", with: "\"\""))\"")]
        }
        // Materialized so the search index is scanned once instead of once per message row. The UIDL join gives POP3
        // rows their UIDL identity, so opening a result reaches the same message the list shows.
        let rows: [[SQLiteValue]] = try database.query(
            """
            WITH matched AS MATERIALIZED (\(matched))
            SELECT \(Self.messageColumnsQualified), pm.uidl
            FROM matched JOIN messages AS m ON m.content_key = matched.content_key
            LEFT JOIN pop3_messages AS pm
              ON pm.account_id = m.account_id AND pm.mailbox = m.mailbox AND pm.uid = m.uid
            WHERE m.account_id = ? AND m.mailbox = ?
            ORDER BY m.received DESC
            LIMIT ?
            """,
            matchValues + [.text(accountID), .text(mailbox.name), .integer(Int64(limit))]
        )
        return rows.map { email(from: Array($0.prefix(9)), in: mailbox, uidValidity: uidValidity, id: $0[9].text) }
    }

    private static func likeEscaped(_ query: String) -> String {
        query
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }
}
