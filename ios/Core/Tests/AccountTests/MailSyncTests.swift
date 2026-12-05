// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Account
import Foundation
import Testing

struct MailSyncTests {
    @Test func planner_diffsServerAndLocal() {
        #expect(SyncPlanner.diff(server: [UID(2), UID(3)], local: [UID(1), UID(2)]) == MailboxDiff(added: [UID(3)], removed: [UID(1)]))
    }

    @Test func planner_sortsAndDeduplicates() {
        #expect(
            SyncPlanner.diff(server: [UID(4), UID(2), UID(4), UID(3)], local: [UID(3), UID(1)])
                == MailboxDiff(added: [UID(2), UID(4)], removed: [UID(1)])
        )
    }

    @Test func sync_initialMailbox_insertsHeaders() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: UIDValidity(1), uidNext: UID(3), highestModSeq: nil),
            uids: [UID(1), UID(2)]
        )
        let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)

        try await sync.syncMailbox(inbox)

        #expect(try await store.localUIDs(in: inbox) == [UID(1), UID(2)])
        #expect(try await store.messageCount() == 2)
        let database: SQLiteDatabase = try SQLiteDatabase(path: directory.appending(path: "AlphaMail.sqlite"))
        let keys: [String?] = try database.query("SELECT content_key FROM contents ORDER BY content_key").map { $0.first?.text }
        #expect(keys == ["INBOX:1", "INBOX:2"])
    }

    @Test func sync_storesMailboxStatus() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: UIDValidity(7), uidNext: UID(3), highestModSeq: 42),
            uids: [UID(1), UID(2)]
        )
        let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)

        try await sync.syncMailbox(inbox)

        let stored: StoredMailbox = try #require(try await store.mailbox(named: "INBOX"))
        #expect(stored.uidValidity == UIDValidity(7))
        #expect(stored.uidNext == UID(3))
        #expect(stored.highestModSeq == 42)
        #expect(stored.lastSync != nil)
    }

    @Test func sync_incremental_addsAndRemovesMessages() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: UIDValidity(1), uidNext: UID(3), highestModSeq: nil),
            uids: [UID(1), UID(2)]
        )
        let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)
        try await sync.syncMailbox(inbox)

        client.status = MailboxSyncStatus(uidValidity: UIDValidity(1), uidNext: UID(4), highestModSeq: nil)
        client.uids = [UID(2), UID(3)]
        try await sync.syncMailbox(inbox)

        #expect(try await store.localUIDs(in: inbox) == [UID(2), UID(3)])
        #expect(client.headerBatches.last == [UID(3)])
    }

    @Test func sync_uidValidityChange_wipesMailbox() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: UIDValidity(1), uidNext: UID(3), highestModSeq: nil),
            uids: [UID(1), UID(2)]
        )
        let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)
        try await sync.syncMailbox(inbox)
        let email: Email = try #require(try await store.messages(in: inbox).first)
        try await store.saveRawMessage(Data("raw".utf8), for: email)
        let database: SQLiteDatabase = try SQLiteDatabase(path: directory.appending(path: "AlphaMail.sqlite"))
        #expect(try database.query("SELECT COUNT(*) FROM contents") == [[.integer(2)]])

        client.status = MailboxSyncStatus(uidValidity: UIDValidity(2), uidNext: UID(6), highestModSeq: nil)
        client.uids = [UID(5)]
        try await sync.syncMailbox(inbox)

        #expect(try await store.localUIDs(in: inbox) == [UID(5)])
        #expect(try database.query("SELECT COUNT(*) FROM contents") == [[.integer(1)]])
        let keys: [String?] = try database.query("SELECT content_key FROM contents").map { $0.first?.text }
        #expect(keys == ["INBOX:5"])
        #expect(try await store.mailbox(named: "INBOX")?.uidValidity == UIDValidity(2))
    }

    @Test func sync_batchesHeaderFetches() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: UIDValidity(1), uidNext: UID(202), highestModSeq: nil),
            uids: (1...201).map { UID(rawValue: UInt32($0)) }
        )
        let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)

        let stream: AsyncStream<SyncEvent> = await sync.events()
        try await sync.syncMailbox(inbox)
        var events: [SyncEvent] = []
        for await event in stream {
            events.append(event)
            if events.count == 2 {
                break
            }
        }

        #expect(client.headerBatches.map(\.count) == [200, 1])
        #expect(try await store.messageCount() == 201)
        #expect(events == [.progress(synced: 200, total: 201), .progress(synced: 201, total: 201)])
    }

    @Test func sync_deletesRemovedMessagesInChunks() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: UIDValidity(1), uidNext: UID(1002), highestModSeq: nil),
            uids: (1...1001).map { UID(rawValue: UInt32($0)) }
        )
        let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)
        try await sync.syncMailbox(inbox)
        #expect(try await store.messageCount() == 1001)

        client.uids = []
        try await sync.syncMailbox(inbox)

        #expect(try await store.localUIDs(in: inbox).isEmpty)
        #expect(try await store.messageCount() == 0)
    }

    @Test func sync_withCondstore_usesChangedSince() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: UIDValidity(1), uidNext: UID(3), highestModSeq: 100),
            uids: [UID(1), UID(2)]
        )
        client.changedFlags = [UID(1): [.seen]]
        let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)
        try await sync.syncMailbox(inbox)

        client.status = MailboxSyncStatus(uidValidity: UIDValidity(1), uidNext: UID(3), highestModSeq: 200)
        client.changedFlags = [UID(2): [.flagged]]
        try await sync.syncMailbox(inbox)

        #expect(client.changedSinceValues == [nil, 100])
        #expect(client.flagListCalls == 0)
        let messages: [Email] = try await store.messages(in: inbox)
        #expect(messages.first { $0.uid == UID(1) }?.flags == [.seen])
        #expect(messages.first { $0.uid == UID(2) }?.flags == [.flagged])
        #expect(try await store.mailbox(named: "INBOX")?.highestModSeq == 200)
    }

    @Test func sync_withoutCondstore_fetchesFullFlagList() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: UIDValidity(1), uidNext: UID(3), highestModSeq: nil),
            uids: [UID(1), UID(2)]
        )
        client.flags = [UID(1): [.seen], UID(2): [.flagged]]
        let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)

        try await sync.syncMailbox(inbox)

        #expect(client.flagListCalls == 1)
        #expect(client.changedSinceValues.isEmpty)
        let messages: [Email] = try await store.messages(in: inbox)
        #expect(messages.first { $0.uid == UID(1) }?.flags == [.seen])
        #expect(messages.first { $0.uid == UID(2) }?.flags == [.flagged])
    }

    @Test func sync_emitsEventSequence() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: UIDValidity(1), uidNext: UID(3), highestModSeq: nil),
            uids: [UID(1), UID(2)]
        )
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
        #expect(events == [.mailboxStarted("INBOX"), .progress(synced: 2, total: 2), .mailboxFinished("INBOX"), .completed])
    }

    @Test func sync_failure_emitsFailed() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let client: FakeSyncIMAPClient = FakeSyncIMAPClient(
            status: MailboxSyncStatus(uidValidity: UIDValidity(1), uidNext: UID(3), highestModSeq: nil),
            uids: []
        )
        client.searchError = FakeError()
        let sync: MailSync = MailSync(accountID: UUID(), store: store, client: client)
        let stream: AsyncStream<SyncEvent> = await sync.events()

        await sync.sync(mailboxes: [inbox])

        var events: [SyncEvent] = []
        for await event in stream {
            events.append(event)
            if case .failed = event {
                break
            }
        }
        guard events.count == 2, case .mailboxStarted("INBOX") = events[0], case .failed = events[1] else {
            Issue.record("Unexpected events: \(events)")
            return
        }
    }

    private static func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }
}

private struct FakeError: Error {}

private final class FakeSyncIMAPClient: SyncIMAPClient, @unchecked Sendable {
    var status: MailboxSyncStatus
    var uids: [UID]
    var flags: [UID: Set<Flag>] = [:]
    var changedFlags: [UID: Set<Flag>] = [:]
    var selectError: (any Error)?
    var searchError: (any Error)?

    private(set) var selectedMailbox: String?
    private(set) var headerBatches: [[UID]] = []
    private(set) var changedSinceValues: [UInt64?] = []
    private(set) var flagListCalls: Int = 0

    init(status: MailboxSyncStatus, uids: [UID]) {
        self.status = status
        self.uids = uids
    }

    func select(mailbox: String) async throws -> MailboxSyncStatus {
        if let selectError {
            throw selectError
        }
        selectedMailbox = mailbox
        return status
    }

    func searchAll() async throws -> [UID] {
        if let searchError {
            throw searchError
        }
        return uids
    }

    func fetchHeaders(uids: [UID]) async throws -> [Email] {
        headerBatches.append(uids)
        return uids.sorted().map {
            Email(
                subject: "Message \($0.rawValue)",
                uid: $0,
                mailboxName: selectedMailbox,
                uidValidity: status.uidValidity
            )
        }
    }

    func fetchFlags(changedSince: UInt64?) async throws -> [(uid: UID, flags: Set<Flag>)] {
        changedSinceValues.append(changedSince)
        return changedFlags.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    func fetchFlagList() async throws -> [(uid: UID, flags: Set<Flag>)] {
        flagListCalls += 1
        return flags.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    func fetchComplete(uid: UID) async throws -> Data {
        Data("raw".utf8)
    }

    func fetchSections(uid: UID, sections: [SectionSpecifier]) async throws -> [SectionSpecifier: Data] {
        [:]
    }

    func fetchBodyStructure(uid: UID) async throws -> BodyStructure? {
        nil
    }
}
