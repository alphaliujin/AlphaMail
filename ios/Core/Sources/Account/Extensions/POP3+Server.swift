// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import POP3

extension POP3.Server {
    /// Make a POP3 server from an account's incoming server and credentials.
    ///
    /// - Parameters:
    ///   - server: The account's incoming server. It must use POP3 and implicit TLS or no security.
    ///   - authorization: The credentials to sign in with.
    /// - Throws: `POP3Error.unsupported` for a non-POP3 server or STARTTLS, which POP3 support doesn't implement, or
    ///   `POP3Error.authenticationFailed` when the credentials aren't a basic password.
    init(_ server: Server, authorization: Authorization) throws {
        guard server.serverProtocol == .pop3 else {
            throw POP3Error.unsupported("\(server.serverProtocol) server")
        }
        let connectionSecurity: POP3.Server.ConnectionSecurity
        switch server.connectionSecurity {
        case .tls:
            connectionSecurity = .tls
        case .none:
            connectionSecurity = .none
        case .startTLS:
            throw POP3Error.unsupported("STARTTLS")
        }
        guard case .basic(_, let password) = authorization else {
            throw POP3Error.authenticationFailed("Basic authorization required")
        }
        self.init(
            connectionSecurity,
            hostname: server.hostname,
            port: server.port,
            username: server.username,
            password: password
        )
    }
}
