// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// A POP3 server to receive mail from, with the credentials to sign in.
public struct Server: CustomStringConvertible, Equatable, Sendable {
    /// How the connection is secured.
    public enum ConnectionSecurity: String, Codable, CaseIterable, CustomStringConvertible, Identifiable, Sendable {
        /// Encrypt from the start (POP3S), usually on port 995.
        case tls = "SSL/TLS"
        /// No encryption.
        case none

        // MARK: CustomStringConvertible
        public var description: String { rawValue }

        // MARK: Identifiable
        public var id: String { rawValue }
    }

    public let connectionSecurity: ConnectionSecurity
    public let hostname: String
    public let port: Int
    public let username: String
    public let password: String

    /// Make a server from its address and credentials.
    ///
    /// - Parameters:
    ///   - connectionSecurity: How to secure the connection. Defaults to TLS.
    ///   - hostname: The server's host name.
    ///   - port: The port to connect to. Defaults to 995.
    ///   - username: The user name to sign in with.
    ///   - password: The password to sign in with.
    public init(
        _ connectionSecurity: ConnectionSecurity = .tls,
        hostname: String,
        port: Int = 995,
        username: String = "",
        password: String = ""
    ) {
        self.connectionSecurity = connectionSecurity
        self.hostname = hostname
        self.port = port
        self.username = username
        self.password = password
    }

    // MARK: CustomStringConvertible
    public var description: String { "\(hostname):\(port)" }
}
