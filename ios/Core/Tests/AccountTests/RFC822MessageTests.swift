// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
@testable import Account
import Testing

struct RFC822MessageTests {
    @Test func email_parsesHeadersAndUTF8Base64Body() throws {
        let raw: String = [
            "From: =?UTF-8?B?5rWL6K+V5Y+R5Lu25Lq6?= <sender@example.com>",
            "To: recipient@example.com",
            "Subject: =?UTF-8?B?5rWL6K+V5Li76aKY?=",
            "Date: Thu, 06 Nov 2025 21:05:50 +0000",
            "Message-ID: <id@example.com>",
            "Content-Type: text/plain; charset=\"UTF-8\"",
            "Content-Transfer-Encoding: base64",
            "",
            "5L2g5aW9",
            ""
        ].joined(separator: "\r\n")

        let email: Email = try #require(Email(rawMessage: Data(raw.utf8), uid: "uid-1"))

        #expect(email.id == "uid-1")
        #expect(email.subject == "测试主题")
        #expect(email.from.first?.addresses.first?.value == "sender@example.com")
        #expect(email.from.first?.addresses.first?.label == "测试发件人")
        #expect(email.to.first?.addresses.first?.value == "recipient@example.com")
        #expect(email.messageID == ["<id@example.com>"])
        #expect(email.body?.text == "你好")
    }

    @Test func serverProtocol_pop3UsesPort995() {
        #expect(ServerProtocol.pop3.defaultPort == 995)
    }
}
