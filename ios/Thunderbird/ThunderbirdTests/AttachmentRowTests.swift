// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Thunderbird
import Account
import Foundation
import MIME
import Testing

struct AttachmentRowTests {
    @Test func attachmentInfo_usesFilenameAndSize() {
        let attachment: EmailAttachment = EmailAttachment(
            data: Data(count: 1024),
            contentType: .application("pdf"),
            contentDisposition: .attachment(.init(filename: "报告.pdf", size: 1024))
        )
        let info: AttachmentInfo = AttachmentInfo(attachment)
        #expect(info.filename == "报告.pdf")
        #expect(info.sizeText.contains("1"))
        #expect(info.isAttachment)
    }

    @Test func attachmentInfo_fallsBackToAttachmentWithoutFilename() {
        let attachment: EmailAttachment = EmailAttachment(
            data: Data(count: 4),
            contentType: .application("octet-stream")
        )
        #expect(AttachmentInfo(attachment).filename == "attachment")
    }

    @Test func attachmentInfo_ignoresInlineParts() {
        let attachment: EmailAttachment = EmailAttachment(
            data: Data(count: 4),
            contentType: .image("png"),
            contentDisposition: .inline(.init(filename: "inline.png"))
        )
        #expect(!AttachmentInfo(attachment).isAttachment)
    }
}
