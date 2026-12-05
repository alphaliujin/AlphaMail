// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Account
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

        await fixture.model.load(mailbox: fixture.inbox, account: fixture.account)

        #expect(try await fixture.store.localUIDs(in: fixture.inbox) == [UID(1)])
        #expect(fixture.model.emails.map(\.uid) == [UID(1)])
        #expect(fixture.model.progress == nil)
        #expect(fixture.model.syncError == nil)
        #expect(fixture.notifications.observations.count == 1)
        #expect(fixture.notifications.observations.first?.map(\.uid) == [UID(1)])
        #expect(fixture.notifications.delivered.isEmpty)
    }

    @Test func model_incrementalSync_notifiesNewMail() async throws {
        let fixture: Fixture = try Fixture(uids: [UID(1)])
        defer { fixture.cleanUp() }
        await fixture.model.load(mailbox: fixture.inbox, account: fixture.account)

        fixture.client.uids = [UID(1), UID(2)]
        await fixture.model.load(mailbox: fixture.inbox, account: fixture.account)

        #expect(fixture.model.emails.map(\.uid) == [UID(2), UID(1)])
        #expect(fixture.notifications.observations.count == 2)
        #expect(fixture.notifications.delivered.map(\.subject) == ["Message 2"])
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

private final class TestSyncClient: SyncIMAPClient, @unchecked Sendable {
    private struct State: Sendable {
        var uids: [UID]
        var selectedMailbox: String?
        var status: MailboxSyncStatus = MailboxSyncStatus(
            uidValidity: UIDValidity(1),
            uidNext: nil,
            highestModSeq: nil
        )
    }

    private let state: Mutex<State>

    init(uids: [UID]) {
        state = Mutex(State(uids: uids))
    }

    var uids: [UID] {
        get { state.withLock { $0.uids } }
        set { state.withLock { $0.uids = newValue } }
    }

    func select(mailbox: String) async throws -> MailboxSyncStatus {
        state.withLock { state in
            state.selectedMailbox = mailbox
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
}
