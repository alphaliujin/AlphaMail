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
    var accountID: UUID?
    var to: [String] = []
    var cc: [String] = []
    var bcc: [String] = []
    var subject: String = ""
    var body: String = ""

    init() {}

    /// Start from an existing message, such as a reply or a forward.
    init(_ email: Email?) {
        guard let email else { return }
        subject = email.subject ?? ""
        to = email.toStringArray
        cc = email.ccStringArray
        bcc = email.bccStringArray
    }

    /// Build the message to send from this draft.
    ///
    /// The body is sent as UTF-8 plain text encoded with base64, so Chinese and other non-ASCII text is preserved.
    ///
    /// - Parameter account: Account whose identity is used as the sender.
    /// - Throws: ``ComposeDraftError`` when there is no sender or no recipient, or an error from the MIME library.
    /// - Returns: The message for ``SMTPClient``.
    func outgoingEmail(account: Account) throws -> OutgoingEmail {
        guard let sender: EmailAddress = account.emailAddress else {
            throw ComposeDraftError.noSender
        }
        let recipients: [EmailAddress] = addresses(to)
        guard !recipients.isEmpty else {
            throw ComposeDraftError.noRecipients
        }
        let part: Part = Part(
            data: Data(body.utf8).base64EncodedData(options: .lineLength76Characters),
            contentTransferEncoding: .base64,
            contentType: .text(.plain, .utf8)
        )
        return OutgoingEmail(
            sender: sender,
            recipients: recipients,
            copied: addresses(cc),
            blindCopied: addresses(bcc),
            subject: subject,
            body: try Body(part: part)
        )
    }

    private func addresses(_ values: [String]) -> [EmailAddress] {
        values.compactMap { value in
            let address: EmailAddress = EmailAddress(value)
            return address.isEmailAddress ? address : nil
        }
    }
}

/// Errors composing or sending a message.
enum ComposeDraftError: LocalizedError {
    case noSender
    case noRecipients
    case noPassword

    // MARK: LocalizedError
    var errorDescription: String? {
        switch self {
        case .noSender: NSLocalizedString("compose_error_no_sender", comment: "")
        case .noRecipients: NSLocalizedString("compose_error_no_recipients", comment: "")
        case .noPassword: NSLocalizedString("compose_error_no_password", comment: "")
        }
    }
}
