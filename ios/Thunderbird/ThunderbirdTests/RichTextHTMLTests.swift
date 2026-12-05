// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Thunderbird
import Testing
import UIKit

struct RichTextHTMLTests {
    @Test func html_containsBoldText_whenAttributedStringIsBold() {
        let attributed: NSMutableAttributedString = NSMutableAttributedString(string: "粗体")
        attributed.addAttribute(
            .font,
            value: UIFont.boldSystemFont(ofSize: 17),
            range: NSRange(location: 0, length: 2)
        )

        let html: String = RichTextHTML.html(from: attributed)

        #expect(html.contains("粗体"))
        #expect(html.lowercased().contains("bold") || html.lowercased().contains("font-weight"))
    }

    @Test func attributedString_roundTripsChineseText() throws {
        let html: String = RichTextHTML.document("<p>你好，AlphaMail</p>")

        let attributed: NSAttributedString = try #require(RichTextHTML.attributedString(fromHTML: html))

        #expect(attributed.string.contains("你好，AlphaMail"))
    }

    @Test func document_wrapsFragmentWithUTF8() {
        let html: String = RichTextHTML.document("<p>正文</p>")

        #expect(html.contains("charset=\"utf-8\""))
        #expect(html.contains("<p>正文</p>"))
    }
}
