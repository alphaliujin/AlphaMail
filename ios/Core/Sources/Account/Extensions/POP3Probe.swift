// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import POP3

/// The result of signing in to a POP3 server.
public enum POP3ProbeOutcome: Sendable {
    /// The server accepted the connection and the credentials.
    case success
    /// The server answered but rejected the credentials.
    case authenticationFailed
    /// The server could not be reached.
    case unreachable
}

/// Probes POP3 servers for a usable port.
public enum POP3Probe {
    /// Checks that a POP3 server accepts a connection, without signing in.
    ///
    /// - Parameters:
    ///   - hostname: The server's host name.
    ///   - port: The port to try, such as 996 or 995.
    /// - Returns: Whether the server accepted the connection and sent a greeting.
    public static func canConnect(hostname: String, port: Int) async -> Bool {
        let client: POP3Client = POP3Client(
            POP3.Server(.tls, hostname: hostname, port: port),
            connectTimeout: .seconds(10),
            responseTimeout: .seconds(10)
        )
        do {
            try await client.connect()
        } catch {
            client.disconnect()
            return false
        }
        try? await client.quit()
        return true
    }

    /// Signs in to a POP3 server to check its port and credentials.
    ///
    /// - Parameters:
    ///   - hostname: The server's host name.
    ///   - port: The port to try, such as 996 or 995.
    ///   - username: The POP3 user name.
    ///   - password: The POP3 password.
    /// - Returns: Whether the connection, sign-in, or neither succeeded.
    public static func probe(hostname: String, port: Int, username: String, password: String) async -> POP3ProbeOutcome {
        let client: POP3Client = POP3Client(
            POP3.Server(.tls, hostname: hostname, port: port, username: username, password: password),
            connectTimeout: .seconds(15),
            responseTimeout: .seconds(20)
        )
        do {
            try await client.connect()
        } catch {
            client.disconnect()
            return .unreachable
        }
        do {
            try await client.authenticate()
        } catch {
            client.disconnect()
            return .authenticationFailed
        }
        try? await client.quit()
        return .success
    }
}
