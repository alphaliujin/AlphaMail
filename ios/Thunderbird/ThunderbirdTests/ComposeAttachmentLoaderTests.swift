// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Thunderbird
import Foundation
import Testing

struct ComposeAttachmentLoaderTests {
    @Test func load_rejectsOversizedFileBeforeReading() async throws {
        let url: URL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(count: 64).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        var threw: Bool = false
        do {
            _ = try await ComposeAttachmentLoader.load(url: url, limit: 16)
        } catch ComposeDraftError.attachmentTooLarge {
            threw = true
        }
        #expect(threw)
    }

    @Test func load_readsSmallFile() async throws {
        let url: URL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let contents: Data = Data("hello".utf8)
        try contents.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let data: Data = try await ComposeAttachmentLoader.load(url: url, limit: 16)
        #expect(data == contents)
    }
}
