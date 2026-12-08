// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Account
import Foundation

/// Caches the HTML document built for one message, so SwiftUI re-renders don't repeat attachment inlining.
@MainActor
final class HTMLRenderCache {
    private let build: (String?, String?, Bool) -> String
    private var cached: (id: String, allowRemote: Bool, html: String?, text: String?, attachments: Int, document: String)?

    init(build: @escaping (String?, String?, Bool) -> String = { html, text, allowRemote in
        EmailHTML.document(html: html, text: text, allowRemote: allowRemote)
    }) {
        self.build = build
    }

    func document(id: String, allowRemote: Bool, body: EmailBody?) -> String {
        let html: String? = body?.html(.none)
        let text: String? = body?.text
        let attachments: Int = body?.attachments.count ?? 0
        if let cached, cached.id == id, cached.allowRemote == allowRemote,
            cached.html == html, cached.text == text, cached.attachments == attachments
        {
            return cached.document
        }
        let document: String = build(body?.html(), text, allowRemote)
        cached = (id, allowRemote, html, text, attachments, document)
        return document
    }
}
