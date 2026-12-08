// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Thunderbird
import Account
import Foundation
import MIME
import Testing

@MainActor
struct HTMLRenderCacheTests {
    private func attachment() -> EmailAttachment {
        EmailAttachment(data: Data(repeating: 0, count: 3), contentType: try! ContentType("image/png"))
    }

    @Test func cache_reusesDocumentForSameMessage() {
        var builds: Int = 0
        let cache: HTMLRenderCache = HTMLRenderCache { _, _, _ in
            builds += 1
            return "document-\(builds)"
        }
        let body: EmailBody = EmailBody(html: "<p>a</p>", text: nil, attachments: [])

        let first: String = cache.document(id: "INBOX:1", allowRemote: false, body: body)
        let second: String = cache.document(id: "INBOX:1", allowRemote: false, body: body)

        #expect(first == second)
        #expect(builds == 1)
    }

    @Test func cache_rebuildsWhenRemoteContentChanges() {
        var builds: Int = 0
        let cache: HTMLRenderCache = HTMLRenderCache { _, _, _ in
            builds += 1
            return "document-\(builds)"
        }
        let body: EmailBody = EmailBody(html: "<p>a</p>", text: nil, attachments: [])

        _ = cache.document(id: "INBOX:1", allowRemote: false, body: body)
        _ = cache.document(id: "INBOX:1", allowRemote: true, body: body)

        #expect(builds == 2)
    }

    @Test func cache_rebuildsWhenAttachmentsChange() {
        var builds: Int = 0
        let cache: HTMLRenderCache = HTMLRenderCache { _, _, _ in
            builds += 1
            return "document-\(builds)"
        }
        let cachedBody: EmailBody = EmailBody(html: "<img src=\"cid:a\">", text: nil, attachments: [])
        let upgradedBody: EmailBody = EmailBody(html: "<img src=\"cid:a\">", text: nil, attachments: [attachment()])

        _ = cache.document(id: "INBOX:1", allowRemote: false, body: cachedBody)
        _ = cache.document(id: "INBOX:1", allowRemote: false, body: upgradedBody)

        #expect(builds == 2)
    }
}
