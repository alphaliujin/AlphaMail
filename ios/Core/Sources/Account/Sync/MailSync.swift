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

/// The set of mailboxes a sync covers by default.
public enum SyncMailboxes {
    /// Every mailbox except Trash and Junk, in server order.
    ///
    /// All Mail is kept: untagged Gmail mail only exists there. IMAP's non-selectable attribute isn't exposed by
    /// ``Mailbox``, so its mailboxes can't be excluded here.
    public static func defaultSelection(_ mailboxes: [Mailbox]) -> [Mailbox] {
        mailboxes.filter { $0.role != .trash && $0.role != .junk }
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
    private var isSyncing: Bool = false
    private var queuedMailboxes: [Mailbox] = []
    private var queuedNames: Set<String> = []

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

    /// Sync the given mailboxes in order, then backfill message content.
    ///
    /// Only one run is active per account: a trigger that arrives while a run is in progress joins that run's queue
    /// instead of starting a second one. A mailbox that fails does not stop the others; the run ends with a single
    /// `.failed` event naming the failed mailboxes, and `.completed` is only emitted when every mailbox succeeded.
    public func sync(mailboxes: [Mailbox]) async {
        for mailbox in mailboxes where !queuedNames.contains(mailbox.name) {
            queuedNames.insert(mailbox.name)
            queuedMailboxes.append(mailbox)
        }
        guard !isSyncing else {
            return
        }
        isSyncing = true
        defer { isSyncing = false }

        var failures: [String] = []
        while true {
            await syncQueued(into: &failures)
            if failures.isEmpty, queuedMailboxes.isEmpty {
                do {
                    try await backfillContent()
                } catch {
                    failures.append(error.localizedDescription)
                }
            }
            guard !queuedMailboxes.isEmpty else {
                break
            }
        }

        if failures.isEmpty {
            emit(.completed)
        } else {
            emit(.failed(failures.joined(separator: "; ")))
        }
    }

    private func syncQueued(into failures: inout [String]) async {
        while !queuedMailboxes.isEmpty {
            let mailbox: Mailbox = queuedMailboxes.removeFirst()
            queuedNames.remove(mailbox.name)
            emit(.mailboxStarted(mailbox.name))
            do {
                try await syncMailbox(mailbox)
                emit(.mailboxFinished(mailbox.name))
            } catch {
                failures.append("\(mailbox.name): \(error.localizedDescription)")
            }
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

        let flags: [(uid: UID, flags: Set<Flag>)]
        if selected.highestModSeq == nil {
            flags = try await client.fetchFlagList()
        } else {
            flags = try await client.fetchFlags(changedSince: stored?.highestModSeq)
        }
        for entry in flags {
            try await store.setFlags(entry.flags, in: mailbox, uid: entry.uid)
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
