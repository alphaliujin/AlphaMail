// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import EmailAddress
import Foundation
import MIME

/// A message read from POP3, split into its headers and body.
struct RFC822Message {
    /// Lowercased header names and their unfolded values.
    let headers: [String: String]
    /// The body, after the first blank line.
    let body: Data

    init(_ data: Data) {
        if let range: Range<Data.Index> = Self.headerSeparator(in: data) {
            self.headers = Self.parse(headers: data[data.startIndex..<range.lowerBound])
            self.body = Data(data[range.upperBound...])
        } else {
            self.headers = Self.parse(headers: data)
            self.body = Data()
        }
    }

    /// A header's value, without decoding.
    func value(_ name: String) -> String? { headers[name.lowercased()] }

    /// The decoded Subject header.
    var subject: String? {
        value("subject").map { (try? $0.headerDecoded()) ?? $0 }
    }

    /// The Date header as a value.
    var date: Date? {
        value("date").flatMap { try? Date(rfc822Format: $0) }
    }

    var messageID: [String] { value("message-id").map { [$0] } ?? [] }
    var inReplyTo: [String] { value("in-reply-to").map { [$0] } ?? [] }

    /// The addresses in a header, with RFC 2047 display names decoded.
    func addresses(_ name: String) -> [EmailAddressProtocol] {
        guard let value: String = value(name) else { return [] }
        return Self.addressList(value).map { part in
            let address: EmailAddress = EmailAddress(part)
            if let label: String = address.label, let decoded: String = try? label.headerDecoded() {
                return EmailAddress(address.value, label: decoded)
            }
            let quotes: Foundation.CharacterSet = .init(charactersIn: "\"")
            let bare: String = address.value.trimmingCharacters(in: .whitespacesAndNewlines.union(quotes))
            if let decoded: String = try? bare.headerDecoded(), decoded != bare {
                return EmailAddress(decoded)
            }
            return address
        }
    }

    /// The MIME part for the message body.
    var bodyPart: Part {
        let contentType: ContentType = value("content-type").flatMap { try? ContentType($0) } ?? .text(.plain, .ascii)
        let transferEncoding: ContentTransferEncoding? = value("content-transfer-encoding")
            .flatMap { ContentTransferEncoding(rawValue: $0) }
        let disposition: ContentDisposition? = value("content-disposition").flatMap { ContentDisposition(rawValue: $0) }
        return Part(
            data: body,
            contentDisposition: disposition,
            contentTransferEncoding: transferEncoding,
            contentType: contentType
        )
    }

    private static func headerSeparator(in data: Data) -> Range<Data.Index>? {
        data.range(of: Data([13, 10, 13, 10])) ?? data.range(of: Data([10, 10]))
    }

    private static func parse(headers data: Data) -> [String: String] {
        guard
            let text: String = String(data: data, encoding: .isoLatin1)?
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
        else {
            return [:]
        }
        var headers: [String: String] = [:]
        var name: String?
        var value: String = ""
        func flush() {
            if let name {
                headers[name] = value.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            name = nil
            value = ""
        }
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix(" ") || line.hasPrefix("\t") {
                value += " " + line.trimmingCharacters(in: .whitespaces)
            } else {
                flush()
                guard let colon: String.Index = line.firstIndex(of: ":") else { continue }
                name = String(line[..<colon]).lowercased()
                value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            }
        }
        flush()
        return headers
    }

    private static func addressList(_ value: String) -> [String] {
        var parts: [String] = []
        var current: String = ""
        var isQuoted: Bool = false
        var angleDepth: Int = 0
        for character in value {
            switch character {
            case "\"":
                isQuoted.toggle()
                current.append(character)
            case "<":
                angleDepth += 1
                current.append(character)
            case ">":
                angleDepth = max(0, angleDepth - 1)
                current.append(character)
            case "," where !isQuoted && angleDepth == 0:
                parts.append(current)
                current = ""
            default:
                current.append(character)
            }
        }
        parts.append(current)
        return parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}

extension Email {
    /// Parse a message read from POP3, such as the response to `TOP` or `RETR`.
    ///
    /// - Parameters:
    ///   - rawMessage: The message headers and body.
    ///   - uid: The unique identifier from `UIDL`.
    ///   - mailboxName: The mailbox name to record. POP3 has a single mailbox.
    /// - Returns: The parsed email, or `nil` when the body can't be read.
    init?(rawMessage: Data, uid: String, mailboxName: String = "INBOX") {
        let message: RFC822Message = RFC822Message(rawMessage)
        self.init(
            from: message.addresses("from"),
            sender: message.addresses("sender"),
            replyTo: message.addresses("reply-to"),
            to: message.addresses("to"),
            bcc: message.addresses("bcc"),
            cc: message.addresses("cc"),
            received: message.date,
            sent: message.date,
            messageID: message.messageID,
            inReplyTo: message.inReplyTo,
            subject: message.subject,
            body: try? EmailBody(body: try Body(part: message.bodyPart)),
            uid: nil,
            mailboxName: mailboxName,
            id: uid
        )
    }
}
