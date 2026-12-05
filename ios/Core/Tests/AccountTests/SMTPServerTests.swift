// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Account
import Testing

struct SMTPServerTests {
    // The Account layer used to reject `.tls` for SMTP, which made port 465 unusable (#638).
    @Test func smtpClient_acceptsImplicitTLS() throws {
        var account: Account = Account(
            identities: ["sender@example.com"],
            servers: [
                Server(
                    .smtp,
                    connectionSecurity: .tls,
                    authenticationType: .password,
                    username: "user",
                    hostname: "smtp.example.com",
                    port: 465
                )
            ]
        )
        account.authorization = .basic(user: "sender@example.com", password: "pass")
        _ = try account.smtpClient()
    }

    // The Account layer must carry the server's own security, port and username through to SMTP.
    @Test func smtpServer_preservesConnectionSecurityAndPort() throws {
        let server = Server(
            .smtp,
            connectionSecurity: .tls,
            authenticationType: .password,
            username: "user",
            hostname: "smtp.example.com",
            port: 465
        )

        let smtp: SMTP.Server = try SMTP.Server(server, authorization: .basic(user: "user", password: "pass"))

        #expect(smtp.connectionSecurity == .tls)
        #expect(smtp.port == 465)
        #expect(smtp.username == "user")
    }
}
