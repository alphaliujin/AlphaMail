// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Account
import Foundation
import MIME
import Testing

@testable import Thunderbird

struct ComposeDraftTests {
    @Test func outgoingEmail_buildsUTF8Base64BodyAndAddresses() throws {
        let draft: ComposeDraft = ComposeDraft()
        draft.to = ["to@example.com"]
        draft.cc = ["cc@example.com"]
        draft.bcc = ["bcc@example.com"]
        draft.subject = "测试主题"
        draft.body = "你好，AlphaMail"

        let account: Account = Account("sender@example.com")
        let email = try draft.outgoingEmail(account: account)

        #expect(email.sender.value == "sender@example.com")
        #expect(email.recipients.map(\.value) == ["to@example.com"])
        #expect(email.copied.map(\.value) == ["cc@example.com"])
        #expect(email.blindCopied.map(\.value) == ["bcc@example.com"])
        #expect(email.subject == "测试主题")
        #expect(email.body.contentType == .text(.plain, .utf8))
        #expect(email.body.contentTransferEncoding == .base64)

        let decoded: Data? = Data(base64Encoded: email.body.part.data, options: .ignoreUnknownCharacters)
        #expect(String(data: decoded ?? Data(), encoding: .utf8) == "你好，AlphaMail")
    }

    @Test func outgoingEmail_throws_whenThereAreNoRecipients() {
        let draft: ComposeDraft = ComposeDraft()
        let account: Account = Account("sender@example.com")
        #expect(throws: ComposeDraftError.self) {
            try draft.outgoingEmail(account: account)
        }
    }

    @Test func initFromEmail_prefillsBodyAndAttachments() {
        let attachment: EmailAttachment = EmailAttachment(
            data: Data("PDF".utf8),
            contentType: .application("pdf"),
            contentDisposition: .attachment(.init(filename: "报告.pdf"))
        )
        let email: Email = Email(
            messageID: ["<id@example.com>"],
            subject: "Hi",
            body: EmailBody(text: "正文", attachments: [attachment]),
            id: "1"
        )

        let draft: ComposeDraft = ComposeDraft(email)

        #expect(draft.body == "正文")
        #expect(draft.attachments.count == 1)
        #expect(draft.attachments.first?.filename == "报告.pdf")
        #expect(draft.draftMessageID == "<id@example.com>")
    }

    @Test func outgoingEmail_buildsMultipartMixedWithAttachment() throws {
        let draft: ComposeDraft = ComposeDraft()
        draft.to = ["you@example.com"]
        draft.subject = "附件"
        draft.body = "见附件"
        draft.attachments = [
            ComposeAttachment(
                filename: "报告.pdf",
                contentType: .application("pdf"),
                data: Data("PDF".utf8)
            )
        ]

        let email = try draft.outgoingEmail(account: Account("me@example.com"))
        #expect(email.body.contentType.isMultipart)
        #expect(email.body.contentType == .multipart("mixed", email.body.contentType.boundary!))

        let parts: [Part] = try email.body.part.parts
        #expect(parts.count == 2)
        #expect(parts[0].contentType == .text(.plain, .utf8))
        #expect(parts[1].contentType == .application("pdf"))
        #expect(parts[1].contentDisposition?.file?.filename == "报告.pdf")
        #expect(Data(base64Encoded: parts[1].data, options: .ignoreUnknownCharacters) == Data("PDF".utf8))
    }

    @Test func outgoingEmail_rejectsAttachmentOverLimit() {
        let draft: ComposeDraft = ComposeDraft()
        draft.to = ["you@example.com"]
        draft.attachments = [
            ComposeAttachment(
                filename: "big.bin",
                contentType: .application("octet-stream"),
                data: Data(count: ComposeDraft.attachmentLimitBytes + 1)
            )
        ]
        #expect(throws: ComposeDraftError.attachmentTooLarge) {
            try draft.outgoingEmail(account: Account("me@example.com"))
        }
    }

    @Test func outgoingEmail_rejectsAttachmentsOverTotalLimit() {
        let draft: ComposeDraft = ComposeDraft()
        draft.to = ["you@example.com"]
        draft.attachments = (1...3).map { index in
            ComposeAttachment(
                filename: "part\(index).bin",
                contentType: .application("octet-stream"),
                data: Data(count: 7 * 1024 * 1024)
            )
        }
        #expect(throws: ComposeDraftError.attachmentTooLarge) {
            try draft.outgoingEmail(account: Account("me@example.com"))
        }
    }

    @Test func errorMessage_namesRecipient_whenSMTPRejectsOneRecipient() {
        let message: String = ComposeDraft.errorMessage(
            for: SMTPError.recipientFailed(
                EmailAddress("you@example.com"),
                .response("mailbox unavailable")
            )
        )
        #expect(message.contains("you@example.com"))
        #expect(message.contains("mailbox unavailable"))
    }

    @Test func outgoingEmail_includesPlainAndHTML_whenBodyHTMLIsSet() throws {
        let draft: ComposeDraft = ComposeDraft()
        draft.to = ["you@example.com"]
        draft.body = "你好"
        draft.bodyHTML = "<p>你好</p>"

        let email = try draft.outgoingEmail(account: Account("me@example.com"))
        let parts = try email.body.part.parts

        guard case .multipart(let subtype, _) = email.body.part.contentType else {
            Issue.record("Expected a multipart body")
            return
        }
        #expect(subtype == .alternative)
        #expect(parts.map(\.contentType) == [.text(.plain, .utf8), .text(.html, .utf8)])
        #expect(Self.decodedText(parts[0]).contains("你好"))
        #expect(Self.decodedText(parts[1]).contains("<p>你好</p>"))
    }

    @Test func outgoingEmail_appendsSignature_toBothVersions() throws {
        let draft: ComposeDraft = ComposeDraft()
        draft.to = ["you@example.com"]
        draft.body = "正文"
        draft.bodyHTML = "<p>正文</p>"
        draft.signature = "张三\nAlphaMail"

        let parts = try draft.outgoingEmail(account: Account("me@example.com")).body.part.parts
        let plain: String = Self.decodedText(parts[0])
        let html: String = Self.decodedText(parts[1])

        #expect(plain.contains("张三"))
        #expect(plain.contains("AlphaMail"))
        #expect(html.contains("张三"))
        #expect(html.contains("AlphaMail"))
        #expect(html.contains("张三<br>AlphaMail"))
    }

    @Test func outgoingEmail_escapesSignatureHTML() throws {
        let draft: ComposeDraft = ComposeDraft()
        draft.to = ["you@example.com"]
        draft.bodyHTML = "<p>正文</p>"
        draft.signature = "A&B <tag>"

        let html: String = Self.decodedText(try draft.outgoingEmail(account: Account("me@example.com")).body.part.parts[1])
        #expect(html.contains("A&amp;B &lt;tag&gt;"))
        #expect(!html.contains("<tag>"))
    }

    @Test func initFromHTMLEmail_prefillsHTMLBody() {
        let email: Email = Email(
            to: [EmailAddress("you@example.com")],
            subject: "Subject",
            body: EmailBody(html: "<p>正文</p>", text: "正文"),
            id: "email-1"
        )

        let draft: ComposeDraft = ComposeDraft(email)

        #expect(draft.bodyHTML == "<p>正文</p>")
        #expect(draft.body == "正文")
    }

    @Test func initFromPlainEmail_escapesHTML() {
        let email: Email = Email(
            to: [EmailAddress("you@example.com")],
            subject: "Subject",
            body: EmailBody(text: "1 < 2 & 3 > 2"),
            id: "email-1"
        )

        let draft: ComposeDraft = ComposeDraft(email)

        #expect(draft.bodyHTML == "<p>1 &lt; 2 &amp; 3 &gt; 2</p>")
        #expect(draft.body == "1 < 2 & 3 > 2")
    }

    @Test func outgoingEmail_keepsPlainBody_whenHTMLIsNotSet() throws {
        let draft: ComposeDraft = ComposeDraft()
        draft.to = ["you@example.com"]
        draft.body = "plain"

        let email = try draft.outgoingEmail(account: Account("me@example.com"))

        #expect(email.body.contentType == .text(.plain, .utf8))
        #expect(Self.decodedText(email.body.part) == "plain")
    }

    private static func decodedText(_ part: Part) -> String {
        let data: Data = Data(base64Encoded: part.data) ?? part.data
        return String(decoding: data, as: UTF8.self)
    }
}
