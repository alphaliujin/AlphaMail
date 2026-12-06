// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Account
import Foundation
import Testing

struct MailContentBackfillTests {
    @Test func backfill_recentMetadata_fetchesCompleteMessageAndIndexesIt() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let email: Email = Email(
            received: Date(timeIntervalSinceNow: -60),
            messageID: ["<recent@example.com>"],
            subject: "Recent",
            uid: UID(1),
            mailboxName: "INBOX"
        )
        try await store.insert([email], in: inbox)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: UIDValidity(1), uidNext: nil, highestModSeq: nil)
        )
        client.rawMessages[UID(1)] = Data("Subject: Recent\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nunique recent body".utf8)
        let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)

        try await sync.backfillContent()

        #expect(client.selectedMailboxes == ["INBOX"])
        #expect(client.completeRequests == [UID(1)])
        #expect(client.structureRequests.isEmpty)
        #expect(try await store.contentState(for: email) == .complete)
        #expect(try await store.emailContent(for: email)?.body?.text == "unique recent body")
        #expect(try await store.search("unique recent body", in: inbox).map(\.uid) == [UID(1)])
    }

    @Test func backfill_oldMetadata_fetchesTextSectionsAndSavesBody() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let email: Email = Email(
            received: Date(timeIntervalSinceNow: -60 * 86_400),
            messageID: ["<old@example.com>"],
            subject: "Old",
            uid: UID(2),
            mailboxName: "INBOX"
        )
        try await store.insert([email], in: inbox)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: nil, uidNext: nil, highestModSeq: nil)
        )
        client.structures[UID(2)] = BodyStructure.multipart(
            BodyStructure.Multipart(
                parts: [
                    Self.textPart("plain", encoding: "7BIT", charset: "utf-8"),
                    Self.textPart("html", encoding: "7BIT", charset: "utf-8")
                ],
                mediaSubtype: "alternative",
                extension: nil
            )
        )
        client.sections[UID(2)] = [
            SectionSpecifier(part: [1]): Data("plain body words".utf8),
            SectionSpecifier(part: [2]): Data("<p>html body words</p>".utf8)
        ]
        let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)

        try await sync.backfillContent()

        #expect(client.completeRequests.isEmpty)
        #expect(client.structureRequests == [UID(2)])
        #expect(client.sectionRequests.count == 1)
        #expect(client.sectionRequests[0].uid == UID(2))
        #expect(client.sectionRequests[0].sections == [SectionSpecifier(part: [1]), SectionSpecifier(part: [2])])
        #expect(try await store.contentState(for: email) == .body)
        let loaded: Email = try #require(try await store.emailContent(for: email))
        #expect(loaded.body?.text == "plain body words")
        #expect(loaded.body?.html(.none) == "<p>html body words</p>")
        #expect(try await store.search("plain body words", in: inbox).map(\.uid) == [UID(2)])
    }

    @Test func backfill_oldBodyContent_isSkippedWithoutNetwork() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let email: Email = Email(
            received: Date(timeIntervalSinceNow: -60 * 86_400),
            messageID: ["<bodied@example.com>"],
            subject: "Bodied",
            uid: UID(3),
            mailboxName: "INBOX"
        )
        try await store.insert([email], in: inbox)
        try await store.saveBody(html: nil, text: "already cached", for: email)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: nil, uidNext: nil, highestModSeq: nil)
        )
        let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)

        try await sync.backfillContent()

        #expect(client.selectedMailboxes.isEmpty)
        #expect(client.completeRequests.isEmpty)
        #expect(client.structureRequests.isEmpty)
        #expect(client.sectionRequests.isEmpty)
        #expect(try await store.contentState(for: email) == .body)
    }

    @Test func backfill_oldMailWithoutStructure_degradesToCompleteMessage() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let email: Email = Email(
            received: Date(timeIntervalSinceNow: -60 * 86_400),
            messageID: ["<structureless@example.com>"],
            subject: "Degraded",
            uid: UID(4),
            mailboxName: "INBOX"
        )
        try await store.insert([email], in: inbox)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: nil, uidNext: nil, highestModSeq: nil)
        )
        client.rawMessages[UID(4)] = Data("Subject: Degraded\r\n\r\ndegraded complete body".utf8)
        let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)

        try await sync.backfillContent()

        #expect(client.structureRequests == [UID(4)])
        #expect(client.completeRequests == [UID(4)])
        #expect(client.sectionRequests.isEmpty)
        #expect(try await store.contentState(for: email) == .complete)
        #expect(try await store.emailContent(for: email)?.body?.text?.contains("degraded complete body") == true)
    }

    @Test func backfill_oldMailWithoutTextSections_degradesToCompleteMessage() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let email: Email = Email(
            received: Date(timeIntervalSinceNow: -60 * 86_400),
            messageID: ["<image-only@example.com>"],
            subject: "Image only",
            uid: UID(5),
            mailboxName: "INBOX"
        )
        try await store.insert([email], in: inbox)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: nil, uidNext: nil, highestModSeq: nil)
        )
        client.structures[UID(5)] = .singlepart(
            BodyStructure.Singlepart(
                kind: .basic(Media.MediaType(topLevel: "image", sub: "jpeg")),
                fields: Self.fields("BASE64"),
                extension: nil
            )
        )
        client.rawMessages[UID(5)] = Data("Subject: Image only\r\n\r\npicture bytes".utf8)
        let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)

        try await sync.backfillContent()

        #expect(client.structureRequests == [UID(5)])
        #expect(client.sectionRequests.isEmpty)
        #expect(client.completeRequests == [UID(5)])
        #expect(try await store.contentState(for: email) == .complete)
    }

    @Test func backfill_decodesBase64AndQuotedPrintableTextParts() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let email: Email = Email(
            received: Date(timeIntervalSinceNow: -60 * 86_400),
            messageID: ["<encoded@example.com>"],
            subject: "Encoded",
            uid: UID(6),
            mailboxName: "INBOX"
        )
        try await store.insert([email], in: inbox)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: nil, uidNext: nil, highestModSeq: nil)
        )
        client.structures[UID(6)] = .multipart(
            BodyStructure.Multipart(
                parts: [
                    Self.textPart("plain", encoding: "BASE64", charset: "UTF-8"),
                    Self.textPart("html", encoding: "QUOTED-PRINTABLE", charset: "UTF-8")
                ],
                mediaSubtype: "alternative",
                extension: nil
            )
        )
        client.sections[UID(6)] = [
            SectionSpecifier(part: [1]): Data("naïve plain text 日本語".utf8).base64EncodedData(),
            SectionSpecifier(part: [2]): Data("<p>t=C3=ABst</p>".utf8)
        ]
        let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)

        try await sync.backfillContent()

        let loaded: Email = try #require(try await store.emailContent(for: email))
        #expect(loaded.body?.text == "naïve plain text 日本語")
        #expect(loaded.body?.html(.none) == "<p>tëst</p>")
    }

    @Test func backfill_failingKey_doesNotStopLaterKeys() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let failing: Email = Email(
            received: Date(timeIntervalSinceNow: -60 * 86_400),
            messageID: ["<failing@example.com>"],
            subject: "Failing",
            uid: UID(7),
            mailboxName: "INBOX"
        )
        let healthy: Email = Email(
            received: Date(timeIntervalSinceNow: -90 * 86_400),
            messageID: ["<healthy@example.com>"],
            subject: "Healthy",
            uid: UID(8),
            mailboxName: "INBOX"
        )
        try await store.insert([failing, healthy], in: inbox)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: nil, uidNext: nil, highestModSeq: nil)
        )
        client.structures[UID(7)] = Self.textPart("plain", encoding: "7BIT")
        client.structures[UID(8)] = Self.textPart("plain", encoding: "7BIT")
        client.sectionsErrors[UID(7)] = FakeClientError()
        client.sections[UID(8)] = [SectionSpecifier.text: Data("healthy body words".utf8)]
        let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)

        try await sync.backfillContent()

        #expect(try await store.contentState(for: failing) == .metadata)
        #expect(try await store.contentState(for: healthy) == .body)
        #expect(try await store.search("healthy body words", in: inbox).map(\.uid) == [UID(8)])
    }

    @Test func sync_runsBackfillBeforeCompleted() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let email: Email = Email(
            received: Date(timeIntervalSinceNow: -60),
            messageID: ["<synced@example.com>"],
            subject: "Synced",
            uid: UID(1),
            mailboxName: "INBOX"
        )
        try await store.insert([email], in: inbox)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: UIDValidity(1), uidNext: nil, highestModSeq: nil)
        )
        client.uids = [UID(1)]
        client.rawMessages[UID(1)] = Data("Subject: Synced\r\n\r\nsynced body".utf8)
        let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)
        let stream: AsyncStream<SyncEvent> = await sync.events()

        await sync.sync(mailboxes: [inbox])

        var events: [SyncEvent] = []
        for await event in stream {
            events.append(event)
            if event == .completed {
                break
            }
        }
        #expect(events == [.mailboxStarted("INBOX"), .mailboxFinished("INBOX"), .completed])
        #expect(try await store.contentState(for: email) == .complete)
    }

    @Test func backfill_topLevelSinglepartText_fetchesTextSection() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let email: Email = Email(
            received: Date(timeIntervalSinceNow: -60 * 86_400),
            messageID: ["<singlepart@example.com>"],
            subject: "Singlepart",
            uid: UID(9),
            mailboxName: "INBOX"
        )
        try await store.insert([email], in: inbox)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: nil, uidNext: nil, highestModSeq: nil)
        )
        client.structures[UID(9)] = Self.textPart("plain", encoding: "7BIT")
        client.sections[UID(9)] = [SectionSpecifier.text: Data("single part body".utf8)]
        let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)

        try await sync.backfillContent()

        #expect(client.sectionRequests.count == 1)
        #expect(client.sectionRequests[0].sections == [SectionSpecifier.text])
        #expect(try await store.contentState(for: email) == .body)
        let loaded: Email = try #require(try await store.emailContent(for: email))
        #expect(loaded.body?.text == "single part body")
    }

    @Test func backfill_uidValidityMismatch_skipsKey() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let email: Email = Email(
            received: Date(timeIntervalSinceNow: -60),
            messageID: ["<mismatch@example.com>"],
            subject: "Mismatch",
            uid: UID(10),
            mailboxName: "INBOX"
        )
        try await store.insert([email], in: inbox)
        try await store.upsert(mailbox: inbox, uidValidity: UIDValidity(5), uidNext: nil, highestModSeq: nil, lastSync: nil)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: UIDValidity(9), uidNext: nil, highestModSeq: nil)
        )
        let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)

        try await sync.backfillContent()

        #expect(client.selectedMailboxes == ["INBOX"])
        #expect(client.completeRequests.isEmpty)
        #expect(client.structureRequests.isEmpty)
        #expect(try await store.contentState(for: email) == .metadata)
    }

    @Test func backfill_missingSection_keepsKeyQueuedForRetry() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let email: Email = Email(
            received: Date(timeIntervalSinceNow: -60 * 86_400),
            messageID: ["<partial@example.com>"],
            subject: "Partial",
            uid: UID(11),
            mailboxName: "INBOX"
        )
        try await store.insert([email], in: inbox)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: nil, uidNext: nil, highestModSeq: nil)
        )
        client.structures[UID(11)] = .multipart(
            BodyStructure.Multipart(
                parts: [
                    Self.textPart("plain", encoding: "7BIT"),
                    Self.textPart("html", encoding: "7BIT")
                ],
                mediaSubtype: "alternative",
                extension: nil
            )
        )
        // The server omits part 2, so the fetch is incomplete.
        client.sections[UID(11)] = [SectionSpecifier(part: [1]): Data("only the plain part".utf8)]
        let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)

        try await sync.backfillContent()

        #expect(client.sectionRequests.count == 1)
        #expect(try await store.contentState(for: email) == .metadata)
        #expect(try await store.emailContent(for: email) == nil)
        #expect(try await store.search("only the plain part", in: inbox).isEmpty)
    }

    @Test func backfill_htmlOnlyBody_indexesStrippedText() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let email: Email = Email(
            received: Date(timeIntervalSinceNow: -60 * 86_400),
            messageID: ["<html-only@example.com>"],
            subject: "HTML only",
            uid: UID(12),
            mailboxName: "INBOX"
        )
        try await store.insert([email], in: inbox)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: nil, uidNext: nil, highestModSeq: nil)
        )
        client.structures[UID(12)] = Self.textPart("html", encoding: "7BIT")
        client.sections[UID(12)] = [SectionSpecifier.text: Data("<p>distinct html phrase</p>".utf8)]
        let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)

        try await sync.backfillContent()

        #expect(try await store.contentState(for: email) == .body)
        #expect(try await store.search("distinct html phrase", in: inbox).map(\.uid) == [UID(12)])
    }

    @Test func backfill_bodyWithAttachment_marksAttachmentNeedingNetwork() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let email: Email = Email(
            received: Date(timeIntervalSinceNow: -60 * 86_400),
            messageID: ["<attached-old@example.com>"],
            subject: "Attached old",
            uid: UID(13),
            mailboxName: "INBOX"
        )
        try await store.insert([email], in: inbox)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: nil, uidNext: nil, highestModSeq: nil)
        )
        client.structures[UID(13)] = .multipart(
            BodyStructure.Multipart(
                parts: [
                    Self.textPart("plain", encoding: "7BIT"),
                    Self.attachmentPart("pdf")
                ],
                mediaSubtype: "mixed",
                extension: nil
            )
        )
        client.sections[UID(13)] = [SectionSpecifier(part: [1]): Data("body text".utf8)]
        let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)

        try await sync.backfillContent()

        #expect(try await store.contentState(for: email) == .body)
        let loaded: Email = try #require(try await store.emailContent(for: email))
        #expect(loaded.hasUncachedAttachments)
        #expect(loaded.body?.attachments.isEmpty == true)
    }

    @Test func bodyStructure_detectsAttachmentDisposition() {
        let structure: BodyStructure = .singlepart(
            BodyStructure.Singlepart(
                kind: .text(BodyStructure.Singlepart.Text(mediaSubtype: Media.Subtype("plain"), lineCount: 0)),
                fields: Self.fields("7BIT"),
                extension: BodyStructure.Singlepart.Extension(
                    digest: nil,
                    dispositionAndLanguage: BodyStructure.DispositionAndLanguage(
                        disposition: BodyStructure.Disposition(kind: .attachment, parameters: [:])
                    )
                )
            )
        )

        #expect(MailSync.hasAttachments(in: structure))
    }

    @Test func upgrade_bodyOnlyContent_fetchesCompleteAndPersists() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let email: Email = Email(
            received: Date(timeIntervalSinceNow: -60 * 86_400),
            messageID: ["<upgrade@example.com>"],
            subject: "Upgrade",
            uid: UID(14),
            mailboxName: "INBOX"
        )
        try await store.insert([email], in: inbox)
        try await store.upsert(mailbox: inbox, uidValidity: UIDValidity(1), uidNext: nil, highestModSeq: nil, lastSync: nil)
        try await store.saveBody(html: nil, text: "cached body", for: email)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: UIDValidity(1), uidNext: nil, highestModSeq: nil)
        )
        client.rawMessages[UID(14)] = Data("Subject: Upgrade\r\nContent-Type: text/plain; charset=utf-8\r\n\r\ncomplete body".utf8)
        let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)

        let upgraded: Email? = await sync.upgradeContent(for: email)

        #expect(upgraded?.body?.text == "complete body")
        #expect(client.selectedMailboxes == ["INBOX"])
        #expect(client.completeRequests == [UID(14)])
        #expect(try await store.contentState(for: email) == .complete)
        let cached: Email = try #require(try await store.emailContent(for: email))
        #expect(cached.body?.text == "complete body")
        #expect(try await store.search("complete body", in: inbox).map(\.uid) == [UID(14)])
    }

    @Test func upgrade_fetchFailure_keepsBodyOnlyCache() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let email: Email = Email(
            received: Date(timeIntervalSinceNow: -60 * 86_400),
            messageID: ["<offline@example.com>"],
            subject: "Offline",
            uid: UID(15),
            mailboxName: "INBOX"
        )
        try await store.insert([email], in: inbox)
        try await store.upsert(mailbox: inbox, uidValidity: UIDValidity(1), uidNext: nil, highestModSeq: nil, lastSync: nil)
        try await store.saveBody(html: nil, text: "still cached", for: email)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: UIDValidity(1), uidNext: nil, highestModSeq: nil)
        )
        client.completeErrors[UID(15)] = FakeClientError()
        let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)

        let upgraded: Email? = await sync.upgradeContent(for: email)

        #expect(upgraded == nil)
        #expect(try await store.contentState(for: email) == .body)
        let cached: Email = try #require(try await store.emailContent(for: email))
        #expect(cached.body?.text == "still cached")
    }

    @Test func upgrade_completeOrMetadataContent_isNoop() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let complete: Email = Email(
            received: Date(timeIntervalSinceNow: -60),
            messageID: ["<done@example.com>"],
            subject: "Done",
            uid: UID(16),
            mailboxName: "INBOX"
        )
        let metadataOnly: Email = Email(
            received: Date(timeIntervalSinceNow: -60),
            messageID: ["<bare@example.com>"],
            subject: "Bare",
            uid: UID(17),
            mailboxName: "INBOX"
        )
        try await store.insert([complete, metadataOnly], in: inbox)
        try await store.saveRawMessage(Data("Subject: Done\r\n\r\nbody".utf8), for: complete)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: UIDValidity(1), uidNext: nil, highestModSeq: nil)
        )
        let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)

        #expect(await sync.upgradeContent(for: complete) == nil)
        #expect(await sync.upgradeContent(for: metadataOnly) == nil)

        #expect(client.completeRequests.isEmpty)
        #expect(client.selectedMailboxes.isEmpty)
    }

    @Test func upgrade_waitsForInFlightSyncBeforeUsingConnection() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let archive: Mailbox = Mailbox("Archive", role: .archive)
        let email: Email = Email(
            received: Date(timeIntervalSinceNow: -60 * 86_400),
            messageID: ["<race@example.com>"],
            subject: "Race",
            uid: UID(1),
            mailboxName: "Archive"
        )
        try await store.insert([email], in: archive)
        try await store.saveBody(html: nil, text: "cached body", for: email)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: UIDValidity(1), uidNext: nil, highestModSeq: nil)
        )
        // The mailboxes report different UID sets: if the upgrade's SELECT of Archive lands between the sync's SELECT
        // of INBOX and its SEARCH, the sync would read Archive's UIDs and store them into INBOX.
        client.uidsByMailbox = ["INBOX": [UID(1)], "Archive": [UID(99)]]
        client.rawMessages[UID(1)] = Data("Subject: Race\r\n\r\ncomplete race body".utf8)
        let gate: SelectGate = SelectGate()
        client.gatedSelectMailbox = "INBOX"
        client.selectGate = gate
        let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)

        let syncTask: Task<Void, Never> = Task {
            await sync.sync(mailboxes: [inbox])
        }
        await gate.waitUntilStarted()
        let upgradeTask: Task<Email?, Never> = Task {
            await sync.upgradeContent(for: email)
        }
        try await Task.sleep(for: .milliseconds(100))
        // The upgrade's command sequence must not begin while the sync's is mid-flight.
        #expect(client.selectedMailboxes == ["INBOX"])
        #expect(client.completeRequests.isEmpty)

        await gate.open()
        await syncTask.value
        let upgraded: Email? = await upgradeTask.value

        #expect(try await store.localUIDs(in: inbox) == [UID(1)])
        #expect(try await store.localUIDs(in: archive) == [UID(1)])
        #expect(upgraded?.body?.text == "complete race body")
        #expect(try await store.contentState(for: email) == .complete)
    }

    private static func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }

    private static func fields(_ encoding: String, charset: String? = nil) -> BodyStructure.Fields {
        var fields: BodyStructure.Fields = BodyStructure.Fields(
            parameters: [:],
            id: nil,
            contentDescription: nil,
            encoding: BodyStructure.Encoding(encoding),
            octetCount: 0
        )
        if let charset {
            fields.parameters["charset"] = charset
        }
        return fields
    }

    private static func textPart(_ subtype: String, encoding: String, charset: String? = nil) -> BodyStructure {
        .singlepart(
            BodyStructure.Singlepart(
                kind: .text(BodyStructure.Singlepart.Text(mediaSubtype: Media.Subtype(subtype), lineCount: 0)),
                fields: Self.fields(encoding, charset: charset),
                extension: nil
            )
        )
    }

    private static func attachmentPart(_ subtype: String) -> BodyStructure {
        .singlepart(
            BodyStructure.Singlepart(
                kind: .basic(Media.MediaType(topLevel: .application, sub: Media.Subtype(subtype))),
                fields: Self.fields("BASE64"),
                extension: nil
            )
        )
    }
}

private struct FakeClientError: Error {}

private actor SelectGate {
    private var started: Bool = false
    private var opened: Bool = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private var openWaiters: [CheckedContinuation<Void, Never>] = []

    func enter() async {
        started = true
        for waiter in startWaiters {
            waiter.resume()
        }
        startWaiters.removeAll()
        guard !opened else {
            return
        }
        await withCheckedContinuation { openWaiters.append($0) }
    }

    func waitUntilStarted() async {
        guard !started else {
            return
        }
        await withCheckedContinuation { startWaiters.append($0) }
    }

    func open() {
        opened = true
        for waiter in openWaiters {
            waiter.resume()
        }
        openWaiters.removeAll()
    }
}

private final class FakeSyncIMAPClient: SyncIMAPClient, @unchecked Sendable {
    let status: MailboxSyncStatus
    var uids: [UID] = []
    var uidsByMailbox: [String: [UID]] = [:]
    var rawMessages: [UID: Data] = [:]
    var structures: [UID: BodyStructure] = [:]
    var sections: [UID: [SectionSpecifier: Data]] = [:]
    var completeErrors: [UID: any Error] = [:]
    var structureErrors: [UID: any Error] = [:]
    var sectionsErrors: [UID: any Error] = [:]
    var gatedSelectMailbox: String?
    var selectGate: SelectGate?

    private(set) var selectedMailboxes: [String] = []
    private(set) var currentSelection: String?
    private(set) var completeRequests: [UID] = []
    private(set) var structureRequests: [UID] = []
    private(set) var sectionRequests: [(uid: UID, sections: [SectionSpecifier])] = []

    init(status: MailboxSyncStatus) {
        self.status = status
    }

    func select(mailbox: String) async throws -> MailboxSyncStatus {
        selectedMailboxes.append(mailbox)
        currentSelection = mailbox
        if mailbox == gatedSelectMailbox {
            await selectGate?.enter()
        }
        return status
    }

    func searchAll() async throws -> [UID] {
        if let currentSelection, let uids: [UID] = uidsByMailbox[currentSelection] {
            return uids
        }
        return uids
    }

    func fetchHeaders(uids: [UID]) async throws -> [Email] {
        uids.sorted().map { uid in
            Email(
                subject: "Message \(uid.rawValue)",
                uid: uid,
                mailboxName: currentSelection,
                uidValidity: status.uidValidity
            )
        }
    }

    func fetchFlags(changedSince: UInt64?) async throws -> [(uid: UID, flags: Set<Flag>)] {
        []
    }

    func fetchFlagList() async throws -> [(uid: UID, flags: Set<Flag>)] {
        []
    }

    func fetchComplete(uid: UID) async throws -> Data {
        completeRequests.append(uid)
        if let error: any Error = completeErrors[uid] {
            throw error
        }
        guard let data: Data = rawMessages[uid] else {
            throw FakeClientError()
        }
        return data
    }

    func fetchBodyStructure(uid: UID) async throws -> BodyStructure? {
        structureRequests.append(uid)
        if let error: any Error = structureErrors[uid] {
            throw error
        }
        return structures[uid]
    }

    func fetchSections(uid: UID, sections: [SectionSpecifier]) async throws -> [SectionSpecifier: Data] {
        sectionRequests.append((uid: uid, sections: sections))
        if let error: any Error = sectionsErrors[uid] {
            throw error
        }
        return self.sections[uid] ?? [:]
    }
}
