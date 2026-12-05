// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Account
import Foundation
import Testing

struct AccountLocalReadTests {
    @Test func localRead_returnsCachedRawMessage_withoutNetwork() async throws {
        let account: Account = Self.imapAccount()
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: account.id, directory: directory)
        Account.setMailStore(store, for: account.id)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        try await store.upsert(mailbox: inbox, uidValidity: 7, uidNext: 2, highestModSeq: nil, lastSync: .now)
        let reference: Email = Email(
            received: Date(timeIntervalSince1970: 1_700_000_000),
            messageID: ["<cached@example.com>"],
            subject: "Cached",
            uid: UID(1),
            mailboxName: "INBOX",
            uidValidity: 7
        )
        try await store.saveRawMessage(
            Data("Subject: Cached\r\n\r\nThis body is only in the local store.".utf8),
            for: reference
        )

        let cached: Email = try await account.email(reference)

        #expect(cached.subject == "Cached")
        #expect(cached.body?.text?.contains("only in the local store") == true)
        #expect(cached.body?.attachments.isEmpty == true)
    }

    @Test func localRead_bodyOnly_returnsTextWithoutAttachments() async throws {
        let account: Account = Self.imapAccount()
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: account.id, directory: directory)
        Account.setMailStore(store, for: account.id)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        try await store.upsert(mailbox: inbox, uidValidity: 7, uidNext: 3, highestModSeq: nil, lastSync: .now)
        let reference: Email = Email(
            received: Date(timeIntervalSince1970: 1_700_000_100),
            messageID: ["<body@example.com>"],
            subject: "Body only",
            uid: UID(2),
            mailboxName: "INBOX",
            uidValidity: 7
        )
        try await store.saveBody(html: "<p>Offline body</p>", text: "Offline body", for: reference)

        let cached: Email = try await account.email(reference)

        #expect(cached.subject == "Body only")
        #expect(cached.uid == UID(2))
        #expect(cached.body?.text == "Offline body")
        #expect(cached.body?.html(.none) == "<p>Offline body</p>")
        #expect(cached.body?.attachments.isEmpty == true)
    }

    @Test func localRead_skipsCache_whenUIDValidityChanged() async throws {
        let account: Account = Self.imapAccount()
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: account.id, directory: directory)
        Account.setMailStore(store, for: account.id)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        try await store.upsert(mailbox: inbox, uidValidity: 7, uidNext: 2, highestModSeq: nil, lastSync: .now)
        let reference: Email = Email(
            received: Date(timeIntervalSince1970: 1_700_000_000),
            messageID: ["<stale@example.com>"],
            subject: "Stale",
            uid: UID(1),
            mailboxName: "INBOX",
            uidValidity: 7
        )
        try await store.saveRawMessage(Data("Subject: Stale\r\n\r\nstale body".utf8), for: reference)
        let stale: Email = Email(
            received: Date(timeIntervalSince1970: 1_700_000_000),
            messageID: ["<stale@example.com>"],
            subject: "Stale",
            uid: UID(1),
            mailboxName: "INBOX",
            uidValidity: 8
        )

        await #expect(throws: IMAPError.self) {
            let _: Email = try await account.email(stale)
        }
    }

    @Test func searchLocal_usesStoreIndex() async throws {
        let account: Account = Self.imapAccount()
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: account.id, directory: directory)
        Account.setMailStore(store, for: account.id)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let older: Email = Email(
            received: Date(timeIntervalSince1970: 1_700_000_000),
            messageID: ["<old@example.com>"],
            subject: "Notes",
            uid: UID(1),
            mailboxName: "INBOX"
        )
        let newer: Email = Email(
            received: Date(timeIntervalSince1970: 1_700_000_100),
            messageID: ["<new@example.com>"],
            subject: "Report",
            uid: UID(2),
            mailboxName: "INBOX"
        )
        try await store.insert([older, newer], in: inbox)
        try await store.indexBody(subject: "Notes", text: "weekly report attached", for: ContentKey.forEmail(older))
        try await store.indexBody(subject: "Report", text: "quarterly report attached", for: ContentKey.forEmail(newer))

        let results: [Email] = try await account.searchLocal("report", in: inbox)

        #expect(results.map(\.uid) == [UID(2), UID(1)])
        #expect(results.map(\.mailboxName) == ["INBOX", "INBOX"])
    }

    @Test func search_usesLocalIndex_whenMailboxSynced() async throws {
        let account: Account = Self.imapAccount()
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: account.id, directory: directory)
        Account.setMailStore(store, for: account.id)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        try await store.upsert(mailbox: inbox, uidValidity: 7, uidNext: 2, highestModSeq: nil, lastSync: .now)
        let reference: Email = Email(
            received: Date(timeIntervalSince1970: 1_700_000_000),
            messageID: ["<idx@example.com>"],
            subject: "Indexed",
            uid: UID(1),
            mailboxName: "INBOX",
            uidValidity: 7
        )
        try await store.insert([reference], in: inbox)
        try await store.saveBody(html: nil, text: "distinct offline phrase", for: reference)
        try await store.indexBody(subject: "Indexed", text: "distinct offline phrase", for: ContentKey.forEmail(reference))

        let results: [Email] = try await account.search("distinct offline phrase", in: inbox)

        #expect(results.map(\.uid) == [UID(1)])
        // Search rows carry no body; opening the result hydrates it from the cached content.
        let opened: Email = try await account.email(results[0])
        #expect(opened.body?.text == "distinct offline phrase")
    }

    @Test func search_fallsBackToServer_whenMailboxNotSynced() async throws {
        let account: Account = Self.imapAccount()
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: account.id, directory: directory)
        Account.setMailStore(store, for: account.id)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let reference: Email = Email(
            received: Date(timeIntervalSince1970: 1_700_000_000),
            messageID: ["<unsynced@example.com>"],
            subject: "Unsynced",
            uid: UID(1),
            mailboxName: "INBOX"
        )
        try await store.insert([reference], in: inbox)
        try await store.indexBody(subject: "Unsynced", text: "only in the store", for: ContentKey.forEmail(reference))

        // The mailbox was never synced, so the search must not use the store and fails against the missing server.
        await #expect(throws: (any Error).self) {
            let _: [Email] = try await account.search("only in the store", in: inbox)
        }
    }

    @Test func pop3Search_usesLocalIndex_andOpensResultByUIDL() async throws {
        let account: Account = Self.pop3Account()
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: account.id, directory: directory)
        Account.setMailStore(store, for: account.id)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        try await store.upsert(mailbox: inbox, uidValidity: nil, uidNext: nil, highestModSeq: nil, lastSync: .now)
        let reference: Email = Email(
            received: Date(timeIntervalSince1970: 1_700_000_000),
            messageID: ["<pop@example.com>"],
            subject: "POP",
            uid: UID(7),
            mailboxName: "INBOX"
        )
        try await store.insert([reference], in: inbox)
        try await store.insertPOP3Mapping(uidl: "uidl-7", uid: UID(7), in: inbox)
        try await store.saveRawMessage(
            Data("Subject: POP\r\n\r\nsearchable pop3 phrase".utf8),
            for: reference
        )
        try await store.indexBody(subject: "POP", text: "searchable pop3 phrase", for: ContentKey.forEmail(reference))

        let results: [Email] = try await account.search("searchable pop3 phrase", in: inbox)

        #expect(results.map(\.id) == ["uidl-7"])
        #expect(results.map(\.uid) == [UID(7)])
        let opened: Email = try await account.email(results[0])
        #expect(opened.id == "uidl-7")
        #expect(opened.body?.text == "searchable pop3 phrase")
    }

    private static func imapAccount() -> Account {
        Account("me@example.com")
    }

    private static func pop3Account() -> Account {
        Account(name: "me@example.com", identities: ["me@example.com"], servers: [Server(.pop3)])
    }

    private static func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }
}
