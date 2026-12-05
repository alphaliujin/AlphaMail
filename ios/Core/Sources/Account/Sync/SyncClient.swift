// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import IMAP
import Synchronization

/// The sync state reported when a mailbox is selected.
public struct MailboxSyncStatus: Sendable, Equatable {
    public let uidValidity: UIDValidity?
    public let uidNext: UID?
    public let highestModSeq: UInt64?

    public init(uidValidity: UIDValidity?, uidNext: UID?, highestModSeq: UInt64?) {
        self.uidValidity = uidValidity
        self.uidNext = uidNext
        self.highestModSeq = highestModSeq
    }
}

/// A progress or completion event emitted while syncing.
public enum SyncEvent: Sendable, Equatable {
    case mailboxStarted(String)
    case mailboxFinished(String)
    case progress(synced: Int, total: Int)
    case completed
    case failed(String)
}

/// The IMAP operations the sync engine needs.
public protocol SyncIMAPClient: Sendable {
    func select(mailbox: String) async throws -> MailboxSyncStatus
    func searchAll() async throws -> [UID]
    func fetchHeaders(uids: [UID]) async throws -> [Email]
    func fetchFlags(changedSince: UInt64?) async throws -> [(uid: UID, flags: Set<Flag>)]
    func fetchFlagList() async throws -> [(uid: UID, flags: Set<Flag>)]
    func fetchComplete(uid: UID) async throws -> Data
    func fetchSections(uid: UID, sections: [SectionSpecifier]) async throws -> [SectionSpecifier: Data]
    func fetchBodyStructure(uid: UID) async throws -> BodyStructure?
    /// Close the client's connection, when it owns one.
    func disconnect()
}

extension SyncIMAPClient {
    /// A client without its own connection has nothing to close.
    public func disconnect() {}
}

/// Adapts ``IMAPClient`` to ``SyncIMAPClient``.
///
/// The sync connection is dedicated to the sync engine (see ``Account/makeIMAPClient()``) and is not shared with the
/// UI, so neither side's mailbox selection interleaves with the other's. The adapter remembers which mailbox its last
/// `select` opened, so fetched headers carry the mailbox name and UIDVALIDITY that give their UIDs meaning.
public final class IMAPClientAdapter: SyncIMAPClient, @unchecked Sendable {
    private struct Selection: Sendable {
        var mailbox: String
        var uidValidity: UIDValidity?
    }

    private let client: IMAPClient
    private let selection: Mutex<Selection?> = Mutex<Selection?>(nil)

    public init(_ client: IMAPClient) {
        self.client = client
    }

    public func select(mailbox: String) async throws -> MailboxSyncStatus {
        let name: IMAP.Mailbox.Name = IMAP.Mailbox.Name(mailbox)
        let status: IMAP.Mailbox.Status = try await client.select(mailbox: name)
        selection.withLock { state in
            state = Selection(mailbox: mailbox, uidValidity: status.uidValidity)
        }
        var highestModSeq: UInt64? = status.highestModificationSequence.map { UInt64($0) }
        if highestModSeq == nil, client.capabilities.contains(.condStore) {
            // A new connection hasn't enabled CONDSTORE yet, so SELECT can leave HIGHESTMODSEQ out.
            highestModSeq = try? await client.status(mailbox: name).highestModificationSequence.map { UInt64($0) }
        }
        return MailboxSyncStatus(
            uidValidity: status.uidValidity,
            uidNext: status.nextUID,
            highestModSeq: highestModSeq
        )
    }

    public func searchAll() async throws -> [UID] {
        try await client.searchAll()
    }

    public func fetchHeaders(uids: [UID]) async throws -> [Email] {
        let selection: Selection? = selection.withLock { $0 }
        var emails: [Email] = []
        for batch in uids.chunked(into: 200) {
            guard let identifiers: IMAP.UIDSet = IMAP.UIDSet(batch) else {
                continue
            }
            let messages: MessageSet = try await client.fetch(uid: identifiers, attributes: .header)
            emails += messages.messages.map {
                Email($0, mailboxName: selection?.mailbox, uidValidity: selection?.uidValidity)
            }
        }
        return emails
    }

    public func fetchFlags(changedSince: UInt64?) async throws -> [(uid: UID, flags: Set<Flag>)] {
        let messages: MessageSet = try await client.fetch(uid: .all, attributes: [.flags], changedSince: changedSince)
        return messages.messages.compactMap { message in
            message.uid.map { (uid: $0, flags: message.flags) }
        }
    }

    public func fetchFlagList() async throws -> [(uid: UID, flags: Set<Flag>)] {
        let messages: MessageSet = try await client.fetch(uid: .all, attributes: [.flags])
        return messages.messages.compactMap { message in
            message.uid.map { (uid: $0, flags: message.flags) }
        }
    }

    public func fetchComplete(uid: UID) async throws -> Data {
        let message: IMAP.Message = try await client.fetch(uid: uid, attributes: .complete)
        guard let data: Data = message.sections[.complete] else {
            throw IMAPError.commandFailed("Message \(uid) has no raw content")
        }
        return data
    }

    public func fetchSections(uid: UID, sections: [SectionSpecifier]) async throws -> [SectionSpecifier: Data] {
        guard !sections.isEmpty else {
            return [:]
        }
        let attributes: [FetchAttribute] = sections.map { .bodySection(peek: true, $0, nil) }
        let message: IMAP.Message = try await client.fetch(uid: uid, attributes: attributes)
        return message.sections
    }

    public func fetchBodyStructure(uid: UID) async throws -> BodyStructure? {
        let message: IMAP.Message = try await client.fetch(uid: uid, attributes: [.bodyStructure(extensions: true)])
        return message.bodyStructure
    }

    public func disconnect() {
        try? client.disconnect()
    }
}
