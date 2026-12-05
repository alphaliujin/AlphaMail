// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Account
import Foundation
import Testing

struct MailboxCacheTests {
    @Test func saveAndLoad_roundTripsListFields() async throws {
        let directory: URL = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let cache: MailboxCache = MailboxCache(accountID: UUID(), directory: directory)
        let mailbox: Mailbox = Mailbox("INBOX", role: .inbox, id: "INBOX")
        let email: Email = Email(
            from: [EmailAddress("sender@example.com", label: "Sender")],
            to: [EmailAddress("you@example.com")],
            received: Date(timeIntervalSince1970: 1_000),
            subject: "报告",
            flags: [.seen],
            uid: UID(rawValue: 42),
            id: "message-1"
        )
        try await cache.save([email], mailbox: mailbox)

        let loaded: [Email] = await cache.emails(for: mailbox)
        #expect(loaded.count == 1)
        #expect(loaded[0].subject == "报告")
        #expect(loaded[0].from.first?.addresses.first?.value == "sender@example.com")
        #expect(loaded[0].from.first?.addresses.first?.label == "Sender")
        #expect(loaded[0].to.first?.addresses.first?.value == "you@example.com")
        #expect(loaded[0].flags.contains(.seen))
        #expect(loaded[0].uid == UID(rawValue: 42))
        #expect(loaded[0].received == Date(timeIntervalSince1970: 1_000))
        #expect(loaded[0].id == "message-1")
    }

    @Test func emails_returnsEmpty_whenCacheIsMissingOrCorrupt() async throws {
        let directory: URL = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let cache: MailboxCache = MailboxCache(accountID: UUID(), directory: directory)
        let mailbox: Mailbox = Mailbox("INBOX", role: .inbox, id: "INBOX")
        #expect(await cache.emails(for: mailbox).isEmpty)

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: await cache.fileURL(for: mailbox))
        #expect(await cache.emails(for: mailbox).isEmpty)
    }

    @Test func separateMailboxes_doNotOverwriteEachOther() async throws {
        let directory: URL = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let cache: MailboxCache = MailboxCache(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox, id: "INBOX")
        let archive: Mailbox = Mailbox("Archive/2026", role: .archive, id: "Archive/2026")
        try await cache.save([Email(subject: "收件箱", id: "1")], mailbox: inbox)
        try await cache.save([Email(subject: "归档", id: "2")], mailbox: archive)

        #expect(await cache.emails(for: inbox).map(\.subject) == ["收件箱"])
        #expect(await cache.emails(for: archive).map(\.subject) == ["归档"])
    }
}
