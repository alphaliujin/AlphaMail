// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Account
import Foundation
import Testing

@testable import Thunderbird

struct ComposeDraftTests {
    @Test func outgoingEmail_buildsUTF8Base64BodyAndAddresses() throws {
        let draft: ComposeDraft = ComposeDraft()
        draft.to = ["to@example.com"]
        draft.cc = ["cc@example.com"]
        draft.bcc = ["bcc@example.com"]
        draft.subject = "测试主题"
        draft.body = "你好，AlphaMail"

        let account: Account = Account("sender@example.com")
        let email = try draft.outgoingEmail(account: account)

        #expect(email.sender.value == "sender@example.com")
        #expect(email.recipients.map(\.value) == ["to@example.com"])
        #expect(email.copied.map(\.value) == ["cc@example.com"])
        #expect(email.blindCopied.map(\.value) == ["bcc@example.com"])
        #expect(email.subject == "测试主题")
        #expect(email.body.contentType == .text(.plain, .utf8))
        #expect(email.body.contentTransferEncoding == .base64)

        let decoded: Data? = Data(base64Encoded: email.body.part.data, options: .ignoreUnknownCharacters)
        #expect(String(data: decoded ?? Data(), encoding: .utf8) == "你好，AlphaMail")
    }

    @Test func outgoingEmail_throws_whenThereAreNoRecipients() {
        let draft: ComposeDraft = ComposeDraft()
        let account: Account = Account("sender@example.com")
        #expect(throws: ComposeDraftError.self) {
            try draft.outgoingEmail(account: account)
        }
    }
}
