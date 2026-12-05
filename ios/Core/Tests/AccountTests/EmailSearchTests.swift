// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Account
import Foundation
import Testing

struct EmailSearchTests {
    @Test func matches_findsChineseSubject_andAddress() {
        let email = Email(
            from: [EmailAddress("zhang@example.com", label: "张三")],
            to: [EmailAddress("you@example.com")],
            subject: "季度报告",
            body: EmailBody(text: "见附件"),
            id: "1"
        )

        #expect(email.matches("报告"))
        #expect(email.matches("ZHANG@EXAMPLE.COM"))
        #expect(email.matches("张三"))
        #expect(email.matches("附件"))
        #expect(!email.matches("不存在"))
    }

    @Test func matches_returnsFalse_whenQueryIsBlank() {
        let email = Email(subject: "报告", id: "1")

        #expect(!email.matches("   "))
    }

    @Test func matches_checksRecipients() {
        let email = Email(
            to: [EmailAddress("team@example.com", label: "项目组")],
            cc: [EmailAddress("boss@example.com")],
            id: "1"
        )

        #expect(email.matches("项目组"))
        #expect(email.matches("boss@example.com"))
    }

    @Test func search_returnsEmpty_whenQueryIsBlank() async throws {
        let account: Account = Account("user@example.com")

        #expect(try await account.search("   ", in: Mailbox("INBOX")).isEmpty)
    }
}
