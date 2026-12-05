// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Account
import Foundation
import Testing

struct LocalMailStoreTests {
    @Test func saveSent_persistsAndLists() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: LocalMailStore = LocalMailStore(accountID: UUID(), directory: directory)

        let message: LocalMessage = try await store.save(
            Data("raw".utf8),
            kind: .sent,
            subject: "你好",
            recipients: ["a@example.com"],
            date: Date(timeIntervalSince1970: 0)
        )

        #expect(try await store.messages(.sent).map(\.id) == [message.id])
        #expect(try await store.message(message.id, kind: .sent) == Data("raw".utf8))
        #expect(try await store.messages(.sent).first?.subject == "你好")
        #expect(try await store.messages(.drafts).isEmpty)
    }

    @Test func delete_removesMessageAndIndexEntry() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: LocalMailStore = LocalMailStore(accountID: UUID(), directory: directory)
        let message: LocalMessage = try await store.save(
            Data("raw".utf8),
            kind: .drafts,
            subject: "Draft",
            recipients: [],
            date: Date()
        )

        try await store.delete(message.id, kind: .drafts)
        #expect(try await store.messages(.drafts).isEmpty)
    }

    @Test func flags_persistAcrossInstances() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let accountID: UUID = UUID()

        let first: LocalMailStore = LocalMailStore(accountID: accountID, directory: directory)
        try await first.setRead(true, uid: "uid-1")
        try await first.setFlagged(true, uid: "uid-1")

        let second: LocalMailStore = LocalMailStore(accountID: accountID, directory: directory)
        #expect(await second.flags(for: "uid-1").read)
        #expect(await second.flags(for: "uid-1").flagged)
        #expect(await second.flags(for: "uid-2").read == false)
    }

    @Test func corruptIndex_isTreatedAsEmpty() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: LocalMailStore = LocalMailStore(accountID: UUID(), directory: directory)
        _ = try await store.save(
            Data("raw".utf8),
            kind: .sent,
            subject: "Sent",
            recipients: [],
            date: Date()
        )
        try Data("not json".utf8).write(to: directory.appendingPathComponent("sent.json"))

        #expect(try await store.messages(.sent).isEmpty)
    }

    @Test func recordSeen_keepsOriginalDate_whenUIDIsSeenAgain() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: LocalMailStore = LocalMailStore(accountID: UUID(), directory: directory)
        let first: Date = Date(timeIntervalSince1970: 1_000)

        await store.recordSeen(["uid-1"], at: first)
        await store.recordSeen(["uid-1"], at: Date(timeIntervalSince1970: 2_000))

        #expect(await store.seenDates()["uid-1"] == first)
    }

    @Test func recordSeen_persistsAcrossInstances() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let accountID: UUID = UUID()
        let date: Date = Date(timeIntervalSince1970: 5_000)

        let first: LocalMailStore = LocalMailStore(accountID: accountID, directory: directory)
        await first.recordSeen(["uid-1"], at: date)

        let second: LocalMailStore = LocalMailStore(accountID: accountID, directory: directory)
        #expect(await second.seenDates()["uid-1"] == date)
    }

    @Test func removeSeen_dropsEntries() async throws {
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store: LocalMailStore = LocalMailStore(accountID: UUID(), directory: directory)
        await store.recordSeen(["uid-1", "uid-2"], at: Date(timeIntervalSince1970: 1_000))

        await store.removeSeen(["uid-1"])

        #expect(await store.seenDates().keys.sorted() == ["uid-2"])
    }

    private static func temporaryDirectory() -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
    }
}
