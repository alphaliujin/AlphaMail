// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Account
import Foundation
import Testing

@MainActor
struct AccountDeletionTests {
    @Test func deleteAccount_removesAccountDirectory() async throws {
        let manager: AccountManager = AccountManager()
        let account: Account = Account(name: "Deletion \(UUID().uuidString)")
        let directory: URL =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AlphaMail", isDirectory: true)
            .appendingPathComponent("Accounts", isDirectory: true)
            .appendingPathComponent(account.id.uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        manager.set(account)
        let store: MailStore = try account.mailStore
        let email: Email = Email(messageID: ["<deleted@example.com>"], subject: "Stored", uid: UID(1), mailboxName: "INBOX")
        try await store.insert([email], in: Mailbox("INBOX", role: .inbox))
        try await store.saveRawMessage(Data("Subject: Stored\r\n\r\nbody".utf8), for: email)
        #expect(FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)))

        manager.delete(account)

        #expect(!FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)))
        #expect(try account.mailStore !== store)
    }
}
