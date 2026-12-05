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
    }

    @Test func deleteSequence_disconnectsWhenDeleteFails() async throws {
        let fake: FakePOP3Deleting = FakePOP3Deleting()
        fake.error = POP3Error.commandFailed("-ERR no such message")
        await #expect(throws: POP3Error.self) {
            try await POP3DeleteSequence.run(fake, index: 3)
        }
        #expect(fake.calls == ["delete", "disconnect"])
    }
}

private final class FakePOP3Deleting: POP3Deleting, @unchecked Sendable {
    var calls: [String] = []
    var error: (any Error)?

    func delete(_ index: Int) async throws {
        calls.append("delete")
        if let error {
            throw error
        }
    }

    func quit() async throws {
        calls.append("quit")
    }

    func disconnect() {
        calls.append("disconnect")
    }
}
