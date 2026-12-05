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

/// Deletes messages and commits the deletions.
///
/// `DELE` only marks a message; the server applies the marks when the session ends with `QUIT`. The connection is
/// always closed afterwards, because a failure before `QUIT` leaves the messages in place and the next operation has
/// to open a new session anyway.
public enum POP3DeleteSequence {
    public static func run(_ client: some POP3Deleting, index: Int) async throws {
        try await run(client, indexes: [index])
    }

    /// Delete messages in the given order, then commit.
    ///
    /// - Parameters:
    ///   - client: The connected client.
    ///   - indexes: The message numbers to delete, usually highest first so earlier deletions don't shift the ones
    ///     still to delete.
    public static func run(_ client: some POP3Deleting, indexes: [Int]) async throws {
        guard !indexes.isEmpty else { return }
        defer { client.disconnect() }
        for index in indexes {
            try await client.delete(index)
        }
        try await client.quit()
    }
}
