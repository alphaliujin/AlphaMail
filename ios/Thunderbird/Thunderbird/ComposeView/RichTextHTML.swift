// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import UIKit

/// Converts between the HTML stored in a draft and the attributed text the editor edits.
enum RichTextHTML {
    /// Wrap an HTML fragment in a complete document with a UTF-8 content type.
    static func document(_ body: String) -> String {
        "<!DOCTYPE html><html><head><meta charset=\"utf-8\"></head><body>\(body)</body></html>"
    }

    /// Read an HTML fragment or document into attributed text.
    static func attributedString(fromHTML html: String) -> NSAttributedString? {
        let source: String = html.range(of: "<html", options: .caseInsensitive) == nil ? document(html) : html
        guard let data: Data = source.data(using: .utf8) else { return nil }
        return try? NSAttributedString(
            data: data,
            options: [
                .documentType: NSAttributedString.DocumentType.html,
                .characterEncoding: String.Encoding.utf8.rawValue
            ],
            documentAttributes: nil
        )
    }

    /// Write attributed text as an HTML document.
    static func html(from attributed: NSAttributedString) -> String {
        let range: NSRange = NSRange(location: 0, length: attributed.length)
        guard
            let data: Data = try? attributed.data(
                from: range,
                documentAttributes: [
                    .documentType: NSAttributedString.DocumentType.html,
                    .characterEncoding: String.Encoding.utf8.rawValue
                ]
            )
        else {
            return document(ComposeDraft.htmlEscaped(attributed.string))
        }
        return String(decoding: data, as: UTF8.self)
    }
}
