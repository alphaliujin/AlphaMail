// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Account
import Foundation
import Testing

struct POP3SyncTests {
    @Test func pop3Sync_downloadsNewMessages() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let client: FakePOP3Client = FakePOP3Client()
        client.uidlMap = [1: "uidl-first", 2: "uidl-second"]
        client.messages = [
            1: "Subject: First\r\nMessage-ID: <first@example.com>\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nfirst body",
            2: "Subject: Second\r\nMessage-ID: <second@example.com>\r\n\r\nsecond body"
        ]
        let sync: MailSync = MailSync(accountID: UUID(), store: store, pop3Client: client)
        let stream: AsyncStream<SyncEvent> = await sync.events()

        try await sync.syncPOP3()

        #expect(try await store.localUIDs(in: inbox) == [UID(1), UID(2)])
        #expect(try await store.messageCount() == 2)
        #expect(client.retrieveCalls == [1, 2])
        let messages: [Email] = try await store.messages(in: inbox)
        #expect(Set(messages.compactMap(\.uid)) == [UID(1), UID(2)])
        #expect(Set(messages.compactMap(\.subject)) == ["First", "Second"])
        #expect(messages.allSatisfy { $0.mailboxName == "INBOX" })
        for message in messages {
            #expect(try await store.contentState(for: message) == .complete)
        }
        let first: Email = try #require(messages.first { $0.subject == "First" })
        #expect(try await store.emailContent(for: first)?.body?.text == "first body")
        #expect(try await store.search("first body", in: inbox).map(\.uid) == [first.uid])
        let database: SQLiteDatabase = try SQLiteDatabase(path: directory.appending(path: "AlphaMail.sqlite"))
        #expect(try database.query("SELECT COUNT(*) FROM pop3_messages") == [[.integer(2)]])

        var events: [SyncEvent] = []
        for await event in stream {
            events.append(event)
            if event == .completed {
                break
            }
        }
        #expect(
            events == [
                .mailboxStarted("INBOX"),
                .progress(synced: 1, total: 2),
                .progress(synced: 2, total: 2),
                .mailboxFinished("INBOX"),
                .completed
            ]
        )
    }

    @Test func pop3Sync_twoUIDLsMapToDistinctUIDs() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let client: FakePOP3Client = FakePOP3Client()
        client.uidlMap = [1: "uidl-a", 2: "uidl-b"]
        client.messages = [
            1: "Message-ID: <a@example.com>\r\n\r\nbody a",
            2: "Message-ID: <b@example.com>\r\n\r\nbody b"
        ]
        let sync: MailSync = MailSync(accountID: UUID(), store: store, pop3Client: client)

        try await sync.syncPOP3()

        #expect(try await store.localUIDs(in: inbox) == [UID(1), UID(2)])
        let mapping: [String: UID] = try await store.pop3Mapping(in: inbox)
        #expect(mapping == ["uidl-a": UID(1), "uidl-b": UID(2)])
    }

    @Test func pop3Sync_removesDeletedMessages() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let client: FakePOP3Client = FakePOP3Client()
        client.uidlMap = [1: "uidl-a", 2: "uidl-b"]
        client.messages = [
            1: "Message-ID: <a@example.com>\r\n\r\nbody a",
            2: "Message-ID: <b@example.com>\r\n\r\nbody b"
        ]
        let sync: MailSync = MailSync(accountID: UUID(), store: store, pop3Client: client)
        try await sync.syncPOP3()
        #expect(try await store.messageCount() == 2)

        client.uidlMap = [1: "uidl-a"]
        client.messages = [1: "Message-ID: <a@example.com>\r\n\r\nbody a"]
        try await sync.syncPOP3()

        #expect(try await store.localUIDs(in: inbox) == [UID(1)])
        #expect(try await store.messageCount() == 1)
        #expect(try await store.pop3Mapping(in: inbox) == ["uidl-a": UID(1)])
        let database: SQLiteDatabase = try SQLiteDatabase(path: directory.appending(path: "AlphaMail.sqlite"))
        #expect(try database.query("SELECT COUNT(*) FROM contents") == [[.integer(1)]])
        #expect(client.retrieveCalls == [1, 2])
    }

    @Test func pop3Sync_rerunKeepsUIDsStableWithoutNetworkWrites() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let client: FakePOP3Client = FakePOP3Client()
        client.uidlMap = [1: "uidl-one"]
        client.messages = [1: "Message-ID: <one@example.com>\r\n\r\nbody one"]
        let sync: MailSync = MailSync(accountID: UUID(), store: store, pop3Client: client)

        try await sync.syncPOP3()
        #expect(client.retrieveCalls == [1])
        let uids: Set<UID> = try await store.localUIDs(in: inbox)
        try await sync.syncPOP3()

        #expect(client.retrieveCalls == [1])
        #expect(try await store.localUIDs(in: inbox) == uids)
        #expect(try await store.messageCount() == 1)
        #expect(try await store.pop3Mapping(in: inbox) == ["uidl-one": UID(1)])
        let message: Email = try #require(try await store.messages(in: inbox).first)
        #expect(try await store.contentState(for: message) == .complete)
    }

    @Test func pop3Sync_uidlOnlyMessage_usesStableContentKey() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let client: FakePOP3Client = FakePOP3Client()
        client.uidlMap = [1: "uidl-only"]
        client.messages = [1: "Subject: No ID\r\n\r\nno id body"]
        let sync: MailSync = MailSync(accountID: UUID(), store: store, pop3Client: client)
        let database: SQLiteDatabase = try SQLiteDatabase(path: directory.appending(path: "AlphaMail.sqlite"))

        try await sync.syncPOP3()

        #expect(try await store.localUIDs(in: inbox) == [UID(1)])
        let keys: [String?] = try database.query("SELECT content_key FROM contents").map { $0.first?.text }
        #expect(keys == ["INBOX:1"])
        try await sync.syncPOP3()

        #expect(try await store.localUIDs(in: inbox) == [UID(1)])
        #expect(client.retrieveCalls == [1])
        let keysAfterRerun: [String?] = try database.query("SELECT content_key FROM contents").map { $0.first?.text }
        #expect(keysAfterRerun == ["INBOX:1"])
    }

    @Test func pop3Sync_healsMessageWithoutContent() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let client: FakePOP3Client = FakePOP3Client()
        client.uidlMap = [1: "uidl-one"]
        client.messages = [1: "Subject: Heal\r\nMessage-ID: <heal@example.com>\r\n\r\nheal body"]
        let sync: MailSync = MailSync(accountID: UUID(), store: store, pop3Client: client)
        try await sync.syncPOP3()
        #expect(client.retrieveCalls == [1])
        try await store.clearAllContent()

        try await sync.syncPOP3()

        #expect(client.retrieveCalls == [1, 1])
        #expect(try await store.localUIDs(in: inbox) == [UID(1)])
        #expect(try await store.pop3Mapping(in: inbox) == ["uidl-one": UID(1)])
        let message: Email = try #require(try await store.messages(in: inbox).first)
        #expect(try await store.contentState(for: message) == .complete)
        #expect(try await store.search("heal body", in: inbox).map(\.uid) == [UID(1)])
    }

    @Test func pop3Sync_healPreservesLocallyStoredFlags() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let client: FakePOP3Client = FakePOP3Client()
        client.uidlMap = [1: "uidl-one"]
        client.messages = [1: "Subject: Flagged\r\nMessage-ID: <flagged@example.com>\r\n\r\nflagged body"]
        let sync: MailSync = MailSync(accountID: UUID(), store: store, pop3Client: client)
        try await sync.syncPOP3()
        try await store.setFlags([.seen, .flagged], in: inbox, uid: UID(1))
        try await store.clearAllContent()

        try await sync.syncPOP3()

        #expect(try await store.flags(in: inbox, uid: UID(1)) == [.seen, .flagged])
        let healed: Email = try #require(try await store.messages(in: inbox).first)
        #expect(healed.flags == [.seen, .flagged])
        #expect(try await store.contentState(for: healed) == .complete)
        #expect(try await store.search("flagged body", in: inbox).map(\.uid) == [UID(1)])
    }

    @Test func pop3Sync_failingMessage_doesNotStopLaterMessages() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let client: FakePOP3Client = FakePOP3Client()
        client.uidlMap = [1: "uidl-a", 2: "uidl-b", 3: "uidl-c"]
        client.messages = [
            1: "Message-ID: <a@example.com>\r\n\r\nbody a",
            2: "Message-ID: <b@example.com>\r\n\r\nbody b",
            3: "Message-ID: <c@example.com>\r\n\r\nbody c"
        ]
        client.retrieveErrors = [2]
        let sync: MailSync = MailSync(accountID: UUID(), store: store, pop3Client: client)
        let stream: AsyncStream<SyncEvent> = await sync.events()

        do {
            try await sync.syncPOP3()
            Issue.record("Expected the sync to fail for the skipped message")
            return
        } catch let error as MailSyncError {
            guard case .messagesNotDownloaded(let count) = error else {
                Issue.record("Unexpected error: \(error)")
                return
            }
            #expect(count == 1)
        }

        #expect(client.retrieveCalls == [1, 2, 3])
        #expect(try await store.localUIDs(in: inbox) == [UID(1), UID(2)])
        #expect(try await store.pop3Mapping(in: inbox) == ["uidl-a": UID(1), "uidl-c": UID(2)])
        let messages: [Email] = try await store.messages(in: inbox)
        for message in messages {
            #expect(try await store.contentState(for: message) == .complete)
        }
        #expect(messages.count == 2)

        var events: [SyncEvent] = []
        for await event in stream {
            events.append(event)
            if case .failed = event {
                break
            }
        }
        guard case .failed = events.last else {
            Issue.record("Unexpected events: \(events)")
            return
        }
    }

    @Test func pop3Sync_failingHeal_keepsMessageQueuedAndFlags() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let client: FakePOP3Client = FakePOP3Client()
        client.uidlMap = [1: "uidl-one"]
        client.messages = [1: "Message-ID: <one@example.com>\r\n\r\nbody one"]
        let sync: MailSync = MailSync(accountID: UUID(), store: store, pop3Client: client)
        try await sync.syncPOP3()
        try await store.setFlags([.flagged], in: inbox, uid: UID(1))
        try await store.clearAllContent()
        client.retrieveErrors = [1]

        await #expect(throws: MailSyncError.self) {
            try await sync.syncPOP3()
        }

        #expect(try await store.flags(in: inbox, uid: UID(1)) == [.flagged])
        let message: Email = try #require(try await store.messages(in: inbox).first)
        #expect(try await store.contentState(for: message) == .metadata)

        client.retrieveErrors = []
        try await sync.syncPOP3()

        #expect(try await store.flags(in: inbox, uid: UID(1)) == [.flagged])
        #expect(try await store.contentState(for: message) == .complete)
        #expect(client.retrieveCalls == [1, 1, 1])
    }

    @Test func pop3Sync_recordsMailboxRowAndSearchCarriesUIDL() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let client: FakePOP3Client = FakePOP3Client()
        client.uidlMap = [1: "uidl-first"]
        client.messages = [1: "Subject: Searched\r\n\r\nsearchable body phrase"]
        let sync: MailSync = MailSync(accountID: UUID(), store: store, pop3Client: client)

        try await sync.syncPOP3()

        #expect(try await store.mailbox(named: "INBOX") != nil)
        let results: [Email] = try await store.search("searchable body phrase", in: inbox)
        #expect(results.map(\.id) == ["uidl-first"])
        #expect(results.map(\.uid) == [UID(1)])
    }

    @Test func pop3Sync_deletesRemovedMessagesInChunks() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let client: FakePOP3Client = FakePOP3Client()
        let sync: MailSync = MailSync(accountID: UUID(), store: store, pop3Client: client)
        let emails: [Email] = (1...1001).map { index in
            Email(uid: UID(rawValue: UInt32(index)), mailboxName: "INBOX", id: "uidl-\(index)")
        }
        try await store.insert(emails, in: inbox)
        for email in emails {
            try await store.insertPOP3Mapping(uidl: email.id, uid: try #require(email.uid), in: inbox)
        }
        #expect(try await store.messageCount() == 1001)

        try await sync.syncPOP3()

        #expect(try await store.localUIDs(in: inbox).isEmpty)
        #expect(try await store.messageCount() == 0)
        #expect(try await store.pop3Mapping(in: inbox).isEmpty)
        let database: SQLiteDatabase = try SQLiteDatabase(path: directory.appending(path: "AlphaMail.sqlite"))
        #expect(try database.query("SELECT COUNT(*) FROM contents") == [[.integer(0)]])
    }

    @Test func pop3Sync_skipsMessagesLargerThanTheLimit() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let client: FakePOP3Client = FakePOP3Client()
        client.uidlMap = [1: "uidl-huge", 2: "uidl-small"]
        client.messages = [
            1: "Message-ID: <huge@example.com>\r\n\r\nhuge body",
            2: "Message-ID: <small@example.com>\r\n\r\nsmall body"
        ]
        client.sizes = [1: MailSync.maximumPOP3MessageBytes + 1, 2: 100]
        let sync: MailSync = MailSync(accountID: UUID(), store: store, pop3Client: client)

        do {
            try await sync.syncPOP3()
            Issue.record("Expected the sync to fail for the skipped message")
            return
        } catch let error as MailSyncError {
            guard case .messagesNotDownloaded(let count) = error else {
                Issue.record("Unexpected error: \(error)")
                return
            }
            #expect(count == 1)
        }

        #expect(client.retrieveCalls == [2])
        #expect(try await store.localUIDs(in: inbox) == [UID(1)])
        #expect(try await store.pop3Mapping(in: inbox) == ["uidl-small": UID(1)])
    }

    @Test func pop3Sync_failure_emitsFailedAndThrows() async throws {        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let client: FakePOP3Client = FakePOP3Client()
        client.uidlError = FakeError()
        let sync: MailSync = MailSync(accountID: UUID(), store: store, pop3Client: client)
        let stream: AsyncStream<SyncEvent> = await sync.events()

        await #expect(throws: FakeError.self) {
            try await sync.syncPOP3()
        }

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

    @Test func pop3Sync_singleFlight_absorbsConcurrentTriggers() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let client: FakePOP3Client = FakePOP3Client()
        client.uidlMap = [1: "uidl-one"]
        client.messages = [1: "Message-ID: <one@example.com>\r\n\r\nbody one"]
        let gate: POP3Gate = POP3Gate()
        client.uidlGate = gate
        let sync: MailSync = MailSync(accountID: UUID(), store: store, pop3Client: client)

        let first: Task<Void, Error> = Task {
            try await sync.syncPOP3()
        }
        await gate.waitUntilStarted()
        try await sync.syncPOP3()
        await gate.open()
        try await first.value

        #expect(client.uidlCalls == 1)
        #expect(try await store.messageCount() == 1)
    }

    private static func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }
}

private struct FakeError: Error {}

private final class FakePOP3Client: SyncPOP3Client, @unchecked Sendable {
    var uidlMap: [Int: String] = [:]
    var messages: [Int: String] = [:]
    var uidlError: (any Error)?
    var retrieveErrors: Set<Int> = []
    var sizes: [Int: Int]?
    var uidlGate: POP3Gate?
    private(set) var uidlCalls: Int = 0
    private(set) var retrieveCalls: [Int] = []

    func list() async throws -> [(index: Int, size: Int)] {
        let reportedSizes: [Int: Int] = sizes ?? messages.mapValues(\.utf8.count)
        return reportedSizes.map { (index: $0.key, size: $0.value) }.sorted { $0.index < $1.index }
    }

    func uidl() async throws -> [Int: String] {
        uidlCalls += 1
        if let uidlGate {
            await uidlGate.enter()
        }
        if let uidlError {
            throw uidlError
        }
        return uidlMap
    }

    func retrieve(_ index: Int) async throws -> String {
        retrieveCalls.append(index)
        if retrieveErrors.contains(index) {
            throw FakeError()
        }
        guard let message: String = messages[index] else {
            throw FakeError()
        }
        return message
    }
}

private actor POP3Gate {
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
