// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// Wraps email HTML for display, blocking remote images and styles until the reader allows them.
enum EmailHTML {
    private static let blockedPolicy: String =
        "default-src 'none'; img-src data:; style-src 'unsafe-inline'; font-src data:; form-action 'none'; base-uri 'none'"
    private static let allowedPolicy: String =
        "default-src 'none'; img-src data: https: http:; style-src 'unsafe-inline' https: http:; font-src data: https: http:; form-action 'none'; base-uri 'none'"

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
    /// The document is always rebuilt with a Content-Security-Policy in its own head, so a `<head>` inside a comment
    /// or an attribute can't capture it.
    ///
    /// - Parameters:
    ///   - html: The message body.
    ///   - allowRemote: Whether remote images and styles may load. When `false`, remote `src` and `background` URLs
    ///     are removed as well.
    /// - Returns: A complete HTML document.
    static func document(_ html: String, allowRemote: Bool) -> String {
        let body: String = allowRemote ? html : removingRemoteSources(from: html)
        let policy: String = allowRemote ? allowedPolicy : blockedPolicy
        let meta: String = "<meta http-equiv=\"Content-Security-Policy\" content=\"\(policy)\">"
        return "<!DOCTYPE html><html><head>\(meta)</head><body>\(body)</body></html>"
    }

    /// Whether the HTML refers to a remote image, stylesheet, font or CSS `url()`, so the reader can offer to load it.
    static func hasRemoteContent(_ html: String) -> Bool {
        guard
            let expression: NSRegularExpression = try? NSRegularExpression(
                pattern:
                    #"(?i)\b(?:src|background)\s*=\s*["']?\s*(?:https?:)?//|<link\b[^>]*\bhref\s*=\s*["']?\s*(?:https?:)?//|\burl\(\s*["']?\s*(?:https?:)?//"#
            )
        else {
            return false
        }
        let range: NSRange = NSRange(html.startIndex..<html.endIndex, in: html)
        return expression.firstMatch(in: html, range: range) != nil
    }

    /// Whether a link in a message may be opened outside the reader.
    static func isAllowedLink(_ url: URL) -> Bool {
        switch url.scheme?.lowercased() {
        case "http", "https", "mailto": true
        default: false
        }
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
