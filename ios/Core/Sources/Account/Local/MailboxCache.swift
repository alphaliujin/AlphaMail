// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// Caches a mailbox's message list on this device so the list can still be shown offline.
///
/// Only the fields the list shows are stored: addresses, subject, dates, flags, UID and message id. Message bodies
/// are not cached, so opening a cached message still needs the network.
public actor MailboxCache {
    private struct CachedAddress: Codable {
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

    private struct CachedEmail: Codable {
        let from: [CachedAddress]
        let sender: [CachedAddress]
        let replyTo: [CachedAddress]
        let to: [CachedAddress]
        let cc: [CachedAddress]
        let bcc: [CachedAddress]
        let subject: String?
        let received: Date?
        let sent: Date?
        let messageID: [String]
        let flags: [String]
        let uid: UInt32?
        let mailboxName: String?
        let id: String

        init(_ email: Email) {
            self.from = email.from.flatMap(\.addresses).map(CachedAddress.init)
            self.sender = email.sender.flatMap(\.addresses).map(CachedAddress.init)
            self.replyTo = email.replyTo.flatMap(\.addresses).map(CachedAddress.init)
            self.to = email.to.flatMap(\.addresses).map(CachedAddress.init)
            self.cc = email.cc.flatMap(\.addresses).map(CachedAddress.init)
            self.bcc = email.bcc.flatMap(\.addresses).map(CachedAddress.init)
            self.subject = email.subject
            self.received = email.received
            self.sent = email.sent
            self.messageID = email.messageID
            self.flags = email.flags.map { String($0) }
            self.uid = email.uid?.rawValue
            self.mailboxName = email.mailboxName
            self.id = email.id
        }

        var email: Email {
            Email(
                from: from.map(\.address),
                sender: sender.map(\.address),
                replyTo: replyTo.map(\.address),
                to: to.map(\.address),
                bcc: bcc.map(\.address),
                cc: cc.map(\.address),
                received: received,
                sent: sent,
                messageID: messageID,
                subject: subject,
                flags: Set(flags.compactMap { Flag($0) }),
                uid: uid.map { UID(rawValue: $0) },
                mailboxName: mailboxName,
                id: id
            )
        }
    }

    private let directory: URL

    /// Make a cache for one account.
    ///
    /// - Parameters:
    ///   - accountID: The account whose message lists are cached.
    ///   - directory: Where to store the lists. Defaults to
    ///     `Application Support/AlphaMail/Accounts/<accountID>/MailboxCache`.
    public init(accountID: UUID, directory: URL? = nil) {
        self.directory =
            directory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AlphaMail", isDirectory: true)
            .appendingPathComponent("Accounts", isDirectory: true)
            .appendingPathComponent(accountID.uuidString, isDirectory: true)
            .appendingPathComponent("MailboxCache", isDirectory: true)
    }

    /// Replace a mailbox's cached list with the messages just loaded.
    public func save(_ emails: [Email], mailbox: Mailbox) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data: Data = try JSONEncoder().encode(emails.map(CachedEmail.init))
        try data.write(to: fileURL(for: mailbox), options: .atomic)
    }

    /// The cached messages for a mailbox, newest first; empty when there is no readable cache.
    public func emails(for mailbox: Mailbox) -> [Email] {
        guard let data: Data = try? Data(contentsOf: fileURL(for: mailbox)),
            let cached: [CachedEmail] = try? JSONDecoder().decode([CachedEmail].self, from: data)
        else {
            return []
        }
        return cached.map(\.email)
    }

    func fileURL(for mailbox: Mailbox) -> URL {
        let name: String = mailbox.id.isEmpty ? mailbox.name : mailbox.id
        let safe: [Character] = name.map { character in
            character.isLetter || character.isNumber || character == "-" || character == "_" ? character : "_"
        }
        return directory.appendingPathComponent("mailbox-\(String(safe)).json")
    }
}
