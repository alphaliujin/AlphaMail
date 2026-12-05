// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

/// The POP3 commands needed to delete one message and commit the deletion.
public protocol POP3Deleting {
    func delete(_ index: Int) async throws
    func quit() async throws
    func disconnect()
}

extension POP3Client: POP3Deleting {}

/// Deletes one message and commits the deletion.
///
/// `DELE` only marks a message; the server applies the mark when the session ends with `QUIT`. The connection is
/// always closed afterwards, because a failure before `QUIT` leaves the message in place and the next operation has to
/// open a new session anyway.
public enum POP3DeleteSequence {
    public static func run(_ client: some POP3Deleting, index: Int) async throws {
        defer { client.disconnect() }
        try await client.delete(index)
        try await client.quit()
    }
}
