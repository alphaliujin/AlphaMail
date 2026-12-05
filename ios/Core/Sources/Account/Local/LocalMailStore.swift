// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// An entry in a local mailbox, without the message data.
public struct LocalMessage: Codable, Identifiable, Sendable {
    /// The file name of the message, without the `.eml` extension.
    public let id: String
    public let kind: LocalMailboxKind
    public let date: Date
    public let subject: String
    public let recipients: [String]
}

/// Stores sent messages, drafts and POP3 message flags on this device.
///
/// Message data is written as `<id>.eml` in a `sent` or `drafts` directory, with an index of the metadata in
/// `<kind>.json`. POP3 read and flagged state lives in `flags.json`. All access is serialized by the actor, and an
/// unreadable index or flags file is treated as empty so a corrupt file hides entries instead of crashing.
public actor LocalMailStore {
    private struct Flags: Codable {
        var read: Bool = false
        var flagged: Bool = false
    }

    private let directory: URL

    /// Make a store for one account.
    ///
    /// - Parameters:
    ///   - accountID: The account whose messages are stored.
    ///   - directory: Where to store the messages. Defaults to
    ///     `Application Support/AlphaMail/Accounts/<accountID>`.
    public init(accountID: UUID, directory: URL? = nil) {
        self.directory =
            directory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AlphaMail", isDirectory: true)
            .appendingPathComponent("Accounts", isDirectory: true)
            .appendingPathComponent(accountID.uuidString, isDirectory: true)
    }

    /// Save a message and add it to the mailbox index.
    ///
    /// - Parameters:
    ///   - data: The raw message.
    ///   - kind: The local mailbox to save it in.
    ///   - subject: The message subject, shown in the list without reading the message.
    ///   - recipients: The message recipients, shown in the list.
    ///   - date: When the message was sent or saved.
    /// - Returns: The new index entry.
    public func save(
        _ data: Data,
        kind: LocalMailboxKind,
        subject: String,
        recipients: [String],
        date: Date
    ) throws -> LocalMessage {
        try createDirectories()
        let message: LocalMessage = LocalMessage(
            id: UUID().uuidString,
            kind: kind,
            date: date,
            subject: subject,
            recipients: recipients
        )
        try write(data, to: messageURL(message.id, kind: kind))
        var messages: [LocalMessage] = try messages(kind)
        messages.append(message)
        try write(messages, to: indexURL(kind))
        return message
    }

    /// The messages in a local mailbox, newest first. A missing or unreadable index is empty.
    public func messages(_ kind: LocalMailboxKind) throws -> [LocalMessage] {
        guard let data: Data = try? Data(contentsOf: indexURL(kind)),
            let messages: [LocalMessage] = try? JSONDecoder().decode([LocalMessage].self, from: data)
        else {
            return []
        }
        return messages.sorted { $0.date > $1.date }
    }

    /// The raw message data.
    public func message(_ id: String, kind: LocalMailboxKind) throws -> Data {
        try Data(contentsOf: messageURL(id, kind: kind))
    }

    /// Remove a message from a local mailbox.
    public func delete(_ id: String, kind: LocalMailboxKind) throws {
        let url: URL = messageURL(id, kind: kind)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        var messages: [LocalMessage] = try messages(kind)
        messages.removeAll { $0.id == id }
        try write(messages, to: indexURL(kind))
    }

    /// The POP3 read and flagged state saved for a message.
    public func flags(for uid: String) -> (read: Bool, flagged: Bool) {
        let flags: Flags = (try? loadFlags()[uid]) ?? Flags()
        return (flags.read, flags.flagged)
    }

    /// Save whether a POP3 message has been read.
    public func setRead(_ read: Bool, uid: String) throws {
        try createDirectories()
        try updateFlags(uid) { $0.read = read }
    }

    /// Save whether a POP3 message is flagged.
    public func setFlagged(_ flagged: Bool, uid: String) throws {
        try createDirectories()
        try updateFlags(uid) { $0.flagged = flagged }
    }

    /// Remember when each POP3 UID was first listed.
    ///
    /// A UID that's already recorded keeps its original date, so the retention period counts from the first sync.
    public func recordSeen(_ uids: [String], at date: Date = .now) {
        guard !uids.isEmpty else { return }
        var seen: [String: Date] = seenDates()
        var changed: Bool = false
        for uid in uids where seen[uid] == nil {
            seen[uid] = date
            changed = true
        }
        guard changed else { return }
        try? writeSeen(seen)
    }

    /// The first time each POP3 UID was listed. A missing or unreadable file is empty.
    public func seenDates() -> [String: Date] {
        guard let data: Data = try? Data(contentsOf: seenURL),
            let seen: [String: Date] = try? JSONDecoder().decode([String: Date].self, from: data)
        else {
            return [:]
        }
        return seen
    }

    /// Forget UIDs that are no longer on the server.
    public func removeSeen(_ uids: Set<String>) {
        var seen: [String: Date] = seenDates()
        for uid in uids {
            seen[uid] = nil
        }
        try? writeSeen(seen)
    }

    private var seenURL: URL { directory.appendingPathComponent("pop3-seen.json") }

    private func writeSeen(_ seen: [String: Date]) throws {
        try createDirectories()
        try write(seen, to: seenURL)
    }

    private var flagsURL: URL { directory.appendingPathComponent("flags.json") }

    private func indexURL(_ kind: LocalMailboxKind) -> URL {
        directory.appendingPathComponent("\(kind.rawValue).json")
    }

    private func messageURL(_ id: String, kind: LocalMailboxKind) -> URL {
        directory.appendingPathComponent(kind.rawValue, isDirectory: true)
            .appendingPathComponent("\(id).eml")
    }

    private func createDirectories() throws {
        for kind in [LocalMailboxKind.sent, .drafts] {
            try FileManager.default.createDirectory(
                at: directory.appendingPathComponent(kind.rawValue, isDirectory: true),
                withIntermediateDirectories: true
            )
        }
    }

    private func loadFlags() throws -> [String: Flags] {
        guard let data: Data = try? Data(contentsOf: flagsURL) else {
            return [:]
        }
        return (try? JSONDecoder().decode([String: Flags].self, from: data)) ?? [:]
    }

    private func updateFlags(_ uid: String, _ update: (inout Flags) -> Void) throws {
        var all: [String: Flags] = try loadFlags()
        var flags: Flags = all[uid] ?? Flags()
        update(&flags)
        all[uid] = flags
        try write(all, to: flagsURL)
    }

    private func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func write<T: Encodable>(_ value: T, to url: URL) throws {
        try write(JSONEncoder().encode(value), to: url)
    }
}
