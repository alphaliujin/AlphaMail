// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import IMAP
import POP3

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
    /// Every selectable mailbox except Trash and Junk, in server order.
    ///
    /// All Mail is kept: untagged Gmail mail only exists there. `\Noselect` mailboxes, such as Gmail's `[Gmail]`
    /// hierarchy node, are excluded because they cannot be selected.
    public static func defaultSelection(_ mailboxes: [Mailbox]) -> [Mailbox] {
        mailboxes.filter { $0.role != .trash && $0.role != .junk && $0.isSelectable }
    }
}

/// An error raised by ``MailSync``.
public enum MailSyncError: Error {
    /// An IMAP sync was started without an IMAP client.
    case missingIMAPClient
    /// A POP3 sync was started without a POP3 client.
    case missingPOP3Client
    /// A POP3 sync downloaded every message it could, but `count` messages failed and stay queued for the next sync.
    case messagesNotDownloaded(Int)
}

extension MailSyncError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .missingIMAPClient:
            NSLocalizedString("sync_error_no_imap_connection", comment: "")
        case .missingPOP3Client:
            NSLocalizedString("sync_error_no_pop3_connection", comment: "")
        case .messagesNotDownloaded(let count):
            String(
                format: NSLocalizedString("sync_error_messages_not_downloaded", comment: ""),
                Int64(count)
            )
        }
    }
}

/// Synchronizes one account's mailbox metadata with the server.
public actor MailSync {
    private enum Limit {
        static let headerBatch: Int = 200
        static let deleteBatch: Int = 1_000
    }

    /// The name of the single mailbox a POP3 account stores its mail in.
    static let pop3MailboxName: String = "INBOX"

    /// The largest POP3 message the sync downloads; larger messages stay on the server.
    static let maximumPOP3MessageBytes: Int = POP3Client.maximumMessageBytes

    public let accountID: UUID

    let store: MailStore
    let imapClient: (any SyncIMAPClient)?
    let pop3Client: (any SyncPOP3Client)?
    private var eventStream: AsyncStream<SyncEvent>?
    private var eventContinuation: AsyncStream<SyncEvent>.Continuation?
    private var isSyncing: Bool = false
    private var queuedMailboxes: [Mailbox] = []
    private var queuedNames: Set<String> = []
    private var connectionBusy: Bool = false
    private var connectionWaiters: [CheckedContinuation<Void, Never>] = []

    public init(accountID: UUID, store: MailStore, client: any SyncIMAPClient) {
        self.accountID = accountID
        self.store = store
        self.imapClient = client
        self.pop3Client = nil
    }

    public init(accountID: UUID, store: MailStore, pop3Client: any SyncPOP3Client) {
        self.accountID = accountID
        self.store = store
        self.imapClient = nil
        self.pop3Client = pop3Client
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

    /// Disconnect the sync engine's dedicated connection.
    ///
    /// The engine is not usable afterwards; callers that drop it, such as a UI model rebuilding after a failure, close
    /// it so the server isn't left with an idle connection.
    public func close() {
        imapClient?.disconnect()
        pop3Client?.disconnect()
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
        await acquireConnection()
        guard !isSyncing else {
            releaseConnection()
            return
        }
        isSyncing = true
        defer {
            isSyncing = false
            releaseConnection()
        }

        var failures: [String] = []
        while true {
            await syncQueued(into: &failures)
            if queuedMailboxes.isEmpty {
                try? await store.refreshStoredHeaders()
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

    /// Download every message the POP3 server keeps, as one mailbox named "INBOX".
    ///
    /// POP3 sync is always a full sync of the server's mailbox, so a trigger that arrives while a sync is in progress
    /// is already covered by the running one and is dropped. New messages are downloaded complete and deleted
    /// messages are removed locally; the server's mail is never touched.
    public func syncPOP3() async throws {
        guard !isSyncing else {
            return
        }
        await acquireConnection()
        guard !isSyncing else {
            releaseConnection()
            return
        }
        isSyncing = true
        defer {
            isSyncing = false
            releaseConnection()
        }

        emit(.mailboxStarted(Self.pop3MailboxName))
        do {
            try await syncPOP3Mailbox()
        } catch {
            emit(.failed(error.localizedDescription))
            throw error
        }
        emit(.mailboxFinished(Self.pop3MailboxName))
        emit(.completed)
    }

    /// Suspend until the engine's dedicated connection is free for a new command sequence.
    ///
    /// A sequence selects a mailbox and then runs mailbox-scoped fetches, spanning several awaits. Actor isolation
    /// alone can't stop a second sequence's SELECT from landing between another sequence's SELECT and its fetches,
    /// so every entry point that runs a sequence on the shared connection holds this gate across it.
    func acquireConnection() async {
        guard connectionBusy else {
            connectionBusy = true
            return
        }
        await withCheckedContinuation { connectionWaiters.append($0) }
    }

    /// Hand the connection to the next waiter, or mark it free.
    func releaseConnection() {
        guard !connectionWaiters.isEmpty else {
            connectionBusy = false
            return
        }
        connectionWaiters.removeFirst().resume()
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
        guard let client: any SyncIMAPClient = imapClient else {
            throw MailSyncError.missingIMAPClient
        }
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

    /// Download new messages and remove deleted ones, by comparing the server's UIDL list with the stored mapping.
    private func syncPOP3Mailbox() async throws {
        guard let client: any SyncPOP3Client = pop3Client else {
            throw MailSyncError.missingPOP3Client
        }
        let inbox: Mailbox = Mailbox(Self.pop3MailboxName, role: .inbox)
        let uidl: [Int: String] = try await client.uidl()
        let sizes: [Int: Int] = Dictionary(
            ((try? await client.list()) ?? []).map { ($0.index, $0.size) },
            uniquingKeysWith: { first, _ in first }
        )
        let serverUIDLs: Set<String> = Set(uidl.values)
        let indexByUIDL: [String: Int] = Dictionary(
            uidl.map { ($0.value, $0.key) },
            uniquingKeysWith: { first, _ in first }
        )
        let mapping: [String: UID] = try await store.pop3Mapping(in: inbox)

        let removedUIDs: Set<UID> = Set(mapping.compactMap { serverUIDLs.contains($0.key) ? nil : $0.value })
        for uids in removedUIDs.sorted(by: { $0.rawValue < $1.rawValue }).chunked(into: Limit.deleteBatch) {
            try await store.deletePOP3Messages(in: inbox, uids: Set(uids))
        }
        // A leftover row of an interrupted download has no mapping; drop it so its UID can be reused.
        try await store.deletePOP3MessagesWithoutMapping(in: inbox)
        // Reclaim before UIDs are allocated, so a reused UID cannot collide with orphaned content.
        try await store.reclaimUnreferencedContent()

        let kept: [String: UID] = mapping.filter { serverUIDLs.contains($0.key) }
        let healable: [(uidl: String, uid: UID)] = try await store.pop3EntriesNeedingContent(in: inbox)
        let added: Set<String> = serverUIDLs.subtracting(Set(kept.keys))
        let total: Int = added.count + healable.count

        var synced: Int = 0
        var failed: Int = 0
        for entry in healable {
            guard let index: Int = indexByUIDL[entry.uidl] else {
                continue
            }
            if let size: Int = sizes[index], size > Self.maximumPOP3MessageBytes {
                failed += 1
                continue
            }
            do {
                let raw: Data = Data(try await client.retrieve(index).utf8)
                try await storePOP3Message(raw, uidl: entry.uidl, uid: entry.uid, in: inbox)
                synced += 1
                emit(.progress(synced: synced, total: total))
            } catch {
                // A failing message must not stop the others; it stays queued for the next sync.
                failed += 1
            }
        }

        for (index, identifier) in uidl.sorted(by: { $0.key < $1.key }) where added.contains(identifier) {
            if let size: Int = sizes[index], size > Self.maximumPOP3MessageBytes {
                failed += 1
                continue
            }
            do {
                let uid: UID = try await store.allocatePOP3UID(in: inbox)
                let raw: Data = Data(try await client.retrieve(index).utf8)
                try await storePOP3Message(raw, uidl: identifier, uid: uid, in: inbox)
                synced += 1
                emit(.progress(synced: synced, total: total))
            } catch {
                failed += 1
            }
        }
        try? await store.refreshStoredHeaders()
        try await store.upsert(mailbox: inbox, uidValidity: nil, uidNext: nil, highestModSeq: nil, lastSync: .now)
        guard failed == 0 else {
            throw MailSyncError.messagesNotDownloaded(failed)
        }
    }

    private func storePOP3Message(_ raw: Data, uidl: String, uid: UID, in mailbox: Mailbox) async throws {
        let parsed: Email? = Email(rawMessage: raw, uid: uidl, mailboxName: mailbox.name)
        let email: Email = Email(
            from: parsed?.from ?? [],
            sender: parsed?.sender ?? [],
            replyTo: parsed?.replyTo ?? [],
            to: parsed?.to ?? [],
            bcc: parsed?.bcc ?? [],
            cc: parsed?.cc ?? [],
            received: parsed?.received,
            sent: parsed?.sent,
            messageID: parsed?.messageID ?? [],
            inReplyTo: parsed?.inReplyTo ?? [],
            subject: parsed?.subject,
            body: parsed?.body,
            uid: uid,
            mailboxName: mailbox.name,
            id: uidl
        )
        // The mapping row is written last: anything a crash loses before it is redone on the next sync.
        try await store.saveRawMessage(raw, for: email)
        try await store.insert([email], in: mailbox, preservingFlags: true)
        try await store.indexBody(
            subject: email.subject,
            text: Self.indexedText(text: email.body?.text, html: email.body?.html(.none)),
            for: ContentKey.forEmail(email)
        )
        try await store.insertPOP3Mapping(uidl: uidl, uid: uid, in: mailbox)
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
