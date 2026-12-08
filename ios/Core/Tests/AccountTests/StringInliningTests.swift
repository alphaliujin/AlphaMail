// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Account
import Foundation
import MIME
import Testing

struct StringInliningTests {
    private func attachment(contentID: String, data: Data = Data(repeating: 0, count: 3)) -> EmailAttachment {
        EmailAttachment(
            data: data,
            contentType: try! ContentType("image/png"),
            contentID: ContentID(contentID)
        )
    }

    @Test func inlining_capsReplacementCount() {
        let html: String = String(repeating: "a", count: 100_000)
        let result: String = html.inlining(attachment: attachment(contentID: "a"))

        #expect(result.components(separatedBy: "data:image/png;base64,").count - 1 == 1_000)
        #expect(result.count < html.count * 10)
    }

    @Test func inlining_replacesNormalCid() {
        let html: String = "<img src=\"cid:image1@example.com\">"
        let result: String = html.inlining(attachment: attachment(contentID: "<image1@example.com>"))

        #expect(result.contains("data:image/png;base64,"))
        #expect(!result.contains("cid:image1@example.com"))
    }

    @Test func inlining_skipsOversizedLinks() {
        let contentID: String = String(repeating: "x", count: 600)
        let html: String = "<img src=\"cid:\(contentID)\">"
        let result: String = html.inlining(attachment: attachment(contentID: contentID))

        #expect(result == html)
    }

    @Test func inlining_cutsAtUTF8Boundary() {
        let html: String = String(repeating: "aé", count: 8)
        let result: String = html.inlining("a", with: "xx", outputLimit: 3)

        #expect(result.utf8.count <= 3)
        #expect(!result.unicodeScalars.contains { $0 == "\u{FFFD}" })
    }
}
