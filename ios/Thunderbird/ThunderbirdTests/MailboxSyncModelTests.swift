// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Account
import Foundation
import Synchronization
import Testing

@testable import Thunderbird

@MainActor
@Suite(.serialized)
struct MailboxSyncModelTests {
    @Test func model_firstSync_doesNotNotify() async throws {
        let fixture: Fixture = try Fixture(uids: [UID(1)])
        defer { fixture.cleanUp() }

        await fixture.model.receive(mailbox: fixture.inbox, account: fixture.account)

        #expect(try await fixture.store.localUIDs(in: fixture.inbox) == [UID(1)])
        #expect(fixture.model.emails.map(\.uid) == [UID(1)])
        #expect(fixture.model.progress == nil)
        #expect(fixture.model.syncError == nil)
        #expect(fixture.notifications.observations.count == 1)
        #expect(fixture.notifications.observations.first?.map(\.uid) == [UID(1)])
        #expect(fixture.notifications.delivered.isEmpty)
    }

    @Test func model_load_showsStoreWithoutReceiving() async throws {
        let fixture: Fixture = try Fixture(uids: [UID(1)])
        defer { fixture.cleanUp() }
        try await fixture.store.insert([Email(subject: "Stored", uid: UID(2), mailboxName: "INBOX")], in: fixture.inbox)

        await fixture.model.load(mailbox: fixture.inbox, account: fixture.account)

        #expect(fixture.model.emails.map(\.uid) == [UID(2)])
        #expect(fixture.client.selectCount == 0)
        #expect(fixture.notifications.observations.isEmpty)
        #expect(!fixture.model.needsIncomingPassword)
    }

    @Test func model_incrementalSync_notifiesNewMail() async throws {
        let fixture: Fixture = try Fixture(uids: [UID(1)])
        defer { fixture.cleanUp() }
        await fixture.model.receive(mailbox: fixture.inbox, account: fixture.account)

        fixture.client.uids = [UID(1), UID(2)]
        await fixture.model.receive(mailbox: fixture.inbox, account: fixture.account)

        #expect(fixture.model.emails.map(\.uid) == [UID(2), UID(1)])
        #expect(fixture.notifications.observations.count == 2)
        #expect(fixture.notifications.delivered.map(\.subject) == ["Message 2"])
    }

    @Test func model_concurrentReceives_createOneSync() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let account: Account = Account("me@example.com")
        let store: MailStore = try MailStore(accountID: account.id, directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let client: TestSyncClient = TestSyncClient(uids: [UID(1)])
        let gate: Gate = Gate()
        let calls: Counter = Counter()
        let model: MailboxSyncModel = MailboxSyncModel(
            store: { _ in store },
            notify: { _, _, _ in },
            syncFactory: { _, store in
                await calls.increment()
                await gate.wait()
                return MailSync(accountID: account.id, store: store, client: client)
            }
        )

        let first: Task<Void, Never> = Task { await model.receive(mailbox: inbox, account: account) }
        await Self.waitUntil { await calls.value == 1 }
        let second: Task<Void, Never> = Task { await model.receive(mailbox: inbox, account: account) }
        try await Task.sleep(for: .milliseconds(50))
        await gate.open()
        await first.value
        await second.value

        #expect(await calls.value == 1)
        #expect(try await store.localUIDs(in: inbox) == [UID(1)])
    }

    @Test func model_discardsSync_whenAccountDeleted() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let account: Account = Account(name: "Deletion \(UUID().uuidString)")
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let store: MailStore = try MailStore(accountID: account.id, directory: directory)
        Account.setMailboxCache(
            MailboxCache(accountID: account.id, directory: directory.appending(path: "Cache")),
            for: account.id
        )
        let client: TestSyncClient = TestSyncClient(uids: [UID(1)], gate: Gate())
        let storeCalls: Mutex<Int> = Mutex(0)
        let model: MailboxSyncModel = MailboxSyncModel(
            store: { _ in
                storeCalls.withLock { $0 += 1 }
                return store
            },
            notify: { _, _, _ in },
            syncFactory: { _, store in MailSync(accountID: account.id, store: store, client: client) }
        )

        let receive: Task<Void, Never> = Task { await model.receive(mailbox: inbox, account: account) }
        await Self.waitUntil { client.selectCount == 1 }
        #expect(storeCalls.withLock { $0 } == 1)

        AccountManager().delete(account)
        await Self.waitUntil { client.isDisconnected }
        await client.gate?.open()
        await receive.value

        #expect(client.isDisconnected)
        #expect(storeCalls.withLock { $0 } == 1)
        #expect(model.emails.isEmpty)
        #expect(model.progress == nil)
        #expect(model.syncError == nil)

        await model.receive(mailbox: inbox, account: account)
        #expect(storeCalls.withLock { $0 } == 1)
    }

    @Test func model_emptyStore_showsMailboxCacheUntilSynced() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let account: Account = Account("me@example.com")
        let store: MailStore = try MailStore(accountID: account.id, directory: directory.appending(path: "Mail"))
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let cache: MailboxCache = MailboxCache(accountID: account.id, directory: directory.appending(path: "Cache"))
        Account.setMailboxCache(cache, for: account.id)
        try await cache.save([Email(subject: "Legacy", uid: UID(1), mailboxName: "INBOX")], mailbox: inbox)

        let client: TestSyncClient = TestSyncClient(uids: [UID(2)], gate: Gate())
        let model: MailboxSyncModel = MailboxSyncModel(
            store: { _ in store },
            notify: { _, _, _ in },
            syncFactory: { _, store in MailSync(accountID: account.id, store: store, client: client) }
        )

        await model.load(mailbox: inbox, account: account)
        #expect(model.isShowingCachedMail)
        #expect(model.emails.map(\.subject) == ["Legacy"])

        let receive: Task<Void, Never> = Task { await model.receive(mailbox: inbox, account: account) }
        await Self.waitUntil { client.selectCount == 1 }
        #expect(model.isShowingCachedMail)
        #expect(model.emails.map(\.subject) == ["Legacy"])

        await client.gate?.open()
        await receive.value

        #expect(!model.isShowingCachedMail)
        #expect(model.emails.map(\.uid) == [UID(2)])
        #expect(model.emails.map(\.subject) == ["Message 2"])
    }

    @Test func model_pop3LocalMailbox_doesNotUseStoreOrSync() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let account: Account = Self.pop3Account()
        let localStore: LocalMailStore = LocalMailStore(accountID: account.id, directory: directory)
        Account.setLocalStore(localStore, for: account.id)
        let saved: LocalMessage = try await localStore.save(
            Data("Subject: Hello\r\n\r\nbody".utf8),
            kind: .sent,
            subject: "Hello",
            recipients: ["you@example.com"],
            date: .now
        )
        let calls: Counter = Counter()
        let model: MailboxSyncModel = MailboxSyncModel(
            store: { _ in throw TestError.storeUnavailable },
            notify: { _, _, _ in },
            syncFactory: { _, _ in
                await calls.increment()
                throw TestError.storeUnavailable
            }
        )

        await model.load(mailbox: Mailbox("Sent", role: .sent, id: "local:sent"), account: account)

        #expect(model.emails.map(\.id) == [saved.id])
        #expect(model.emails.map(\.subject) == ["Hello"])
        #expect(model.syncError == nil)
        #expect(await calls.value == 0)
    }

    @Test func pop3StoreRows_keepUIDLAsID_andMirrorActionFlags() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let account: Account = Self.pop3Account()
        let store: MailStore = try MailStore(accountID: account.id, directory: directory.appending(path: "Mail"))
        Account.setMailStore(store, for: account.id)
        Account.setLocalStore(LocalMailStore(accountID: account.id, directory: directory.appending(path: "Local")), for: account.id)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        try await store.insert([Email(subject: "Stored", uid: UID(7), mailboxName: "INBOX")], in: inbox)
        try await store.insertPOP3Mapping(uidl: "uidl-7", uid: UID(7), in: inbox)

        let listed: [Email] = try await store.messages(in: inbox)
        #expect(listed.map(\.id) == ["uidl-7"])
        let listedEmail: Email = try #require(listed.first)
        try await store.saveRawMessage(Data("Subject: Stored\r\n\r\nbody".utf8), for: listedEmail)
        let cached: Email = try #require(try await store.emailContent(for: listedEmail))
        #expect(cached.id == "uidl-7")
        #expect(cached.uid == UID(7))

        try await account.setRead(true, on: cached)
        try await account.setFlagged(true, on: cached)

        let flags: Set<IMAP.Flag>? = try await store.flags(in: inbox, uid: UID(7))
        #expect(flags?.contains(.seen) == true)
        #expect(flags?.contains(.flagged) == true)
    }

    @Test func model_receive_syncsDefaultMailboxSelection() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let account: Account = Account("me@example.com")
        let store: MailStore = try MailStore(accountID: account.id, directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let listed: [Mailbox] = [
            inbox,
            Mailbox("[Gmail]", pathSeparator: "/", isSelectable: false),
            Mailbox("All Mail", role: nil),
            Mailbox("Trash", role: .trash),
            Mailbox("Junk", role: .junk),
            Mailbox("Archive", role: .archive)
        ]
        let client: TestSyncClient = TestSyncClient(uids: [UID(1)])
        let notifications: NotificationRecorder = NotificationRecorder()
        let model: MailboxSyncModel = MailboxSyncModel(
            store: { _ in store },
            notify: { emails, account, mailbox in
                notifications.observe(emails, account: account, mailbox: mailbox)
            },
            syncFactory: { _, store in MailSync(accountID: account.id, store: store, client: client) },
            mailboxes: { _ in listed }
        )

        await model.receive(mailbox: inbox, account: account)

        #expect(Array(client.selectedMailboxes.prefix(3)) == ["INBOX", "All Mail", "Archive"])
        #expect(Set(client.selectedMailboxes) == Set(["INBOX", "All Mail", "Archive"]))
        #expect(try await store.localUIDs(in: inbox) == [UID(1)])
        #expect(try await store.localUIDs(in: Mailbox("All Mail")) == [UID(1)])
        #expect(try await store.localUIDs(in: Mailbox("Archive")) == [UID(1)])
        #expect(try await store.localUIDs(in: Mailbox("[Gmail]")).isEmpty)
        #expect(try await store.localUIDs(in: Mailbox("Trash")).isEmpty)
        #expect(notifications.observations.count == 1)
        #expect(notifications.delivered.isEmpty)
    }

    @Test func model_receive_nonInboxMailbox_doesNotNotify() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let account: Account = Account("me@example.com")
        let store: MailStore = try MailStore(accountID: account.id, directory: directory)
        let archive: Mailbox = Mailbox("Archive", role: .archive)
        let client: TestSyncClient = TestSyncClient(uids: [UID(1)])
        let notifications: NotificationRecorder = NotificationRecorder()
        let model: MailboxSyncModel = MailboxSyncModel(
            store: { _ in store },
            notify: { emails, account, mailbox in
                notifications.observe(emails, account: account, mailbox: mailbox)
            },
            syncFactory: { _, store in MailSync(accountID: account.id, store: store, client: client) },
            mailboxes: { _ in [archive] }
        )

        await model.receive(mailbox: archive, account: account)

        #expect(notifications.observations.isEmpty)
        #expect(model.emails.map(\.uid) == [UID(1)])
    }

    @Test func model_receive_mailboxOutsideDefaultSelection_stillSyncs() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let account: Account = Account("me@example.com")
        let store: MailStore = try MailStore(accountID: account.id, directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let trash: Mailbox = Mailbox("Trash", role: .trash)
        let client: TestSyncClient = TestSyncClient(uids: [UID(1)])
        let model: MailboxSyncModel = MailboxSyncModel(
            store: { _ in store },
            notify: { _, _, _ in },
            syncFactory: { _, store in MailSync(accountID: account.id, store: store, client: client) },
            mailboxes: { _ in [inbox, trash] }
        )

        await model.receive(mailbox: trash, account: account)

        #expect(Array(client.selectedMailboxes.prefix(2)) == ["INBOX", "Trash"])
        #expect(Set(client.selectedMailboxes) == Set(["INBOX", "Trash"]))
        #expect(try await store.localUIDs(in: trash) == [UID(1)])
        #expect(model.emails.map(\.uid) == [UID(1)])
    }

    @Test func model_upgradeCachedContent_fetchesCompleteMessage() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let account: Account = Account("me@example.com")
        let store: MailStore = try MailStore(accountID: account.id, directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let email: Email = Email(
            received: Date(timeIntervalSinceNow: -60 * 86_400),
            messageID: ["<upgrade@example.com>"],
            subject: "Upgrade",
            uid: UID(1),
            mailboxName: "INBOX"
        )
        try await store.insert([email], in: inbox)
        try await store.saveBody(html: nil, text: "cached body", for: email)
        let client: TestSyncClient = TestSyncClient(uids: [])
        let model: MailboxSyncModel = MailboxSyncModel(
            store: { _ in store },
            notify: { _, _, _ in },
            syncFactory: { _, store in MailSync(accountID: account.id, store: store, client: client) }
        )

        let upgraded: Email? = await model.upgradeCachedContent(email, account: account)

        #expect(upgraded?.body?.text == "body")
        #expect(try await store.contentState(for: email) == .complete)
    }

    @Test func model_promptsForIncomingPassword_whenItIsNotSaved() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let address: String = "pop-\(UUID().uuidString)@nsfocus.com"
        let account: Account = try #require(
            ProviderPreset.nsfocus.makeAccount(
                email: address,
                label: "",
                outgoingPassword: "outgoing",
                savesIncomingPassword: false
            )
        )
        defer { account.deleteAuthorization() }
        Account.clearIncomingPasswordCache(for: account.id)
        #expect(account.hasIncomingPassword == false)

        let store: MailStore = try MailStore(accountID: account.id, directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let calls: Counter = Counter()
        let model: MailboxSyncModel = MailboxSyncModel(
            store: { _ in store },
            notify: { _, _, _ in },
            syncFactory: { _, store in
                await calls.increment()
                return MailSync(accountID: account.id, store: store, client: TestSyncClient(uids: []))
            }
        )

        await model.load(mailbox: inbox, account: account)
        #expect(!model.needsIncomingPassword)
        #expect(await calls.value == 0)

        await model.receive(mailbox: inbox, account: account)

        #expect(model.needsIncomingPassword)
        #expect(await calls.value == 0)
    }

    @Test func model_submitIncomingPassword_storesItInMemoryAndRetries() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let address: String = "pop-\(UUID().uuidString)@nsfocus.com"
        let account: Account = try #require(
            ProviderPreset.nsfocus.makeAccount(
                email: address,
                label: "",
                outgoingPassword: "outgoing",
                savesIncomingPassword: false
            )
        )
        defer { account.deleteAuthorization() }
        Account.clearIncomingPasswordCache(for: account.id)

        let store: MailStore = try MailStore(accountID: account.id, directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let calls: Counter = Counter()
        let model: MailboxSyncModel = MailboxSyncModel(
            store: { _ in store },
            notify: { _, _, _ in },
            syncFactory: { _, _ in
                await calls.increment()
                throw AccountError.emailAddressNotSupported
            }
        )

        await model.load(mailbox: inbox, account: account)
        #expect(!model.needsIncomingPassword)

        await model.receive(mailbox: inbox, account: account)
        #expect(model.needsIncomingPassword)

        await model.submitIncomingPassword("incoming-secret")

        #expect(model.needsIncomingPassword == false)
        #expect(await calls.value == 1)
        let username: String = account.incomingServer?.username ?? ""
        #expect(account.incomingAuthorization == .basic(user: username, password: "incoming-secret"))
    }

    @Test func model_loadsFirstPageAndAppendsMore() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let account: Account = Account("me@example.com")
        let store: MailStore = try MailStore(accountID: account.id, directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        try await store.insert(
            [
                Email(subject: "A", uid: UID(1), mailboxName: "INBOX"),
                Email(subject: "B", uid: UID(2), mailboxName: "INBOX"),
                Email(subject: "C", uid: UID(3), mailboxName: "INBOX")
            ],
            in: inbox
        )
        let model: MailboxSyncModel = MailboxSyncModel(
            store: { _ in store },
            notify: { _, _, _ in },
            pageSize: 2
        )

        await model.load(mailbox: inbox, account: account)
        #expect(model.emails.map(\.subject) == ["C", "B"])
        #expect(model.hasMore)

        await model.loadMore()
        #expect(model.emails.map(\.subject) == ["C", "B", "A"])
        #expect(!model.hasMore)
    }

    @Test func model_loadMore_skipsRowsAlreadyShown() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let account: Account = Account("me@example.com")
        let store: MailStore = try MailStore(accountID: account.id, directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        try await store.insert(
            [
                Email(subject: "A", uid: UID(1), mailboxName: "INBOX"),
                Email(subject: "B", uid: UID(2), mailboxName: "INBOX"),
                Email(subject: "C", uid: UID(3), mailboxName: "INBOX"),
                Email(subject: "D", uid: UID(4), mailboxName: "INBOX")
            ],
            in: inbox
        )
        let model: MailboxSyncModel = MailboxSyncModel(
            store: { _ in store },
            notify: { _, _, _ in },
            pageSize: 2
        )
        await model.load(mailbox: inbox, account: account)
        #expect(model.emails.map(\.subject) == ["D", "C"])

        try await store.insert([Email(subject: "E", uid: UID(5), mailboxName: "INBOX")], in: inbox)
        await model.loadMore()

        #expect(model.emails.map(\.subject) == ["D", "C", "B"])
    }

    @Test func model_receive_keepsLoadedWindow() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let account: Account = Account("me@example.com")
        let store: MailStore = try MailStore(accountID: account.id, directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        try await store.insert(
            [
                Email(subject: "A", uid: UID(1), mailboxName: "INBOX"),
                Email(subject: "B", uid: UID(2), mailboxName: "INBOX"),
                Email(subject: "C", uid: UID(3), mailboxName: "INBOX")
            ],
            in: inbox
        )
        let client: TestSyncClient = TestSyncClient(uids: [UID(1), UID(2), UID(3)])
        let model: MailboxSyncModel = MailboxSyncModel(
            store: { _ in store },
            notify: { _, _, _ in },
            syncFactory: { _, store in MailSync(accountID: account.id, store: store, client: client) },
            pageSize: 2
        )
        await model.load(mailbox: inbox, account: account)
        await model.loadMore()
        #expect(model.emails.map(\.subject) == ["C", "B", "A"])

        client.uids = [UID(1), UID(2), UID(3), UID(4)]
        await model.receive(mailbox: inbox, account: account)

        #expect(model.emails.map(\.subject) == ["Message 4", "C", "B"])
        #expect(model.hasMore)
    }
}

@MainActor
private struct Fixture {
    let directory: URL
    let account: Account
    let store: MailStore
    let inbox: Mailbox
    let client: TestSyncClient
    let notifications: NotificationRecorder
    let model: MailboxSyncModel

    init(uids: [UID]) throws {
        let directory: URL = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let account: Account = Account("me@example.com")
        let store: MailStore = try MailStore(accountID: account.id, directory: directory)
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        let client: TestSyncClient = TestSyncClient(uids: uids)
        let notifications: NotificationRecorder = NotificationRecorder()
        self.directory = directory
        self.account = account
        self.store = store
        self.inbox = inbox
        self.client = client
        self.notifications = notifications
        self.model = MailboxSyncModel(
            store: { _ in store },
            notify: { emails, account, mailbox in
                notifications.observe(emails, account: account, mailbox: mailbox)
            },
            syncFactory: { _, store in
                MailSync(accountID: account.id, store: store, client: client)
            }
        )
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: directory)
    }
}

/// Stands in for `NewMailNotifier`: keeps the same per-mailbox baseline and records what it would deliver.
@MainActor
private final class NotificationRecorder {
    private(set) var observations: [[Email]] = []
    private(set) var delivered: [Email] = []
    private var tracker: NewMailTracker = NewMailTracker()

    func observe(_ emails: [Email], account: Account, mailbox: Mailbox) {
        observations.append(emails)
        delivered += tracker.newEmails(emails, key: "\(account.id)-\(mailbox.id)")
    }
}

private enum TestError: Error {
    case storeUnavailable
}

private actor Counter {
    private(set) var value: Int = 0

    func increment() {
        value += 1
    }
}

private actor Gate {
    private var isOpen: Bool = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        for waiter in waiters {
            waiter.resume()
        }
        waiters.removeAll()
    }
}

private extension MailboxSyncModelTests {
    static func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }

    static func pop3Account() -> Account {
        Account(
            name: "me@example.com",
            identities: [EmailAddress("me@example.com")],
            servers: [
                Server(
                    .pop3,
                    connectionSecurity: .none,
                    authenticationType: .password,
                    username: "me@example.com",
                    hostname: "localhost"
                )
            ]
        )
    }

    static func waitUntil(_ condition: @MainActor () async -> Bool) async {
        for _ in 0..<1_000 {
            if await condition() {
                return
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}

private final class TestSyncClient: SyncIMAPClient, @unchecked Sendable {
    private struct State: Sendable {
        var uids: [UID]
        var selectedMailbox: String?
        var selectedMailboxes: [String] = []
        var status: MailboxSyncStatus = MailboxSyncStatus(
            uidValidity: UIDValidity(1),
            uidNext: nil,
            highestModSeq: nil
        )
        var selectCount: Int = 0
        var isDisconnected: Bool = false
    }

    private let state: Mutex<State>
    let gate: Gate?

    init(uids: [UID], gate: Gate? = nil) {
        state = Mutex(State(uids: uids))
        self.gate = gate
    }

    var uids: [UID] {
        get { state.withLock { $0.uids } }
        set { state.withLock { $0.uids = newValue } }
    }

    var selectCount: Int {
        state.withLock { $0.selectCount }
    }

    var selectedMailboxes: [String] {
        state.withLock { $0.selectedMailboxes }
    }

    var isDisconnected: Bool {
        state.withLock { $0.isDisconnected }
    }

    func select(mailbox: String) async throws -> MailboxSyncStatus {
        state.withLock { $0.selectCount += 1 }
        await gate?.wait()
        return state.withLock { state in
            state.selectedMailbox = mailbox
            state.selectedMailboxes.append(mailbox)
            return state.status
        }
    }

    func searchAll() async throws -> [UID] {
        state.withLock { $0.uids }
    }

    func fetchHeaders(uids: [UID]) async throws -> [Email] {
        state.withLock { state in
            uids.sorted().map { uid in
                Email(
                    subject: "Message \(uid.rawValue)",
                    uid: uid,
                    mailboxName: state.selectedMailbox,
                    uidValidity: state.status.uidValidity
                )
            }
        }
    }

    func fetchFlags(changedSince: UInt64?) async throws -> [(uid: IMAP.UID, flags: Set<IMAP.Flag>)] {
        []
    }

    func fetchFlagList() async throws -> [(uid: IMAP.UID, flags: Set<IMAP.Flag>)] {
        []
    }

    func fetchComplete(uid: UID) async throws -> Data {
        Data("Subject: Message\r\n\r\nbody".utf8)
    }

    func fetchSections(uid: UID, sections: [SectionSpecifier]) async throws -> [SectionSpecifier: Data] {
        [:]
    }

    func fetchBodyStructure(uid: UID) async throws -> BodyStructure? {
        nil
    }

    func disconnect() {
        state.withLock { $0.isDisconnected = true }
    }
}
