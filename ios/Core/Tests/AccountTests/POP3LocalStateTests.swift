// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Account
import Foundation
import Testing

struct POP3LocalStateTests {
    @Test func pop3Flags_persistInLocalStore() async throws {
        let account: Account = Self.pop3Account()
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        Account.setLocalStore(LocalMailStore(accountID: account.id, directory: directory), for: account.id)

        try await account.setRead(true, on: Email(id: "uid-1"))

        #expect(await account.localStore.flags(for: "uid-1").read)
        #expect(await account.localStore.flags(for: "uid-1").flagged == false)
    }

    @Test func pop3Flags_manualClearLeavesOtherFlag() async throws {
        let account: Account = Self.pop3Account()
        let directory: URL = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        Account.setLocalStore(LocalMailStore(accountID: account.id, directory: directory), for: account.id)
        let email: Email = Email(id: "uid-1")

        try await account.setRead(true, on: email)
        try await account.setFlagged(true, on: email)
        try await account.setRead(false, on: email)

        #expect(await account.localStore.flags(for: "uid-1").read == false)
        #expect(await account.localStore.flags(for: "uid-1").flagged)
    }

    private static func pop3Account() -> Account {
        var account: Account = Account("me@example.com")
        account.servers = [
            Server(
                .pop3,
                connectionSecurity: .tls,
                authenticationType: .password,
                username: "me",
                hostname: "pop3.example.com",
                port: 995
            )
        ]
        return account
    }

    private static func temporaryDirectory() -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
    }
}
