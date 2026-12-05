// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Account
import Foundation
import Testing

struct POP3SyncTests {
    @Test func pop3UID_isDeterministicAndDistinct() {
        let first: UID = pop3UID(for: "uidl-1")
        let again: UID = pop3UID(for: "uidl-1")
        let other: UID = pop3UID(for: "uidl-2")

        #expect(first == again)
        #expect(first != other)
        #expect(first.rawValue > 0)
        #expect(other.rawValue > 0)
    }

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

        let expected: Set<UID> = [
            pop3UID(for: "uidl-first"),
            pop3UID(for: "uidl-second")
        ]
        #expect(try await store.localUIDs(in: inbox) == expected)
        #expect(try await store.messageCount() == 2)
        #expect(client.retrieveCalls == [1, 2])
        let messages: [Email] = try await store.messages(in: inbox)
        #expect(Set(messages.compactMap(\.uid)) == expected)
        #expect(Set(messages.compactMap(\.subject)) == ["First", "Second"])
        #expect(messages.allSatisfy { $0.mailboxName == "INBOX" })
        for message in messages {
            #expect(try await store.contentState(for: message) == .complete)
        }
        let first: Email = try #require(messages.first { $0.subject == "First" })
        #expect(try await store.emailContent(for: first)?.body?.text == "first body")
        #expect(try await store.search("first body", in: inbox).map(\.uid) == [first.uid])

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

        #expect(try await store.localUIDs(in: inbox) == [pop3UID(for: "uidl-a")])
        #expect(try await store.messageCount() == 1)
        let database: SQLiteDatabase = try SQLiteDatabase(path: directory.appending(path: "AlphaMail.sqlite"))
        #expect(try database.query("SELECT COUNT(*) FROM contents") == [[.integer(1)]])
        #expect(client.retrieveCalls == [1, 2])
    }

    @Test func pop3Sync_rerunMakesNoNetworkWrites() async throws {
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
        try await sync.syncPOP3()

        #expect(client.retrieveCalls == [1])
        #expect(try await store.messageCount() == 1)
        #expect(try await store.localUIDs(in: inbox) == [pop3UID(for: "uidl-one")])
        let message: Email = try #require(try await store.messages(in: inbox).first)
        #expect(try await store.contentState(for: message) == .complete)
    }

    @Test func pop3Sync_deletesRemovedMessagesInChunks() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: MailStore = try MailStore(accountID: UUID(), directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let client: FakePOP3Client = FakePOP3Client()
        let sync: MailSync = MailSync(accountID: UUID(), store: store, pop3Client: client)
        let emails: [Email] = (1...1001).map { index in
            Email(
                uid: pop3UID(for: "uidl-\(index)"),
                mailboxName: "INBOX",
                id: "uidl-\(index)"
            )
        }
        try await store.insert(emails, in: inbox)
        #expect(try await store.messageCount() == 1001)

        try await sync.syncPOP3()

        #expect(try await store.localUIDs(in: inbox).isEmpty)
        #expect(try await store.messageCount() == 0)
        let database: SQLiteDatabase = try SQLiteDatabase(path: directory.appending(path: "AlphaMail.sqlite"))
        #expect(try database.query("SELECT COUNT(*) FROM contents") == [[.integer(0)]])
    }

    @Test func pop3Sync_failure_emitsFailedAndThrows() async throws {
        let directory: URL = Self.temporaryDirectory()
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
    var uidlGate: POP3Gate?
    private(set) var uidlCalls: Int = 0
    private(set) var retrieveCalls: [Int] = []

    func list() async throws -> [(index: Int, size: Int)] {
        messages.map { (index: $0.key, size: $0.value.utf8.count) }.sorted { $0.index < $1.index }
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
