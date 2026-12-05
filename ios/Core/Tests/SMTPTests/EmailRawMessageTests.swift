// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import SMTP
import Foundation
import MIME
import Testing

struct EmailRawMessageTests {
    @Test func rawMessage_includesHeadersAndBody() throws {
        let email: Email = Email(
            sender: "me@example.com",
            recipients: ["you@example.com"],
            subject: "你好",
            body: try Body(
                part: Part(
                    data: Data("正文".utf8).base64EncodedData(),
                    contentTransferEncoding: .base64,
                    contentType: .text(.plain, .utf8)
                )
            )
        )
        let raw: String = String(decoding: email.rawMessage, as: UTF8.self)
        #expect(raw.contains("Subject: =?UTF-8?B?5L2g5aW9?="))
        #expect(raw.contains("MIME-Version: 1.0"))
        #expect(raw.contains("To: you@example.com"))
        #expect(raw.contains("Content-Type: text/plain"))
    }

    @Test func rawMessage_isNotDotStuffed() throws {
        let email: Email = Email(
            sender: "me@example.com",
            recipients: ["you@example.com"],
            body: try Body(
                part: Part(
                    data: Data(".starts with a dot".utf8).base64EncodedData(),
                    contentTransferEncoding: .base64,
                    contentType: .text(.plain, .utf8)
                )
            )
        )
        #expect(!String(decoding: email.rawMessage, as: UTF8.self).contains("\r\n.."))
    }
}
