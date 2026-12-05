// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import IMAP

struct MailboxDiff: Equatable {
    let added: [UID]
    let removed: [UID]
}

enum SyncPlanner {
    static func diff(server: [UID], local: Set<UID>) -> MailboxDiff {
        let serverUIDs: Set<UID> = Set(server)
        return MailboxDiff(
            added: serverUIDs.subtracting(local).sorted(),
            removed: local.subtracting(serverUIDs).sorted()
        )
    }
}

/// Synchronizes one account's mailbox metadata with the server.
public actor MailSync {
    private enum Limit {
        static let headerBatch: Int = 200
        static let deleteBatch: Int = 1_000
    }

    public let accountID: UUID

    let store: MailStore
    let client: any SyncIMAPClient
    private var eventStream: AsyncStream<SyncEvent>?
    private var eventContinuation: AsyncStream<SyncEvent>.Continuation?

    public init(accountID: UUID, store: MailStore, client: any SyncIMAPClient) {
        self.accountID = accountID
        self.store = store
        self.client = client
    }

    /// The events emitted by this account's syncs.
    ///
    /// The stream is made on the first call and holds a single consumer; call it before starting a sync so no event is
    /// missed.
    public func events() -> AsyncStream<SyncEvent> {
        if let eventStream {
            return eventStream
        }
        let (stream, continuation) = AsyncStream<SyncEvent>.makeStream()
        eventStream = stream
        eventContinuation = continuation
        return stream
    }

    public func sync(mailboxes: [Mailbox]) async {
        for mailbox in mailboxes {
            emit(.mailboxStarted(mailbox.name))
            do {
                try await syncMailbox(mailbox)
                emit(.mailboxFinished(mailbox.name))
            } catch {
                emit(.failed(error.localizedDescription))
                return
            }
        }
        do {
            try await backfillContent()
            emit(.completed)
        } catch {
            emit(.failed(error.localizedDescription))
        }
    }

    public func syncMailbox(_ mailbox: Mailbox) async throws {
        let selected: MailboxSyncStatus = try await client.select(mailbox: mailbox.name)
        var stored: StoredMailbox? = try await store.mailbox(named: mailbox.name)
        if let storedValidity: UIDValidity = stored?.uidValidity,
            let selectedValidity: UIDValidity = selected.uidValidity,
            storedValidity != selectedValidity
        {
            try await store.deleteMailbox(mailbox)
            try await store.reclaimUnreferencedContent()
            stored = nil
        }

        let local: Set<UID> = try await store.localUIDs(in: mailbox)
        let server: [UID] = try await client.searchAll()
        let diff: MailboxDiff = SyncPlanner.diff(server: server, local: local)

        var synced: Int = 0
        for uids in diff.added.chunked(into: Limit.headerBatch) {
            let emails: [Email] = try await client.fetchHeaders(uids: uids)
            try await store.insert(emails, in: mailbox)
            synced += uids.count
            emit(.progress(synced: synced, total: diff.added.count))
        }

        for uids in diff.removed.chunked(into: Limit.deleteBatch) {
            try await store.deleteMessages(in: mailbox, uids: Set(uids))
        }
        try await store.reclaimUnreferencedContent()

        if stored?.highestModSeq != nil || selected.highestModSeq != nil {
            let flags: [(uid: UID, flags: Set<Flag>)] = try await client.fetchFlags(changedSince: stored?.highestModSeq)
            for entry in flags {
                try await store.setFlags(entry.flags, in: mailbox, uid: entry.uid)
            }
        } else {
            let flags: [(uid: UID, flags: Set<Flag>)] = try await client.fetchFlagList()
            for entry in flags {
                try await store.setFlags(entry.flags, in: mailbox, uid: entry.uid)
            }
        }

        try await store.upsert(
            mailbox: mailbox,
            uidValidity: selected.uidValidity,
            uidNext: selected.uidNext,
            highestModSeq: selected.highestModSeq,
            lastSync: .now
        )
    }

    private func emit(_ event: SyncEvent) {
        eventContinuation?.yield(event)
    }
}

extension Array {
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0 else {
            return [self]
        }
        return stride(from: 0, to: count, by: size).map {
            Array(self[$0..<Swift.min($0 + size, count)])
        }
    }
}
