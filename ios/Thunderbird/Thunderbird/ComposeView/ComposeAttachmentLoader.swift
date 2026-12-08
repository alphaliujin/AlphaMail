// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// Reads a picked attachment without blocking the main thread.
enum ComposeAttachmentLoader {
    static func load(url: URL, limit: Int) async throws -> Data {
        let accessed: Bool = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }
        let size: Int = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= limit else {
            throw ComposeDraftError.attachmentTooLarge
        }
        let data: Data = try await Task.detached(priority: .userInitiated) {
            try Data(contentsOf: url)
        }.value
        guard data.count <= limit else {
            throw ComposeDraftError.attachmentTooLarge
        }
        return data
    }
}
