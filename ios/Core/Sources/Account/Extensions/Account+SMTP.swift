// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import SMTP

extension Account {
    /// Make an SMTP client for this account's outgoing server.
    ///
    /// - Throws: `SMTPError.serverProtocolMismatch` when the account has no usable SMTP server, including an account
    ///   that signs in with OAuth2, which SMTP signing-in doesn't support yet.
    /// - Returns: A client that sends through the account's outgoing server with its saved credentials.
    public func smtpClient() throws -> SMTPClient {
        guard let outgoingServer else {
            throw SMTPError.serverProtocolMismatch
        }
        return SMTPClient(try SMTP.Server(outgoingServer, authorization: outgoingAuthorization))
    }
}
