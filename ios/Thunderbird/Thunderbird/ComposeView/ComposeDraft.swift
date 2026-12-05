// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Account
import Foundation
import MIME
import Observation

/// Editable state for one outgoing message.
@Observable
final class ComposeDraft {
    /// Largest attachment that can be sent, in bytes.
    static let attachmentLimitBytes: Int = 10 * 1024 * 1024
    /// Largest total size of all attachments, in bytes.
    static let totalLimitBytes: Int = 20 * 1024 * 1024

    var accountID: UUID?
    var to: [String] = []
    var cc: [String] = []
    var bcc: [String] = []
    var subject: String = ""
    var body: String = ""
    var bodyHTML: String?
    var signature: String = ""
    var attachments: [ComposeAttachment] = []

    init() {}

    /// Start from an existing message, such as a reply or a forward.
    init(_ email: Email?) {
        guard let email else { return }
        subject = email.subject ?? ""
        to = email.toStringArray
        cc = email.ccStringArray
        bcc = email.bccStringArray
        body = email.body?.text ?? email.body?.html(.stripped) ?? ""
        bodyHTML = email.body?.html(.none)
        if bodyHTML == nil, !body.isEmpty {
            bodyHTML = "<p>\(Self.htmlEscaped(body))</p>"
        }
        attachments = (email.body?.attachments ?? []).compactMap { attachment in
            guard case .attachment = attachment.contentDisposition else { return nil }
            return ComposeAttachment(
                filename: attachment.contentDisposition.file?.filename ?? "attachment",
                contentType: attachment.contentType,
                data: attachment.data
            )
        }
        draftMessageID = email.messageID.first
    }

    /// The details shown in a local Sent or Drafts list.
    var metadata: LocalMessageMetadata {
        LocalMessageMetadata(subject: subject, recipients: to + cc + bcc)
    }

    private(set) var draftMessageID: String?

    /// Build the message to send from this draft.
    ///
    /// The body is sent as UTF-8 plain text encoded with base64, so Chinese and other non-ASCII text is preserved. With
    /// attachments, the body becomes `multipart/mixed` with the text as the first part.
    ///
    /// - Parameter account: Account whose identity is used as the sender.
    /// - Throws: ``ComposeDraftError`` when there is no sender or no recipient, an attachment is over the size limit,
    ///   or an error from the MIME library.
    /// - Returns: The message for ``SMTPClient``.
    func outgoingEmail(account: Account) throws -> OutgoingEmail {
        guard let sender: EmailAddress = account.emailAddress else {
            throw ComposeDraftError.noSender
        }
        let recipients: [EmailAddress] = addresses(to)
        guard !recipients.isEmpty else {
            throw ComposeDraftError.noRecipients
        }
        try validateAttachments()
        let plainText: String = signature.isEmpty ? body : body + "\n\n-- \n" + signature
        let text: Part = Part(
            data: Data(plainText.utf8).base64EncodedData(options: .lineLength76Characters),
            contentTransferEncoding: .base64,
            contentType: .text(.plain, .utf8)
        )
        let content: Part
        if let bodyHTML {
            let signatureHTML: String = signature.isEmpty ? "" : "<p>--<br>\(Self.htmlEscaped(signature))</p>"
            let html: Part = Part(
                data: Data((bodyHTML + signatureHTML).utf8).base64EncodedData(options: .lineLength76Characters),
                contentTransferEncoding: .base64,
                contentType: .text(.html, .utf8)
            )
            content = try Part(parts: [text, html], contentType: .multipart(.alternative))
        } else {
            content = text
        }
        let part: Part
        if attachments.isEmpty {
            part = content
        } else {
            part = try Part(
                parts: [content]
                    + attachments.map { attachment in
                        Part(
                            data: attachment.data.base64EncodedData(options: .lineLength76Characters),
                            contentDisposition: .attachment(
                                ContentDisposition.File(filename: attachment.filename, size: attachment.data.count)
                            ),
                            contentTransferEncoding: .base64,
                            contentType: attachment.contentType
                        )
                    }
            )
        }
        return OutgoingEmail(
            sender: sender,
            recipients: recipients,
            copied: addresses(cc),
            blindCopied: addresses(bcc),
            subject: subject,
            body: try Body(part: part)
        )
    }

    /// The alert text for a failed send, naming the recipient SMTP couldn't deliver to.
    static func errorMessage(for error: Error) -> String {
        guard case SMTPError.recipientFailed(let recipient, let failure) = error else {
            return error.localizedDescription
        }
        return String(
            format: NSLocalizedString("compose_error_recipient_failed", comment: ""),
            recipient.value,
            failure.description
        )
    }

    /// Escape text for insertion into an HTML body, keeping line breaks.
    static func htmlEscaped(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "\n", with: "<br>")
    }

    private func validateAttachments() throws {
        let totalBytes: Int = attachments.reduce(0) { $0 + $1.data.count }
        guard
            attachments.allSatisfy({ $0.data.count <= Self.attachmentLimitBytes }),
            totalBytes <= Self.totalLimitBytes
        else {
            throw ComposeDraftError.attachmentTooLarge
        }
    }

    private func addresses(_ values: [String]) -> [EmailAddress] {
        values.compactMap { value in
            let address: EmailAddress = EmailAddress(value)
            return address.isEmailAddress ? address : nil
        }
    }
}

/// Errors composing or sending a message.
enum ComposeDraftError: LocalizedError, Equatable {
    case noSender
    case noRecipients
    case noPassword
    case attachmentTooLarge

    // MARK: LocalizedError
    var errorDescription: String? {
        switch self {
        case .noSender: NSLocalizedString("compose_error_no_sender", comment: "")
        case .noRecipients: NSLocalizedString("compose_error_no_recipients", comment: "")
        case .noPassword: NSLocalizedString("compose_error_no_password", comment: "")
        case .attachmentTooLarge: NSLocalizedString("compose_error_attachment_too_large", comment: "")
        }
    }
}
