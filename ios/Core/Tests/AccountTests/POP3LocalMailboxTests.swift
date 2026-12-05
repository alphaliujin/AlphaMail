// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Account
import Foundation
import Testing

struct POP3LocalMailboxTests {
    @Test func pop3LocalMailboxes_haveStableIDsAndRoles() {
        let mailboxes: [Mailbox] = Account.localMailboxes()
        #expect(mailboxes.map(\.id) == ["local:sent", "local:drafts"])
        #expect(mailboxes[0].role == .sent)
        #expect(mailboxes[1].role == .drafts)
    }

    @Test func pop3LocalMailbox_listsStoredSent() async throws {
        let account: Account = Self.pop3Account()
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: LocalMailStore = LocalMailStore(accountID: account.id, directory: directory)
        Account.setLocalStore(store, for: account.id)
        _ = try await store.save(
            Self.rawMessage,
            kind: .sent,
            subject: "你好",
            recipients: ["you@example.com"],
            date: Date(timeIntervalSince1970: 0)
        )

        let sent: Mailbox = Account.localMailboxes()[0]
        let emails: [Email] = try await account.emails(inMailbox: sent)
        #expect(emails.count == 1)
        #expect(emails.first?.subject == "Hello")
        #expect(emails.first?.flags.contains(.seen) == true)
        #expect(emails.first?.mailboxName == "local:sent")

        let opened: Email = try await account.email(emails[0])
        #expect(opened.subject == "Hello")
    }

    @Test func pop3LocalMailbox_deletesStoredSent() async throws {
        let account: Account = Self.pop3Account()
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: LocalMailStore = LocalMailStore(accountID: account.id, directory: directory)
        Account.setLocalStore(store, for: account.id)
        _ = try await store.save(
            Self.rawMessage,
            kind: .sent,
            subject: "Hello",
            recipients: ["you@example.com"],
            date: Date()
        )

        let sent: Mailbox = Account.localMailboxes()[0]
        let email: Email = try await account.emails(inMailbox: sent)[0]
        try await account.delete(email)

        #expect(try await store.messages(.sent).isEmpty)
    }

    private static func pop3Account() -> Account {
        var account: Account = Account("me@example.com")
        account.servers = [
            Server(
                .pop3,
                connectionSecurity: .tls,
                authenticationType: .password,
                username: "me",
                hostname: "pop3.example.com",
                port: 995
            )
        ]
        return account
    }

    private static func temporaryDirectory() -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
    }

    private static let rawMessage: Data = Data(
        """
        From: me@example.com\r
        To: you@example.com\r
        Subject: Hello\r
        MIME-Version: 1.0\r
        Content-Type: text/plain; charset=UTF-8\r
        \r
        Body text\r

        """.utf8
    )
}
