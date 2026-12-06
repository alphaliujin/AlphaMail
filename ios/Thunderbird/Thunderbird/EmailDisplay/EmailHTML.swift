// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// Wraps email HTML for display, blocking remote images and styles until the reader allows them.
enum EmailHTML {
    private static let policy: String =
        "default-src 'none'; img-src data:; style-src 'unsafe-inline'; font-src data:"

    /// The HTML to load for a message body.
    ///
    /// A message without an HTML part shows its plain text instead of a blank page.
    ///
    /// - Parameters:
    ///   - html: The message's HTML part, when it has one.
    ///   - text: The message's plain text part.
    ///   - allowRemote: Whether remote images and styles may load.
    static func document(html: String?, text: String?, allowRemote: Bool) -> String {
        guard let html, !html.isEmpty else {
            return document("<p>\(ComposeDraft.htmlEscaped(text ?? ""))</p>", allowRemote: allowRemote)
        }
        return document(html, allowRemote: allowRemote)
    }

    /// The HTML to load in the web view.
    ///
    /// - Parameters:
    ///   - html: The message body.
    ///   - allowRemote: Whether remote images and styles may load. When `false`, a Content-Security-Policy is added
    ///     and remote `src` and `background` URLs are removed.
    /// - Returns: A complete HTML document. HTML without a `<head>` is wrapped in one.
    static func document(_ html: String, allowRemote: Bool) -> String {
        guard !allowRemote else { return html }
        let blocked: String = removingRemoteSources(from: html)
        let meta: String = "<meta http-equiv=\"Content-Security-Policy\" content=\"\(policy)\">"
        if let range: Range<String.Index> = blocked.range(of: "<head[^>]*>", options: [.regularExpression, .caseInsensitive]) {
            return blocked.replacingCharacters(in: range.upperBound..<range.upperBound, with: meta)
        }
        return "<!DOCTYPE html><html><head>\(meta)</head><body>\(blocked)</body></html>"
    }

    private static func removingRemoteSources(from html: String) -> String {
        guard
            let expression: NSRegularExpression = try? NSRegularExpression(
                pattern: #"(?i)\b(src|background)\s*=\s*("https?://[^"]*"|'https?://[^']*')"#
            )
        else {
            return html
        }
        let range: NSRange = NSRange(html.startIndex..<html.endIndex, in: html)
        return expression.stringByReplacingMatches(in: html, range: range, withTemplate: #"$1="""#)
    }
}
