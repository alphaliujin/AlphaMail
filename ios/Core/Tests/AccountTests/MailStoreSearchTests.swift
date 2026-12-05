// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Account
import Foundation
import Testing

struct MailStoreSearchTests {
    @Test func search_matchesChineseSubstring() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let email: Email = Email(
            received: Date(timeIntervalSince1970: 1_700_000_000),
            messageID: ["<cn@example.com>"],
            subject: "周报",
            uid: UID(1),
            mailboxName: "INBOX"
        )

        try await store.insert([email], in: inbox)
        let key: String = ContentKey.forEmail(email)
        try await store.indexBody(subject: "周报", text: "本周项目进度报告已完成", for: key)
        try await store.indexBody(subject: "周报", text: "本周项目进度报告已完成", for: key)

        let results: [Email] = try await store.search("进度报告", in: inbox)
        #expect(results.map(\.uid) == [UID(1)])
        #expect(results.first?.subject == "周报")
        #expect(results.first?.mailboxName == "INBOX")
    }

    @Test func search_matchesEnglishSubstring() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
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
        try await store.indexBody(subject: "Notes", text: "review the weekly report", for: ContentKey.forEmail(older))
        try await store.indexBody(subject: "Report", text: "quarterly report attached", for: ContentKey.forEmail(newer))

        let results: [Email] = try await store.search("report", in: inbox)
        #expect(results.map(\.uid) == [UID(2), UID(1)])
    }

    @Test func search_scopesToMailbox() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let allMail: Mailbox = Mailbox("All Mail", role: .archive)
        let inboxEmail: Email = Email(
            received: Date(timeIntervalSince1970: 1_700_000_000),
            messageID: ["<shared@example.com>"],
            subject: "Shared",
            uid: UID(1),
            mailboxName: "INBOX"
        )
        let archiveEmail: Email = Email(
            received: Date(timeIntervalSince1970: 1_700_000_000),
            messageID: ["<shared@example.com>"],
            subject: "Shared",
            uid: UID(2),
            mailboxName: "All Mail"
        )

        try await store.insert([inboxEmail], in: inbox)
        try await store.insert([archiveEmail], in: allMail)
        try await store.indexBody(subject: "Shared", text: "project report body", for: "shared@example.com")

        let inboxResults: [Email] = try await store.search("report", in: inbox)
        #expect(inboxResults.map(\.uid) == [UID(1)])
        #expect(inboxResults.map(\.mailboxName) == ["INBOX"])

        let archiveResults: [Email] = try await store.search("report", in: allMail)
        #expect(archiveResults.map(\.uid) == [UID(2)])
        #expect(archiveResults.map(\.mailboxName) == ["All Mail"])
    }

    @Test func search_shortQueryFallsBackToLike() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let email: Email = Email(
            received: Date(timeIntervalSince1970: 1_700_000_000),
            messageID: ["<short@example.com>"],
            subject: "周报",
            uid: UID(1),
            mailboxName: "INBOX"
        )

        try await store.insert([email], in: inbox)
        try await store.indexBody(subject: "周报", text: "本周项目进度报告已完成", for: ContentKey.forEmail(email))

        let results: [Email] = try await store.search("报告", in: inbox)
        #expect(results.map(\.uid) == [UID(1)])
    }

    @Test func search_handlesQuotesInQuery() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let email: Email = Email(
            received: Date(timeIntervalSince1970: 1_700_000_000),
            messageID: ["<quote@example.com>"],
            subject: "Greeting",
            uid: UID(1),
            mailboxName: "INBOX"
        )

        try await store.insert([email], in: inbox)
        try await store.indexBody(subject: "Greeting", text: "he said \"bonjour\" to all", for: ContentKey.forEmail(email))

        let results: [Email] = try await store.search("said \"bonjour\"", in: inbox)
        #expect(results.map(\.uid) == [UID(1)])
    }

    @Test func search_shortQueryEscapesWildcards() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let percent: Email = Email(
            received: Date(timeIntervalSince1970: 1_700_000_000),
            messageID: ["<percent@example.com>"],
            subject: "Progress",
            uid: UID(1),
            mailboxName: "INBOX"
        )
        let digits: Email = Email(
            received: Date(timeIntervalSince1970: 1_700_000_000),
            messageID: ["<digits@example.com>"],
            subject: "Code",
            uid: UID(2),
            mailboxName: "INBOX"
        )

        try await store.insert([percent, digits], in: inbox)
        try await store.indexBody(subject: "Progress", text: "progress 50% complete", for: ContentKey.forEmail(percent))
        try await store.indexBody(subject: "Code", text: "code 0123 here", for: ContentKey.forEmail(digits))

        let results: [Email] = try await store.search("0%", in: inbox)
        #expect(results.map(\.uid) == [UID(1)])
    }

    @Test func search_returnsEmpty_whenQueryIsBlank() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)

        #expect(try await store.search("   ", in: Mailbox("INBOX")).isEmpty)
    }

    private static func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }
}
