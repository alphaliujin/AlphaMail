// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import CryptoKit
@testable import Account
import Foundation
import Testing

struct MailStoreContentTests {
    @Test func content_roundTripsRawMessage() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let email: Email = Email(subject: "A", uid: UID(1), mailboxName: "INBOX")

        try await store.insert([email], in: Mailbox("INBOX", role: .inbox))
        try await store.saveRawMessage(Data("Subject: A\r\n\r\nhello".utf8), for: email)

        #expect(try await store.contentState(for: email) == .complete)
        let loaded: Email? = try await store.emailContent(for: email)
        #expect(loaded?.subject == "A")
        #expect(loaded?.body?.text?.contains("hello") == true)
    }

    @Test func content_dedupsFile_forTwoMailboxRows() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inboxEmail: Email = Email(messageID: ["<same@example.com>"], subject: "Same", uid: UID(1), mailboxName: "INBOX")
        let archiveEmail: Email = Email(messageID: ["<same@example.com>"], subject: "Same", uid: UID(2), mailboxName: "All Mail")
        let rawMessage: Data = Data("Subject: Same\r\n\r\nshared body".utf8)

        try await store.insert([inboxEmail], in: Mailbox("INBOX", role: .inbox))
        try await store.insert([archiveEmail], in: Mailbox("All Mail", role: .archive))
        try await store.saveRawMessage(rawMessage, for: inboxEmail)
        try await store.saveRawMessage(rawMessage, for: archiveEmail)

        let digest: String = SHA256.hash(data: Data("same@example.com".utf8))
            .map { String(format: "%02x", Int($0)) }
            .joined()
        #expect(Self.contentFiles(in: directory) == ["\(digest).eml"])
        #expect(try await store.storageUsage() == rawMessage.count)
        #expect(try await store.emailContent(for: inboxEmail)?.body?.text?.contains("shared body") == true)
        #expect(try await store.emailContent(for: archiveEmail)?.body?.text?.contains("shared body") == true)
    }

    @Test func content_roundTripsBodyJSON() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let older: Email = Email(
            received: Date(timeIntervalSince1970: 1_700_000_000),
            messageID: ["<body@example.com>"],
            subject: "Older",
            uid: UID(1),
            mailboxName: "INBOX"
        )
        let newer: Email = Email(
            received: Date(timeIntervalSince1970: 1_700_000_100),
            messageID: ["<body@example.com>"],
            subject: "Newer",
            uid: UID(2),
            mailboxName: "All Mail"
        )

        try await store.insert([older], in: Mailbox("INBOX", role: .inbox))
        try await store.insert([newer], in: Mailbox("All Mail", role: .archive))
        try await store.saveBody(html: "<p>hi</p>", text: "hi", for: older)

        #expect(try await store.contentState(for: newer) == .body)
        #expect(Self.contentFiles(in: directory).allSatisfy { $0.hasSuffix(".json") })
        let loaded: Email = try #require(try await store.emailContent(for: older))
        #expect(loaded.subject == "Older")
        #expect(loaded.uid == UID(1))
        #expect(loaded.mailboxName == "INBOX")
        #expect(loaded.body?.text == "hi")
        #expect(loaded.body?.html(.none) == "<p>hi</p>")
        #expect(loaded.body?.attachments.isEmpty == true)
    }

    @Test func content_bodyRoundTrip_marksUncachedAttachments() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let withAttachment: Email = Email(
            messageID: ["<attached@example.com>"],
            subject: "Attached",
            uid: UID(1),
            mailboxName: "INBOX"
        )
        let withoutAttachment: Email = Email(
            messageID: ["<plain@example.com>"],
            subject: "Plain",
            uid: UID(2),
            mailboxName: "INBOX"
        )

        try await store.insert([withAttachment, withoutAttachment], in: Mailbox("INBOX", role: .inbox))
        try await store.saveBody(html: nil, text: "body", for: withAttachment)
        try await store.saveBody(html: nil, text: "body", for: withoutAttachment)
        try await store.setHasAttachments(true, for: withAttachment)

        let attached: Email = try #require(try await store.emailContent(for: withAttachment))
        #expect(attached.body?.attachments.isEmpty == true)
        #expect(attached.hasUncachedAttachments)
        let plain: Email = try #require(try await store.emailContent(for: withoutAttachment))
        #expect(!plain.hasUncachedAttachments)
    }

    @Test func content_completeRoundTrip_neverMarksUncachedAttachments() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let email: Email = Email(subject: "Complete", uid: UID(1), mailboxName: "INBOX")

        try await store.insert([email], in: Mailbox("INBOX", role: .inbox))
        try await store.saveRawMessage(Data("Subject: Complete\r\n\r\nbody".utf8), for: email)
        try await store.setHasAttachments(true, for: email)

        let loaded: Email? = try await store.emailContent(for: email)
        #expect(loaded?.hasUncachedAttachments == false)
    }

    @Test func content_backfillOrdersByNewestReceived() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let oldDate: Date = Date(timeIntervalSince1970: 1_700_000_000)
        let middleDate: Date = Date(timeIntervalSince1970: 1_700_000_100)
        let newDate: Date = Date(timeIntervalSince1970: 1_700_000_200)
        let old: Email = Email(received: oldDate, messageID: ["<old@example.com>"], uid: UID(1), mailboxName: "INBOX")
        let complete: Email = Email(received: newDate, messageID: ["<complete@example.com>"], uid: UID(2), mailboxName: "INBOX")
        let metadata: Email = Email(received: middleDate, messageID: ["<metadata@example.com>"], uid: UID(3), mailboxName: "INBOX")

        try await store.insert([old, complete, metadata], in: Mailbox("INBOX", role: .inbox))
        try await store.saveBody(html: nil, text: "old", for: old)
        try await store.saveRawMessage(Data("Subject: Complete\r\n\r\nbody".utf8), for: complete)

        let backfill: [ContentBackfill] = try await store.contentsNeedingBackfill(limit: 10)
        #expect(
            backfill == [
                ContentBackfill(key: "metadata@example.com", received: middleDate),
                ContentBackfill(key: "old@example.com", received: oldDate)
            ]
        )
        #expect(try await store.contentsNeedingBackfill(limit: 1).map(\.key) == ["metadata@example.com"])
    }

    @Test func content_evictsLeastRecentlyUsed() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let a: Email = Email(messageID: ["<a@example.com>"], uid: UID(1), mailboxName: "INBOX")
        let b: Email = Email(messageID: ["<b@example.com>"], uid: UID(2), mailboxName: "INBOX")
        let c: Email = Email(messageID: ["<c@example.com>"], uid: UID(3), mailboxName: "INBOX")
        let rawA: Data = Data(("Subject: A\r\n\r\n" + String(repeating: "a", count: 100)).utf8)
        let rawB: Data = Data(("Subject: B\r\n\r\n" + String(repeating: "b", count: 200)).utf8)
        let rawC: Data = Data(("Subject: C\r\n\r\n" + String(repeating: "c", count: 300)).utf8)

        try await store.insert([a, b, c], in: inbox)
        try await store.saveRawMessage(rawA, for: a)
        try await store.saveRawMessage(rawB, for: b)
        try await store.saveRawMessage(rawC, for: c)
        #expect(try await store.storageUsage() == rawA.count + rawB.count + rawC.count)

        try await store.evictIfNeeded(exceeding: rawA.count + rawB.count + rawC.count)
        #expect(try await store.contentState(for: a) == .complete)

        try await store.run("UPDATE contents SET last_accessed = 1 WHERE content_key = ?", [.text("a@example.com")])
        try await store.run("UPDATE contents SET last_accessed = 2 WHERE content_key = ?", [.text("b@example.com")])
        try await store.run("UPDATE contents SET last_accessed = 3 WHERE content_key = ?", [.text("c@example.com")])

        try await store.evictIfNeeded(exceeding: rawB.count + rawC.count)
        #expect(try await store.contentState(for: a) == .metadata)
        #expect(try await store.emailContent(for: a) == nil)
        #expect(try await store.contentState(for: b) == .complete)
        #expect(try await store.contentState(for: c) == .complete)
        #expect(try await store.storageUsage() == rawB.count + rawC.count)

        try await store.evictIfNeeded(exceeding: rawC.count)
        #expect(try await store.contentState(for: b) == .metadata)
        #expect(try await store.contentState(for: c) == .complete)
        #expect(try await store.storageUsage() == rawC.count)
        #expect(Self.contentFiles(in: directory).count == 1)

        try await store.evictIfNeeded(exceeding: 0)
        #expect(try await store.storageUsage() == 0)
        #expect(Self.contentFiles(in: directory).isEmpty)
        #expect(try await store.contentState(for: c) == .metadata)
    }

    @Test func content_markAccessed_movesContentToNewest() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let a: Email = Email(messageID: ["<a@example.com>"], uid: UID(1), mailboxName: "INBOX")
        let b: Email = Email(messageID: ["<b@example.com>"], uid: UID(2), mailboxName: "INBOX")
        let rawA: Data = Data("Subject: A\r\n\r\na".utf8)

        try await store.insert([a, b], in: inbox)
        try await store.saveRawMessage(rawA, for: a)
        try await store.saveRawMessage(Data("Subject: B\r\n\r\nb".utf8), for: b)
        try await store.run("UPDATE contents SET last_accessed = 1 WHERE content_key = ?", [.text("a@example.com")])
        try await store.run("UPDATE contents SET last_accessed = 2 WHERE content_key = ?", [.text("b@example.com")])

        try await store.markAccessed("a@example.com")
        try await store.evictIfNeeded(exceeding: rawA.count)

        #expect(try await store.contentState(for: a) == .complete)
        #expect(try await store.contentState(for: b) == .metadata)
        #expect(try await store.storageUsage() == rawA.count)
    }

    @Test func content_missingFile_resetsState() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let email: Email = Email(subject: "A", uid: UID(1), mailboxName: "INBOX")

        try await store.insert([email], in: Mailbox("INBOX", role: .inbox))
        try await store.saveRawMessage(Data("Subject: A\r\n\r\nhello".utf8), for: email)
        for file: String in Self.contentFiles(in: directory) {
            try FileManager.default.removeItem(
                at: directory.appendingPathComponent("Mail", isDirectory: true).appendingPathComponent(file)
            )
        }

        #expect(try await store.emailContent(for: email) == nil)
        #expect(try await store.contentState(for: email) == .metadata)
        #expect(try await store.contentsNeedingBackfill(limit: 10).map(\.key) == ["INBOX:1"])
    }

    @Test func content_reclaimsUnreferencedFiles() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let allMail: Mailbox = Mailbox("All Mail", role: .archive)
        let inboxEmail: Email = Email(messageID: ["<shared@example.com>"], subject: "Shared", uid: UID(1), mailboxName: "INBOX")
        let archiveEmail: Email = Email(messageID: ["<shared@example.com>"], subject: "Shared", uid: UID(2), mailboxName: "All Mail")

        try await store.insert([inboxEmail], in: inbox)
        try await store.insert([archiveEmail], in: allMail)
        try await store.saveRawMessage(Data("Subject: Shared\r\n\r\nbody".utf8), for: inboxEmail)

        try await store.deleteMailbox(inbox)
        try await store.reclaimUnreferencedContent()
        #expect(Self.contentFiles(in: directory).count == 1)
        #expect(try await store.contentState(for: archiveEmail) == .complete)

        try await store.deleteMailbox(allMail)
        try await store.reclaimUnreferencedContent()
        #expect(Self.contentFiles(in: directory).isEmpty)
        #expect(try await store.storageUsage() == 0)
        #expect(try await store.contentsNeedingBackfill(limit: 10).isEmpty)
    }

    @Test func content_clearAllContent() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let a: Email = Email(messageID: ["<a@example.com>"], uid: UID(1), mailboxName: "INBOX")
        let b: Email = Email(messageID: ["<b@example.com>"], uid: UID(2), mailboxName: "INBOX")

        try await store.insert([a, b], in: inbox)
        try await store.saveRawMessage(Data("Subject: A\r\n\r\na".utf8), for: a)
        try await store.saveBody(html: nil, text: "b", for: b)

        try await store.clearAllContent()
        #expect(try await store.storageUsage() == 0)
        #expect(Self.contentFiles(in: directory).isEmpty)
        #expect(try await store.contentState(for: a) == .metadata)
        #expect(try await store.contentState(for: b) == .metadata)
        #expect(try await store.emailContent(for: a) == nil)
        #expect(try await store.contentsNeedingBackfill(limit: 10).count == 2)
    }

    @Test func content_refreshesHeadersStoredBeforeCharsetSupport() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let stale: Email = Email(
            from: [EmailAddress("postmaster@eqmail.com", label: "=?gb2312?B?w7/I1bj0wOvTyrz+1arSqg==?=")],
            received: Date(timeIntervalSince1970: 1_796_587_200),
            messageID: ["<gb2312@example.com>"],
            subject: "=?gb2312?B?w7/I1bj0wOvTyrz+1arSqg==?=(2026-12-06 12:00:00 +0800)",
            uid: UID(1),
            mailboxName: "INBOX"
        )
        let raw: String = [
            "From: =?gb2312?B?w7/I1bj0wOvTyrz+1arSqg==?= <postmaster@eqmail.com>",
            "To: recipient@example.com",
            "Subject: =?gb2312?B?w7/I1bj0wOvTyrz+1arSqg==?=(2026-12-06 12:00:00 +0800)",
            "Date: Sun, 06 Dec 2026 12:00:00 +0800",
            "Message-ID: <gb2312@example.com>",
            "Content-Type: text/html; charset=\"GB2312\"",
            "Content-Transfer-Encoding: base64",
            "",
            "PHA+w7/I1bj0wOvTyrz+1arSqjwvcD4=",
            ""
        ].joined(separator: "\r\n")

        try await store.insert([stale], in: inbox)
        try await store.saveRawMessage(Data(raw.utf8), for: stale)

        try await store.refreshStoredHeaders()

        let messages: [Email] = try await store.messages(in: inbox)
        #expect(messages.count == 1)
        #expect(messages.first?.subject == "每日隔离邮件摘要(2026-12-06 12:00:00 +0800)")
        #expect(messages.first?.from.first?.addresses.first?.label == "每日隔离邮件摘要")
        #expect(try await store.search("每日隔离", in: inbox).count == 1)
    }

    @Test func content_refreshesSubjectStoredEmpty() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let stale: Email = Email(
            from: [EmailAddress("est-shouquan@esafenet.com")],
            received: Date(timeIntervalSince1970: 1_796_087_410),
            messageID: ["<8bit@example.com>"],
            subject: "",
            uid: UID(2),
            mailboxName: "INBOX"
        )
        let raw: String = [
            "From: est-shouquan@esafenet.com",
            "To: recipient@example.com",
            "Subject: ",
            " =?utf-8?b?W+aOiOadg+ezu+e7n13llK7liY3mtYvor5Xoh6rliqjljJbnlLPor7fml6Xlv5c=?=",
            "Date: Tue, 01 Dec 2026 09:30:10 +0800",
            "Message-ID: <8bit@example.com>",
            "Content-Type: text/plain; charset=\"utf-8\"",
            "Content-Transfer-Encoding: 8bit",
            "",
            "你好",
            ""
        ].joined(separator: "\r\n")

        try await store.insert([stale], in: inbox)
        try await store.saveRawMessage(Data(raw.utf8), for: stale)

        try await store.refreshStoredHeaders()

        let messages: [Email] = try await store.messages(in: inbox)
        #expect(messages.first?.subject == "[授权系统]售前测试自动化申请日志")
    }

    @Test func content_refreshesSubjectsTruncatedByOlderBuilds() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let stale: Email = Email(
            from: [EmailAddress("ct_rsv@biz.ctrip.com")],
            received: Date(timeIntervalSince1970: 1_796_087_410),
            messageID: ["<split@example.com>"],
            subject: "机票成交",
            uid: UID(3),
            mailboxName: "INBOX"
        )
        let raw: String = [
            "From: ct_rsv@biz.ctrip.com",
            "Subject: =?utf-8?B?5oKo5pyJ5LiA5p2h5paw5rWB56iL5pS25paHOumUgOWUrumh?=",
            " =?utf-8?B?ueebrua1i+ivleeUs+ivtyAtIDQzOTgyMg==?=",
            "Date: Wed, 25 Nov 2026 20:19:46 +0800",
            "Message-ID: <split@example.com>",
            "Content-Type: text/plain; charset=\"utf-8\"",
            "",
            "你好",
            ""
        ].joined(separator: "\r\n")

        try await store.insert([stale], in: inbox)
        try await store.saveRawMessage(Data(raw.utf8), for: stale)

        try await store.refreshStoredHeaders()

        let messages: [Email] = try await store.messages(in: inbox)
        #expect(messages.first?.subject == "您有一条新流程收文:销售项目测试申请 - 439822")
    }

    @Test func content_defaultLimitIsTwoGiB() {
        #expect(MailStore.defaultContentLimit == 2 * 1024 * 1024 * 1024)
    }

    @Test func content_enforceContentLimit_evictsOverLimit() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let email: Email = Email(messageID: ["<limited@example.com>"], uid: UID(1), mailboxName: "INBOX")
        try await store.insert([email], in: Mailbox("INBOX", role: .inbox))
        try await store.saveRawMessage(Data("Subject: Limited\r\n\r\nbody".utf8), for: email)
        #expect(try await store.contentState(for: email) == .complete)

        try await store.enforceContentLimit(exceeding: 0)

        #expect(try await store.contentState(for: email) == .metadata)
        #expect(try await store.storageUsage() == 0)
    }

    private static func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }

    private static func contentFiles(in directory: URL) -> [String] {
        let mailDirectory: URL = directory.appendingPathComponent("Mail", isDirectory: true)
        guard
            let files: [String] = try? FileManager.default.contentsOfDirectory(
                atPath: mailDirectory.path(percentEncoded: false)
            )
        else {
            return []
        }
        return files.sorted()
    }
}
