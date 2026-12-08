// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// One piece of a MIME message: its headers and its content, described in
/// [RFC 2045](https://www.rfc-editor.org/rfc/rfc2045#section-2.5).
///
/// `Part` can contain data for a single piece of text or binary, or they can themselves be multipart, containing one or
/// more subparts. `Part` encodes and decodes complete plain text or MIME message part using `RawRepresentable`
/// conformance.
///
/// ## Example
///
/// Read a message and walk its subparts:
///
/// ```swift
/// let message = try Part(
///     """
///     Content-Type: multipart/alternative; boundary="b1"
///
///     --b1
///     Content-Type: text/plain; charset=us-ascii
///
///     Hello
///     --b1
///     Content-Type: text/html; charset=us-ascii
///
///     <p>Hello</p>
///     --b1--
///     """
/// )
///
/// for part in try message.parts {
///     print(part.contentType)  // text/plain; charset=us-ascii, then text/html; charset=us-ascii
///     print(String(data: part.data, encoding: .ascii) ?? "")  // Hello, then <p>Hello</p>
/// }
///
/// let wire: Data = message.rawValue  // The message written back out, with CRLF line endings.
/// ```
///
/// - Important: Reading a part from text (`Part(_:)`) changes the data: CRLF line endings become `\n`, and
///   header unfolding is applied to the whole text, including the content, so a content line that starts with a space
///   and `b`, a space and `<`, or a tab is joined to the line before it (a tab is removed). A part with no Content-Type
///   header can't be read, though RFC 2045 says the type then defaults to `text/plain; charset=us-ascii`. A header
///   whose value contains `: ` is skipped. `description` and ``rawValue`` crash if the data isn't ASCII.
// TODO: Unfold only the header lines, keep the content bytes as they are, and default a missing Content-Type to
// text/plain (#627, #628).
// TODO: Return an error instead of force unwrapping non-ASCII data in `description`.
public struct Part: CustomStringConvertible, RawRepresentable, Sendable {

    /// The deepest multipart nesting that is decoded. Deeper messages are rejected as malformed instead of exhausting
    /// the stack.
    public static let maximumDepth: Int = 32
    /// The most subparts one multipart part may contain.
    public static let maximumParts: Int = 1000

    /// Instruct mail client to display decoded body part inline, in message, or link as an attachment. Optionally include file name and other metadata for source file.
    public let contentDisposition: ContentDisposition?
    /// How the part's data is encoded, or `nil` if the header is missing (meaning 7-bit ASCII).
    public let contentTransferEncoding: ContentTransferEncoding?
    /// The part's Content-ID, used to refer to it from another part with a `cid:` URL.
    public let contentID: ContentID?
    /// The kind of content the part holds.
    public let contentType: ContentType
    /// The suggested file name from the Content-Type `name` parameter, if the header has one.
    ///
    /// Some senders name an attachment only here, without a Content-Disposition filename.
    public let name: String?

    /// The actual part content, encoded as an ASCII string using the transfer encoding specified in the part header; typically base64 or quoted-printable
    public let data: Data

    /// The headers to write for this part: Content-Disposition, Content-Transfer-Encoding and Content-Type, in that
    /// order, leaving out any that are `nil`.
    ///
    /// - Important: ``contentID`` is not included, so a part that is written out loses its Content-ID.
    public var headers: [Header] {
        var headers: [Header] = []
        if let contentDisposition, let header: Header = try? Header(.contentDisposition, "\(contentDisposition)") {
            headers.append(header)
        }
        if let contentTransferEncoding, let header: Header = try? Header(.contentTransferEncoding, "\(contentTransferEncoding)") {
            headers.append(header)
        }
        let value: String = "\(contentType)"
        if let header: Header = try? Header(.contentType, value.ascii == nil ? "application/octet-stream" : value) {
            headers.append(header)
        }
        return headers
    }

    /// Multipart data decoded into parts
    ///
    /// The data is split at every `--` followed by the boundary, whether or not it starts a line, the text before the
    /// first and after the last boundary is dropped, and each subpart is read after its surrounding whitespace is
    /// trimmed. The data is read through ISO Latin 1, whose characters map one-to-one onto bytes, so subparts that use
    /// `8bit` or `binary` transfer encoding keep their data even when it isn't ASCII.
    ///
    /// - Throws: `MIMEError.contentTypeNotMultipart` if the part isn't multipart, or `MIMEError.dataNotDecoded` if the
    ///   data has no subparts, plus any error reading a subpart.
    public var parts: [Self] {
        get throws {
            switch contentType {
            case .multipart(_, let boundary):
                guard
                    let parts: [String] = String(data: data, encoding: .isoLatin1)?
                        .components(separatedBy: "--\(boundary)")
                        .dropFirst().dropLast(),
                    !parts.isEmpty
                else {
                    throw MIMEError.dataNotDecoded(data, encoding: .ascii)
                }
                guard parts.count <= Self.maximumParts else {
                    throw MIMEError.tooManyParts
                }
                return try parts.map { try Self($0.trimmed(), encoding: .isoLatin1) }
            default:
                throw MIMEError.contentTypeNotMultipart
            }
        }
    }

    /// Encode multiple data parts  into a single part.
    ///
    /// - Parameters:
    ///   - parts: The subparts, each written after a boundary line.
    ///   - contentType: A multipart type whose boundary separates the subparts. Defaults to `multipart/mixed` with a
    ///     new random boundary.
    /// - Throws: `MIMEError.contentTypeNotPossible` if the type isn't multipart, or `MIMEError.dataNotFound` if there
    ///   are no subparts.
    // TODO: Nothing outside the MIME tests builds a part from subparts yet; the app only reads messages.
    public init(parts: [Self], contentType: ContentType = .multipart(.mixed)) throws {
        switch contentType {
        case .multipart(_, let boundary):
            let data: Data = try parts.data(using: boundary)
            self.init(data: data, contentType: contentType)
        default:
            throw MIMEError.contentTypeNotPossible(contentType)
        }
    }

    /// Read headers and decode body part from raw ASCII blob.
    ///
    /// Only Content-Disposition, Content-Transfer-Encoding, Content-Type and Content-ID are kept, and header names are
    /// matched without regard to case. The content is everything after the first blank line, trimmed.
    ///
    /// - Parameter description: The part as text: header lines, a blank line, then the content.
    /// - Throws: `MIMEError.dataNotFound` if there is no blank line, or `MIMEError.dataNotDecoded` if there's no
    ///   readable Content-Type header or the content isn't ASCII.
    public init(_ description: String) throws {
        try self.init(description, encoding: .ascii)
    }

    /// Read a part from text whose characters map one-to-one onto bytes in `encoding`.
    ///
    /// Multipart data that holds an `8bit` or `binary` subpart isn't ASCII, so its subparts are read through ISO
    /// Latin 1, whose characters map one-to-one onto bytes, preserving the subpart's data.
    ///
    /// - Parameters:
    ///   - description: The part as text: header lines, a blank line, then the content.
    ///   - encoding: The encoding that maps the text's characters back onto the bytes it was read from.
    init(_ description: String, encoding: String.Encoding) throws {
        let description: String =
            description
            .replacingOccurrences(of: crlf, with: "\n")
            .replacingOccurrences(of: "\n b", with: " b")  // Handle soft wrap caused by long data boundary
            .replacingOccurrences(of: "\n <", with: " <")  // Handle soft wrap caused by long email address label
            .replacingOccurrences(of: "\n\t", with: "")
        let components: [String] = description.components(separatedBy: "\n")
        guard let index: Int = components.firstIndex(of: "") else {
            throw MIMEError.dataNotFound
        }
        var headerLines: [String] = []
        for line in components[0..<index] {
            if (line.hasPrefix(" ") || line.hasPrefix("\t")), !headerLines.isEmpty {
                headerLines[headerLines.count - 1] += " " + line.trimmed()
            } else {
                headerLines.append(line)
            }
        }
        var contentDisposition: ContentDisposition?
        var contentTransferEncoding: ContentTransferEncoding?
        var contentType: ContentType?
        var contentID: ContentID?
        var name: String?
        for component in headerLines {
            let header: [String] = component.components(separatedBy: ": ").map { $0.trimmed() }
            guard header.count == 2 else { continue }
            switch header[0].lowercased() {  // MIME headers are case-sensitive, but no harm in fuzzy matching
            case "content-disposition":
                contentDisposition = ContentDisposition(rawValue: header[1])
            case "content-transfer-encoding":
                contentTransferEncoding = ContentTransferEncoding(rawValue: header[1])
            case "content-type":
                contentType = ContentType(rawValue: header[1])
                name = header[1].parameters["name"].map { (try? $0.headerDecoded()) ?? $0 }
            case "content-id":
                contentID = ContentID(header[1])
            default:
                continue
            }
        }
        guard let data: Data = components.dropFirst(index).joined(separator: "\n").trimmed().data(using: encoding),
            let contentType
        else {
            throw MIMEError.dataNotDecoded(description.data(using: encoding) ?? Data(), encoding: encoding)
        }
        self.init(
            data: data,
            contentDisposition: contentDisposition,
            contentTransferEncoding: contentTransferEncoding,
            contentID: contentID,
            contentType: contentType,
            name: name
        )
    }

    /// Read headers and decode body from raw ASCII data.
    ///
    /// - Parameter description: The part as ASCII bytes.
    /// - Throws: `MIMEError.dataNotDecoded` if the bytes aren't ASCII, otherwise the errors the `String` initializer
    ///   throws.
    public init(_ description: Data) throws {
        guard let description: String = String(data: description, encoding: .ascii) else {
            throw MIMEError.dataNotDecoded(description, encoding: .ascii)
        }
        try self.init(description)
    }

    /// Make a part from its content and headers.
    ///
    /// - Parameters:
    ///   - data: The content, already encoded as ASCII with `contentTransferEncoding`.
    ///   - contentDisposition: How to present the part, if it's an attachment or inline.
    ///   - contentTransferEncoding: How the content is encoded.
    ///   - contentID: The part's identifier for `cid:` references.
    ///   - contentType: The kind of content.
    ///   - name: The suggested file name from a Content-Type `name` parameter.
    public init(
        data: Data,
        contentDisposition: ContentDisposition? = nil,
        contentTransferEncoding: ContentTransferEncoding? = nil,
        contentID: ContentID? = nil,
        contentType: ContentType,
        name: String? = nil
    ) {
        self.contentDisposition = contentDisposition
        self.contentTransferEncoding = contentTransferEncoding
        self.contentID = contentID
        self.contentType = contentType
        self.name = name
        self.data = data
    }

    // MARK: CustomStringConvertible
    public var description: String { String(data: rawValue, encoding: .ascii)! }

    // MARK: RawRepresentable
    /// The part as ASCII data: each header on its own line, a blank line, then the content, with every line ending in
    /// CRLF.
    public var rawValue: Data {
        var data: Data = Data()
        for header in headers {
            data.append("\(header)".data(using: .ascii)!)
            data.append(.crlf)
        }
        data.append(.crlf)
        data.append(self.data)
        data.append(.crlf)
        return data
    }

    /// Read a part from raw data, or return `nil` if it can't be read.
    public init?(rawValue: Data) {
        try? self.init(rawValue)
    }
}

/// Extends arrays of ``Part`` with writing them as multipart content.
extension [Part] {
    /// The parts written one after another, each after a `--` boundary line, ending with the closing `--` line.
    ///
    /// - Parameter boundary: The boundary that separates the parts.
    /// - Throws: `MIMEError.dataNotFound` if the array is empty.
    func data(using boundary: Boundary) throws -> Data {
        guard !isEmpty else {
            throw MIMEError.dataNotFound
        }
        var data: Data = Data()
        data.append(.crlf)
        for part in self {
            data.append("--\(boundary)".data(using: .ascii)!)
            data.append(.crlf)
            data.append(part.rawValue)
        }
        data.append("--\(boundary)--".data(using: .ascii)!)
        data.append(.crlf)
        return data
    }
}

/// Extends `Data` with the line ending used in MIME data.
extension Data {
    /// A carriage return and line feed as bytes.
    static let crlf: Self = String.crlf.data(using: .ascii)!
}
