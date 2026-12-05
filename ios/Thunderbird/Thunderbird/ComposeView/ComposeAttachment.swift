// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import MIME

/// One file attached to an outgoing message, held in memory until the message is sent.
struct ComposeAttachment: Identifiable, Sendable {
    let id: UUID = UUID()
    let filename: String
    let contentType: ContentType
    let data: Data

    init(filename: String, contentType: ContentType? = nil, data: Data) {
        self.filename = filename
        self.contentType = contentType ?? Self.contentType(for: filename)
        self.data = data
    }

    var sizeText: String {
        ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
    }

    /// The content type guessed from the file extension; unknown extensions are `application/octet-stream`.
    static func contentType(for filename: String) -> ContentType {
        switch (filename as NSString).pathExtension.lowercased() {
        case "pdf":
            .application("pdf")
        case "png":
            .image("png")
        case "jpg", "jpeg":
            .image("jpeg")
        case "gif":
            .image("gif")
        case "webp":
            .image("webp")
        case "heic":
            .image("heic")
        case "txt":
            .text("plain", .utf8)
        case "html", "htm":
            .text("html", .utf8)
        default:
            .application("octet-stream")
        }
    }
}
