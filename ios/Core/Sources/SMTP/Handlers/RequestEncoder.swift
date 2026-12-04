// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import EmailAddress
import Foundation
import MIME
import NIOCore

/// The commands the client sends, in the order a send uses them.
enum Request {
    /// `EHLO`, the greeting, with a host name.
    ///
    /// ``SendHandler`` passes the server's host name, but
    /// [RFC 5321](https://www.rfc-editor.org/rfc/rfc5321#section-4.1.1.1) expects the client's own domain or address.
    // TODO: Send the client's own host name, or an address literal, in `EHLO`.
    case hello(String)
    /// `STARTTLS`, which asks to upgrade the connection to TLS.
    case startTLS
    /// `AUTH LOGIN`, which starts signing in with a user name and password.
    ///
    /// - Important: It's the only sign-in method, so accounts that use OAuth2, which need `XOAUTH2` or `OAUTHBEARER`,
    ///   can't send. The Account module also refuses OAuth2 for SMTP.
    // TODO: Support `XOAUTH2` or `OAUTHBEARER`, and `AUTH PLAIN`, choosing from the methods the server lists after
    // `EHLO`.
    case authLogin
    /// The user name for `AUTH LOGIN`, written as base64.
    case authUser(String)
    /// The password for `AUTH LOGIN`, written as base64.
    case authPassword(String)
    /// `MAIL FROM` with the sender's address.
    case mailFrom(EmailAddress)
    /// `RCPT TO` with one recipient's address.
    case recipient(EmailAddress)
    /// `DATA`, which asks to start sending the email.
    case data
    /// The email itself: its headers, its body, and the line with a single `.` that ends it.
    case transferData(Email)
    /// `QUIT`, which ends the session.
    case quit
}

/// Writes each ``Request`` as the line of text SMTP sends, ending with CRLF.
struct RequestEncoder: MessageToByteEncoder {

    // MARK: MessageToByteEncoder
    typealias OutboundIn = Request

    /// Write one command.
    ///
    /// For ``Request/transferData(_:)`` the email is written as `From`, `To`, `Cc`, `Date`, `Message-ID`, `Subject`
    /// and `MIME-Version` headers, then the body's own headers and content, then the line with a single `.`. Addresses
    /// are separated with commas, as [RFC 5322](https://www.rfc-editor.org/rfc/rfc5322#section-3.4) requires, and
    /// display names and subjects that aren't ASCII are encoded as
    /// [RFC 2047](https://www.rfc-editor.org/rfc/rfc2047) words. Body lines that start with `.` are sent with an extra
    /// `.` ([RFC 5321 section 4.5.2](https://www.rfc-editor.org/rfc/rfc5321#section-4.5.2)), so only that last line
    /// ends the email.
    ///
    /// - Parameters:
    ///   - data: The command to write.
    ///   - out: The buffer to write it to.
    /// - Note: Bcc addresses receive the email but aren't listed in its headers, as RFC 5322 requires. The `Date`
    ///   header is written in the RFC 822 English format regardless of the device's locale (#626).
    // TODO: Split long non-ASCII subjects and names into several RFC 2047 encoded words.
    func encode(data: OutboundIn, out: inout ByteBuffer) throws {
        switch data {
        case .hello(let hostname):
            out.writeString("EHLO \(hostname)")
        case .startTLS:
            out.writeString("STARTTLS")
        case .authLogin:
            out.writeString("AUTH LOGIN")
        case .authUser(let value), .authPassword(let value):
            out.writeBytes((value.data(using: .utf8) ?? Data()).base64EncodedData())
        case .mailFrom(let emailAddress):
            out.writeString("MAIL FROM:<\(emailAddress.value)>")
        case .recipient(let emailAddress):
            out.writeString("RCPT TO:<\(emailAddress.value)>")
        case .data:
            out.writeString("DATA")
        case .transferData(let email):
            out.writeString("From: \(headerAddress(email.sender))\(crlf)")
            out.writeString("To: \(email.recipients.map(headerAddress).joined(separator: ", "))\(crlf)")
            if !email.copied.isEmpty {
                out.writeString("Cc: \(email.copied.map(headerAddress).joined(separator: ", "))\(crlf)")
            }
            out.writeString("Date: \(email.date.rfc822Format())\(crlf)")
            out.writeString("Message-ID: \(email.messageID)\(crlf)")
            out.writeString("Subject: \(headerValue(email.subject))\(crlf)")
            out.writeString("MIME-Version: 1.0\(crlf)")
            out.writeBytes(email.body.rawValue.dotStuffed())
            out.writeString("\(crlf).")
        case .quit:
            out.writeString("QUIT")
        }
        out.writeString(crlf)
    }

    /// An address with its display name encoded when it isn't ASCII.
    private func headerAddress(_ address: EmailAddress) -> String {
        guard let label: String = address.label, !label.isEmpty else {
            return address.value
        }
        return "\(headerValue(label)) <\(address.value)>"
    }

    /// Header text with line breaks removed and, when it isn't ASCII, encoded as an RFC 2047 word.
    private func headerValue(_ text: String) -> String {
        let text: String =
            text
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
        return (try? text.headerEncoded()) ?? text
    }
}

/// Extends `Data` with functions for resolving specific sequences that terminate emails.
private extension Data {
    /// The data with an extra `.` added to every line that starts with `.`, as
    /// [RFC 5321 section 4.5.2](https://www.rfc-editor.org/rfc/rfc5321#section-4.5.2) requires, so no line of the
    /// email can be read as the `.` that ends it. The server removes the extra `.` again.
    func dotStuffed() -> Self {
        var stuffed: Self = Self()
        stuffed.reserveCapacity(count)
        var isLineStart: Bool = true
        for byte in self {
            if isLineStart, byte == UInt8(ascii: ".") {
                stuffed.append(byte)
            }
            stuffed.append(byte)
            isLineStart = byte == UInt8(ascii: "\n")
        }
        return stuffed
    }
}
