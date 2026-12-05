// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import POP3
import Testing

struct POP3DeleteSequenceTests {
    @Test func deleteSequence_quitsAndDisconnects() async throws {
        let fake: FakePOP3Deleting = FakePOP3Deleting()
        try await POP3DeleteSequence.run(fake, index: 3)
        #expect(fake.calls == ["delete", "quit", "disconnect"])
        #expect(fake.deletedIndexes == [3])
    }

    @Test func deleteSequence_deletesEveryIndexInOrder() async throws {
        let fake: FakePOP3Deleting = FakePOP3Deleting()
        try await POP3DeleteSequence.run(fake, indexes: [5, 3, 1])
        #expect(fake.deletedIndexes == [5, 3, 1])
        #expect(fake.calls == ["delete", "delete", "delete", "quit", "disconnect"])
    }

    @Test func deleteSequence_doesNothing_whenThereAreNoIndexes() async throws {
        let fake: FakePOP3Deleting = FakePOP3Deleting()
        try await POP3DeleteSequence.run(fake, indexes: [])
        #expect(fake.calls.isEmpty)
    }

    @Test func deleteSequence_disconnectsWhenDeleteFails() async throws {
        let fake: FakePOP3Deleting = FakePOP3Deleting()
        fake.error = POP3Error.commandFailed("-ERR no such message")
        await #expect(throws: POP3Error.self) {
            try await POP3DeleteSequence.run(fake, index: 3)
        }
        #expect(fake.calls == ["delete", "disconnect"])
        #expect(fake.didQuit == false)
    }

    @Test func deleteSequence_stopsBeforeQuit_whenALaterDeleteFails() async throws {
        let fake: FakePOP3Deleting = FakePOP3Deleting()
        fake.failAt = 3
        await #expect(throws: POP3Error.self) {
            try await POP3DeleteSequence.run(fake, indexes: [5, 3, 1])
        }
        #expect(fake.deletedIndexes == [5, 3])
        #expect(fake.didQuit == false)
        #expect(fake.calls.last == "disconnect")
    }
}

private final class FakePOP3Deleting: POP3Deleting, @unchecked Sendable {
    var calls: [String] = []
    var deletedIndexes: [Int] = []
    var error: (any Error)?
    var failAt: Int?
    var didQuit: Bool { calls.contains("quit") }

    func delete(_ index: Int) async throws {
        calls.append("delete")
        deletedIndexes.append(index)
        if let error {
            throw error
        }
        if index == failAt {
            throw POP3Error.commandFailed("-ERR no such message")
        }
    }

    func quit() async throws {
        calls.append("quit")
    }

    func disconnect() {
        calls.append("disconnect")
    }
}
