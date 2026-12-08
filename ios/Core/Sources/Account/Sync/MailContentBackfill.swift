// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import IMAP
import MIME

private enum BackfillError: Error {
    case missingSection(SectionSpecifier)
}

extension MailSync {
    /// The age, in seconds, below which a message's complete raw form is fetched.
    private static let backfillWindow: TimeInterval = 30 * 24 * 60 * 60

    /// Upgrade a body-only cached message to its complete raw form, so its attachments download on demand.
    ///
    /// Called when a body-only cached message is opened (design §5.4 step 2). The cached body keeps serving until the
    /// fetch succeeds; a failed fetch returns `nil` and leaves the cache unchanged, so the caller keeps showing the
    /// cached body.
    ///
    /// The upgrade runs on the engine's dedicated connection, so it waits for an in-flight sync's command sequence to
    /// finish instead of interleaving its SELECT with the sync's mailbox-scoped fetches.
    public func upgradeContent(for email: Email) async -> Email? {
        guard let client: any SyncIMAPClient = imapClient else {
            return nil
        }
        guard let uid: UID = email.uid, let mailboxName: String = email.mailboxName else {
            return nil
        }
        guard (try? await store.contentState(for: email)) == .body else {
            return nil
        }
        await acquireConnection()
        defer { releaseConnection() }
        do {
            guard try await select(mailboxName, for: email) else {
                return nil
            }
            let data: Data = try await client.fetchComplete(uid: uid)
            try await store.saveRawMessage(data, for: email)
            let parsed: Email? = Email(rawMessage: data, uid: email.id, mailboxName: mailboxName)
            try await store.indexBody(
                subject: parsed?.subject ?? email.subject,
                text: Self.indexedText(text: parsed?.body?.text, html: parsed?.body?.html(.none)),
                for: ContentKey.forEmail(email)
            )
            return try? await store.emailContent(for: email)
        } catch {
            return nil
        }
    }

    /// Fetch content for the account's messages that still lack it, newest first.
    ///
    /// One message's failure doesn't stop the pass; it stays queued for the next one.
    public func backfillContent(limit: Int = 50) async throws {
        guard let imapClient else {
            return
        }
        let entries: [ContentBackfill] = try await store.contentsNeedingBackfill(limit: limit)
        for entry in entries {
            do {
                try await backfill(entry)
            } catch {
                // A failing message must not abort the pass.
            }
        }
        try await store.enforceContentLimit()
    }

    /// The `SectionSpecifier` for every `text/plain` and `text/html` leaf of a body structure.
    ///
    /// The top-level singlepart of an all-text message is fetched as `BODY[TEXT]`; nested text leaves are fetched by
    /// part number.
    static func textSections(in structure: BodyStructure) -> [SectionSpecifier] {
        switch structure {
        case .singlepart:
            guard structure.mediaType.topLevel == .text else {
                return []
            }
            return [SectionSpecifier(kind: .text)]
        case .multipart(let multipart):
            return Self.textSections(in: multipart.parts, parent: SectionSpecifier.Part([]))
        }
    }

    private static func textSections(in parts: [BodyStructure], parent: SectionSpecifier.Part) -> [SectionSpecifier] {
        var sections: [SectionSpecifier] = []
        for (index, child) in parts.enumerated() {
            let part: SectionSpecifier.Part = parent.appending(index + 1)
            switch child {
            case .singlepart:
                guard child.mediaType.topLevel == .text else {
                    continue
                }
                sections.append(SectionSpecifier(part: part))
            case .multipart(let multipart):
                sections += Self.textSections(in: multipart.parts, parent: part)
            }
        }
        return sections
    }

    /// Whether a body structure contains any attachment parts: non-text leaves, or parts with an attachment
    /// disposition.
    static func hasAttachments(in structure: BodyStructure) -> Bool {
        switch structure {
        case .singlepart(let singlepart):
            if case .basic = singlepart.kind {
                return true
            }
            return singlepart.extension?.dispositionAndLanguage?.disposition?.kind == .attachment
        case .multipart(let multipart):
            return multipart.parts.contains { hasAttachments(in: $0) }
        }
    }

    private func backfill(_ entry: ContentBackfill) async throws {
        guard let client: any SyncIMAPClient = imapClient else {
            return
        }
        guard let email: Email = try await store.email(forContentKey: entry.key),
            let uid: UID = email.uid,
            let mailboxName: String = email.mailboxName
        else {
            return
        }
        let state: ContentState = try await store.contentState(for: email)
        guard state != .complete else {
            return
        }
        let isRecent: Bool = (email.received ?? .distantPast) >= Date.now.addingTimeInterval(-Self.backfillWindow)
        if isRecent {
            try await backfillComplete(for: email, uid: uid, mailboxName: mailboxName, key: entry.key)
            return
        }
        // Older mail keeps its text-only body; it is never upgraded to the complete message.
        guard state == .metadata else {
            return
        }
        guard try await select(mailboxName, for: email) else {
            return
        }
        if let structure: BodyStructure = try await client.fetchBodyStructure(uid: uid) {
            let sections: [SectionSpecifier] = Self.textSections(in: structure)
            if !sections.isEmpty {
                let parts: [SectionSpecifier: Data] = try await client.fetchSections(uid: uid, sections: sections)
                let body: (html: String?, text: String?) = try Self.decodedBody(
                    from: parts,
                    sections: sections,
                    structure: structure
                )
                try await store.saveBody(html: body.html, text: body.text, for: email)
                if Self.hasAttachments(in: structure) {
                    try await store.setHasAttachments(true, for: email)
                }
                try await store.indexBody(
                    subject: email.subject,
                    text: Self.indexedText(text: body.text, html: body.html),
                    for: entry.key
                )
                return
            }
        }
        try await backfillComplete(for: email, uid: uid, mailboxName: mailboxName, key: entry.key)
    }

    private func backfillComplete(for email: Email, uid: UID, mailboxName: String, key: String) async throws {
        guard let client: any SyncIMAPClient = imapClient else {
            return
        }
        guard try await select(mailboxName, for: email) else {
            return
        }
        let data: Data = try await client.fetchComplete(uid: uid)
        try await store.saveRawMessage(data, for: email)
        let parsed: Email? = Email(rawMessage: data, uid: String(uid.rawValue), mailboxName: mailboxName)
        if parsed?.body?.attachments.contains(where: {
            if case .attachment = $0.contentDisposition { true } else { false }
        }) == true {
            try await store.setHasAttachments(true, for: email)
        }
        try await store.indexBody(
            subject: parsed?.subject ?? email.subject,
            text: Self.indexedText(text: parsed?.body?.text, html: parsed?.body?.html(.none)),
            for: key
        )
    }

    /// Select the email's mailbox for a fetch, returning `false` when its UIDVALIDITY no longer matches.
    private func select(_ mailboxName: String, for email: Email) async throws -> Bool {
        guard let client: any SyncIMAPClient = imapClient else {
            return false
        }
        let status: MailboxSyncStatus = try await client.select(mailbox: mailboxName)
        guard let stored: UIDValidity = email.uidValidity, let selected: UIDValidity = status.uidValidity else {
            return true
        }
        return stored == selected
    }

    private static func decodedBody(
        from parts: [SectionSpecifier: Data],
        sections: [SectionSpecifier],
        structure: BodyStructure
    ) throws -> (html: String?, text: String?) {
        var html: String = ""
        var text: String = ""
        for section in sections {
            guard let data: Data = parts[section], let leaf: BodyStructure = structure.find(section.part) else {
                throw BackfillError.missingSection(section)
            }
            let string: String = try Self.decode(data, leaf: leaf)
            if String(leaf.mediaType.sub) == "html" {
                html += string
            } else {
                text += string
            }
        }
        return (html.isEmpty ? nil : html, text.isEmpty ? nil : text)
    }

    /// The text to index for full-text search: the plain text body, or the HTML body with its tags stripped.
    static func indexedText(text: String?, html: String?) -> String? {
        guard let text, !text.isEmpty else {
            return html?.htmlTagsStripped().htmlEntitiesDecoded()
        }
        return text
    }

    private static func decode(_ data: Data, leaf: BodyStructure) throws -> String {
        guard case .singlepart(let part) = leaf else {
            return String(decoding: data, as: UTF8.self)
        }
        let transfer: ContentTransferEncoding? = part.fields.encoding.flatMap {
            ContentTransferEncoding(rawValue: String($0))
        }
        let charset: String? = part.fields.parameters["charset"] ?? part.fields.parameters["CHARSET"]
        let encoding: String.Encoding = charset.flatMap { MIME.CharacterSet(rawValue: $0) }?.encoding ?? .utf8
        return try String(transfer, data: data, encoding: encoding)
    }
}

extension MailStore {
    /// The newest message that references a content key, with its mailbox name and UIDVALIDITY.
    func email(forContentKey key: String) throws -> Email? {
        let rows: [[SQLiteValue]] = try database.query(
            """
            SELECT \(Self.messageColumns), mailbox
            FROM messages
            WHERE account_id = ? AND content_key = ?
            ORDER BY received DESC, uid DESC
            LIMIT 1
            """,
            [.text(accountID), .text(key)]
        )
        guard let row: [SQLiteValue] = rows.first, let mailboxName: String = row[9].text else {
            return nil
        }
        let mailbox: Mailbox = Mailbox(mailboxName)
        let uidValidity: UIDValidity? = try self.mailbox(named: mailboxName)?.uidValidity
        return email(from: Array(row.prefix(9)), in: mailbox, uidValidity: uidValidity)
    }
}
