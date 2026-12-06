// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

/// Errors from a POP3 session.
public enum POP3Error: Error, CustomStringConvertible, Sendable {
    case notConnected
    case invalidResponse(String)
    case commandFailed(String)
    case authenticationFailed(String)
    case timedOut(seconds: Int64)
    case unsupported(String)
    case messageTooLarge(Int)

    // MARK: CustomStringConvertible
    public var description: String {
        switch self {
        case .notConnected: "POP3 not connected"
        case .invalidResponse(let response): "POP3 invalid response: \(response)"
        case .commandFailed(let response): "POP3 command failed: \(response)"
        case .authenticationFailed(let response): "POP3 authentication failed: \(response)"
        case .timedOut(let seconds): "POP3 timed out after \(seconds) seconds"
        case .unsupported(let feature): "POP3 does not support \(feature)"
        case .messageTooLarge(let limit): "POP3 message is larger than \(limit) bytes"
        }
    }
}
