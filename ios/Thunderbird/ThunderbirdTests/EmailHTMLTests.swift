// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Thunderbird
import Foundation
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

    @Test func document_addsCSPWhenRemoteIsAllowed() {
        let html: String = EmailHTML.document(
            "<img src=\"https://example.com/a.png\">",
            allowRemote: true
        )
        #expect(html.contains("Content-Security-Policy"))
        #expect(html.contains("img-src data: https:"))
    }

    @Test func document_wrapsHeadEvenWhenCommentContainsDecoyHead() {
        let html: String = EmailHTML.document(
            "<!-- <head> --><img src=\"https://example.com/a.png\">",
            allowRemote: false
        )
        #expect(html.hasPrefix("<!DOCTYPE html><html><head><meta http-equiv=\"Content-Security-Policy\""))
    }

    @Test func document_keepsLinksButBlocksRemoteSources() {
        let html: String = EmailHTML.document(
            "<a href=\"https://example.com\">link</a><img src='https://example.com/a.png'>",
            allowRemote: false
        )
        #expect(html.contains("href=\"https://example.com\""))
        #expect(!html.contains("src='https://example.com/a.png'"))
    }

    @Test func document_rendersPlainTextWhenThereIsNoHTML() {
        let html: String = EmailHTML.document(html: nil, text: "Hello\n<World>", allowRemote: false)
        #expect(html.contains("Hello<br>&lt;World&gt;"))
        #expect(html.contains("Content-Security-Policy"))
    }

    @Test func document_prefersHTMLOverPlainText() {
        let html: String = EmailHTML.document(html: "<p>rich</p>", text: "plain", allowRemote: false)
        #expect(html.contains("<p>rich</p>"))
        #expect(!html.contains("plain"))
    }

    @Test func hasRemoteContent_detectsRemoteResources() {
        #expect(EmailHTML.hasRemoteContent("<img src=\"https://example.com/a.png\">"))
        #expect(EmailHTML.hasRemoteContent("<img src=//example.com/a.png>"))
        #expect(EmailHTML.hasRemoteContent("<div style=\"background: url('https://example.com/a.png')\"></div>"))
        #expect(EmailHTML.hasRemoteContent("<link rel=\"stylesheet\" href=\"https://example.com/a.css\">"))
    }

    @Test func hasRemoteContent_ignoresLocalAndDataResources() {
        #expect(!EmailHTML.hasRemoteContent("<img src=\"data:image/png;base64,AAAA\">"))
        #expect(!EmailHTML.hasRemoteContent("<p>Hello</p>"))
    }

    @Test func isAllowedLink_acceptsWebAndMailSchemes() {
        for string in ["https://example.com", "http://example.com/a", "mailto:a@example.com", "HTTPS://example.com"] {
            #expect(EmailHTML.isAllowedLink(URL(string: string)!))
        }
    }

    @Test func isAllowedLink_rejectsCustomAndFileSchemes() {
        for string in [
            "file:///etc/passwd", "tel:+15551234", "javascript:alert(1)", "data:text/html,x",
            "message://abc%40example.com"
        ] {
            #expect(!EmailHTML.isAllowedLink(URL(string: string)!))
        }
    }
}
