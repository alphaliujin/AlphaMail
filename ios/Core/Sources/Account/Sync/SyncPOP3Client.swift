// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import CryptoKit
import Foundation
import IMAP
import POP3

/// The POP3 operations the sync engine needs.
///
/// POP3 has no UIDs or folders: the sync downloads every message the server keeps, keyed by the `UIDL` each message
/// reports.
public protocol SyncPOP3Client: Sendable {
    func list() async throws -> [(index: Int, size: Int)]
    func uidl() async throws -> [Int: String]
    func retrieve(_ index: Int) async throws -> String
}

/// A stable `UID` for a POP3 message, derived from its `UIDL`.
///
/// POP3 messages have no UID; the `UIDL` is their stable identity. The local store keys each message row by a
/// `UID`, so the `UIDL`'s SHA-256 digest is masked to a positive 63-bit value and truncated to fit `UID`'s 32
/// bits. The same `UIDL` always maps to the same `UID`.
func pop3UID(for uidl: String) -> UID {
    var value: UInt64 = 0
    for byte in SHA256.hash(data: Data(uidl.utf8)).prefix(8) {
        value = (value << 8) | UInt64(byte)
    }
    return UID(rawValue: UInt32(truncatingIfNeeded: value & UInt64(Int64.max)))
}

/// Adapts ``POP3Client`` to ``SyncPOP3Client``.
///
/// The sync connection is dedicated to the sync engine and is not shared with the UI, so neither side's commands
/// interleave with the other's. The adapter wraps the client so ``MailSync`` can hold it as `any SyncPOP3Client`.
public final class POP3ClientAdapter: SyncPOP3Client, @unchecked Sendable {
    private let client: POP3Client

    public init(_ client: POP3Client) {
        self.client = client
    }

    public func list() async throws -> [(index: Int, size: Int)] {
        try await client.list()
    }

    public func uidl() async throws -> [Int: String] {
        try await client.uidl()
    }

    public func retrieve(_ index: Int) async throws -> String {
        try await client.retrieve(index)
    }
}
