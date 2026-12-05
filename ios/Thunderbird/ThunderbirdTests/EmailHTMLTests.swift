// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Thunderbird
import Testing

struct EmailHTMLTests {
    @Test func document_blocksRemoteByDefault() {
        let html: String = EmailHTML.document(
            "<p>x</p><img src=\"https://example.com/a.png\">",
            allowRemote: false
        )
        #expect(html.contains("Content-Security-Policy"))
        #expect(!html.contains("https://example.com/a.png"))
    }

    @Test func document_allowsRemoteWhenRequested() {
        let html: String = EmailHTML.document(
            "<img src=\"https://example.com/a.png\">",
            allowRemote: true
        )
        #expect(html.contains("https://example.com/a.png"))
    }

    @Test func document_keepsLinksButBlocksRemoteSources() {
        let html: String = EmailHTML.document(
            "<a href=\"https://example.com\">link</a><img src='https://example.com/a.png'>",
            allowRemote: false
        )
        #expect(html.contains("href=\"https://example.com\""))
        #expect(!html.contains("src='https://example.com/a.png'"))
    }
}
