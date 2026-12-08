// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Account
import Foundation
import Testing

struct MailStoreTests {
    @Test func store_insertsAndReadsMessages() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)

        try await store.upsert(mailbox: inbox, uidValidity: UIDValidity(1), uidNext: UID(3), highestModSeq: nil, lastSync: .now)
        try await store.insert(
            [Email(subject: "A", uid: UID(1), mailboxName: "INBOX"), Email(subject: "B", uid: UID(2), mailboxName: "INBOX")],
            in: inbox
        )

        let messages: [Email] = try await store.messages(in: inbox)
        #expect(messages.map(\.subject) == ["B", "A"])
        #expect(messages.allSatisfy { $0.body == nil })
        #expect(try await store.localUIDs(in: inbox) == [UID(1), UID(2)])
        #expect(try await store.messageCount() == 2)
    }

    @Test func store_dedupsContentKeys_acrossMailboxes() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let allMail: Mailbox = Mailbox("All Mail", role: .archive)

        try await store.insert(
            [Email(messageID: ["<same@example.com>"], subject: "Same", uid: UID(1), mailboxName: "INBOX")],
            in: inbox
        )
        try await store.insert(
            [Email(messageID: ["<same@example.com>"], subject: "Same", uid: UID(2), mailboxName: "All Mail")],
            in: allMail
        )

        let database: SQLiteDatabase = try SQLiteDatabase(path: directory.appending(path: "AlphaMail.sqlite"))
        #expect(try database.query("SELECT COUNT(*) FROM contents") == [[.integer(1)]])
        #expect(
            try database.query("SELECT COUNT(*) FROM messages WHERE content_key = ?", [.text("same@example.com")])
                == [[.integer(2)]]
        )
    }

    @Test func store_deleteMailbox_removesRows() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)

        try await store.upsert(mailbox: inbox, uidValidity: UIDValidity(1), uidNext: nil, highestModSeq: nil, lastSync: nil)
        try await store.insert([Email(subject: "A", uid: UID(1), mailboxName: "INBOX")], in: inbox)

        try await store.deleteMailbox(inbox)

        #expect(try await store.messages(in: inbox).isEmpty)
        #expect(try await store.mailbox(named: "INBOX") == nil)
        #expect(try await store.localUIDs(in: inbox).isEmpty)
        #expect(try await store.messageCount() == 0)
    }

    @Test func store_upsertsAndReadsMailbox() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let lastSync: Date = Date(timeIntervalSince1970: 1_700_000_000)

        try await store.upsert(mailbox: inbox, uidValidity: UIDValidity(42), uidNext: UID(100), highestModSeq: 12_345, lastSync: lastSync)

        let stored: StoredMailbox = try #require(try await store.mailbox(named: "INBOX"))
        #expect(stored.name == "INBOX")
        #expect(stored.role == .inbox)
        #expect(stored.uidValidity == UIDValidity(42))
        #expect(stored.uidNext == UID(100))
        #expect(stored.highestModSeq == 12_345)
        #expect(stored.lastSync == lastSync)

        try await store.upsert(mailbox: inbox, uidValidity: UIDValidity(43), uidNext: nil, highestModSeq: nil, lastSync: nil)

        let updated: StoredMailbox = try #require(try await store.mailbox(named: "INBOX"))
        #expect(updated.uidValidity == UIDValidity(43))
        #expect(updated.uidNext == nil)
        #expect(updated.highestModSeq == nil)
        #expect(updated.lastSync == nil)
    }

    @Test func store_roundTripsAddressesAndFlags() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let received: Date = Date(timeIntervalSince1970: 1_700_000_000)
        let sent: Date = Date(timeIntervalSince1970: 1_699_999_000)

        try await store.insert(
            [
                Email(
                    from: [EmailAddress("alice@example.com", label: "Alice")],
                    sender: [EmailAddress("sender@example.com")],
                    replyTo: [EmailAddress("reply@example.com", label: "Reply")],
                    to: [EmailAddress("bob@example.com", label: "Bob")],
                    bcc: [EmailAddress("bcc@example.com")],
                    cc: [EmailAddress("cc@example.com", label: "CC")],
                    received: received,
                    sent: sent,
                    messageID: ["<m1@example.com>"],
                    threadID: ["t1"],
                    inReplyTo: ["<m0@example.com>"],
                    subject: "Hello",
                    flags: [.seen, .flagged],
                    uid: UID(7),
                    mailboxName: "INBOX"
                )
            ],
            in: inbox
        )

        let stored: Email = try #require(try await store.messages(in: inbox).first)
        #expect(stored.from.first?.addresses.first?.value == "alice@example.com")
        #expect(stored.from.first?.addresses.first?.label == "Alice")
        #expect(stored.sender.first?.addresses.first?.value == "sender@example.com")
        #expect(stored.replyTo.first?.addresses.first?.label == "Reply")
        #expect(stored.to.first?.addresses.first?.value == "bob@example.com")
        #expect(stored.bcc.first?.addresses.first?.value == "bcc@example.com")
        #expect(stored.cc.first?.addresses.first?.label == "CC")
        #expect(stored.received == received)
        #expect(stored.sent == sent)
        #expect(stored.messageID == ["<m1@example.com>"])
        #expect(stored.threadID == ["t1"])
        #expect(stored.inReplyTo == ["<m0@example.com>"])
        #expect(stored.subject == "Hello")
        #expect(stored.flags == [.seen, .flagged])
        #expect(stored.uid == UID(7))
        #expect(stored.mailboxName == "INBOX")

        try await store.setFlags([.seen], in: inbox, uid: UID(7))
        #expect(try await store.messages(in: inbox).first?.flags == [.seen])
    }

    @Test func store_deleteMessages_removesOnlyGivenUIDs() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)

        try await store.insert(
            [Email(subject: "A", uid: UID(1), mailboxName: "INBOX"), Email(subject: "B", uid: UID(2), mailboxName: "INBOX")],
            in: inbox
        )

        try await store.deleteMessages(in: inbox, uids: [UID(1)])

        #expect(try await store.localUIDs(in: inbox) == [UID(2)])
        #expect(try await store.messageCount() == 1)
    }

    @Test func contentKey_normalizesMessageIDs() {
        #expect(ContentKey.forEmail(Email(messageID: ["<abc@example.com>"], uid: UID(5), mailboxName: "INBOX")) == "abc@example.com")
        #expect(ContentKey.forEmail(Email(messageID: ["<ABC@Example.com>"], uid: UID(5), mailboxName: "INBOX")) == "ABC@Example.com")
        #expect(ContentKey.forEmail(Email(messageID: [" <abc@example.com> "], uid: UID(5))) == "abc@example.com")
        #expect(
            ContentKey.forEmail(Email(messageID: ["<first@example.com>", "<second@example.com>"], uid: UID(5)))
                == "second@example.com"
        )
        #expect(ContentKey.forEmail(Email(messageID: ["<>"], uid: UID(5), mailboxName: "INBOX")) == "INBOX:5")
        #expect(ContentKey.forEmail(Email(uid: UID(5), mailboxName: "INBOX")) == "INBOX:5")
        #expect(ContentKey.forEmail(Email()) == ":0")
    }

    @Test func store_createsContentKeyIndex() throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try MailStore(accountID: UUID(), directory: directory)

        let database: SQLiteDatabase = try SQLiteDatabase(path: directory.appending(path: "AlphaMail.sqlite"))
        let indexes: [[SQLiteValue]] = try database.query("PRAGMA index_list(messages)")
        #expect(indexes.contains { $0[1].text == "messages_content_key" })
    }

    @Test func database_usesWriteAheadLog() throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let database: SQLiteDatabase = try SQLiteDatabase(path: directory.appending(path: "test.sqlite"))

        #expect(try database.query("PRAGMA journal_mode").first?.first?.text == "wal")
        #expect(try database.query("PRAGMA synchronous").first?.first?.integer == 1)
    }

    @Test func store_pagesMessagesNewestFirst() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        try await store.insert(
            [
                Email(subject: "A", uid: UID(1), mailboxName: "INBOX"),
                Email(subject: "B", uid: UID(2), mailboxName: "INBOX"),
                Email(subject: "C", uid: UID(3), mailboxName: "INBOX"),
                Email(subject: "D", uid: UID(4), mailboxName: "INBOX"),
                Email(subject: "E", uid: UID(5), mailboxName: "INBOX")
            ],
            in: inbox
        )

        let page: [Email] = try await store.messages(in: inbox, limit: 2, offset: 2)
        #expect(page.map(\.subject) == ["C", "B"])
    }

    @Test func store_excludesAccountDirectoryFromBackup() throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try MailStore(accountID: UUID(), directory: directory)

        let values: URLResourceValues = try directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }

    @Test func store_protectsDatabaseFile() throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try MailStore(accountID: UUID(), directory: directory)

        #if os(iOS)
        let attributes: [FileAttributeKey: Any] = try FileManager.default.attributesOfItem(
            atPath: directory.appending(path: "AlphaMail.sqlite").path(percentEncoded: false)
        )
        #expect(attributes[.protectionKey] as? FileProtectionType == .completeUntilFirstUserAuthentication)
        #endif
    }

    private static func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }
}
