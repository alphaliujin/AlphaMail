// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@_exported import Autoconfiguration
@_exported import EmailAddress
@_exported import IMAP
@_exported import JMAP
@_exported import MIME
import POP3
@_exported import SMTP
import Foundation
import Synchronization

/// Represents a user email account, including configuration, identities, servers, and authorization information.
///
/// The `Account` struct encapsulates the configuration and state for an email account, supporting various authentication and email protocols.
public struct Account: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var deletePolicy: DeletePolicy
    public var identities: [EmailAddress]
    public var servers: [Server]
    public var avatarColor: String
    /// Whether the incoming password is written to the keychain. Missing means `true`, so older saved accounts keep working.
    public var savesIncomingPassword: Bool?
    /// Plain-text signature appended to messages sent from this account.
    public var signature: String?
    public var autoconfigured: Source?

    /// The incoming server used by the account, preferring JMAP and falling back to IMAP, then POP3.
    public var incomingServer: Server? { server(.jmap) ?? server(.imap) ?? server(.pop3) ?? nil }
    /// The outgoing server used by the account, preferring JMAP and falling back to SMTP.
    public var outgoingServer: Server? { server(.jmap) ?? server(.smtp) ?? nil }
    /// The primary email address identity of the account.
    public var emailAddress: EmailAddress? { identities.first }
    /// The date when the authentication credentials were last changed.
    public private(set) var authChanged: Date?

    /// The OAuth2 configuration associated with the account's email address.
    ///
    /// - Throws: `AccountError.emailAddressNotFound` if the email address is not set.
    /// - Returns: An `OAuth2.Configuration` object for the account's email address.
    public var authConfig: OAuth2.Configuration? {
        get async throws {
            guard let emailAddress else {
                throw AccountError.emailAddressNotFound
            }
            return try await OAuth2.configuration(emailAddress.value)
        }
    }

    /// The authentication type used for all servers associated with the account.
    ///
    /// Setting this value updates the authentication type on all servers and updates the `authChanged` date.
    public var authenticationType: AuthenticationType {
        set {
            servers = servers.map { server in
                var server: Server = server
                server.authenticationType = newValue
                return server
            }
            authChanged = .now
        }
        get { servers.first?.authenticationType ?? .none }
    }

    /// Store account credentials locally in the [Apple keychain.](https://developer.apple.com/documentation/security/storing-keys-in-the-keychain)
    ///
    /// - Note: Setting this property stores or deletes the credentials in the system keychain.
    public var authorization: Authorization {
        set {
            guard let user: String = emailAddress?.value, !user.isEmpty else { return }
            URLCredentialStorage.shared.deleteAuthorization(for: user)
            authChanged = .now
            guard !newValue.password.isEmpty else { return }
            URLCredentialStorage.shared.set(authorization: Authorization(user: user, password: newValue.password), persistence: .permanent)
            authChanged = .now
        }
        get {
            guard let user: String = emailAddress?.value, !user.isEmpty,
                let authorization: Authorization = URLCredentialStorage.shared.authorization(for: user)
            else {
                return .none
            }
            return Authorization(user: user, password: authorization.password)
        }
    }

    /// Deletes the stored authorization credentials for the account's email address from the keychain.
    public func deleteAuthorization() {
        guard let user: String = emailAddress?.value, !user.isEmpty else { return }
        URLCredentialStorage.shared.deleteAuthorization(for: user)
        URLCredentialStorage.shared.deleteAuthorization(for: "incoming:\(user)")
        URLCredentialStorage.shared.deleteAuthorization(for: "outgoing:\(user)")
        Self.clearIncomingPasswordCache(for: id)
    }

    /// The email protocol used by the account, preferring JMAP, then IMAP, then POP3.
    public var emailProtocol: EmailProtocol {
        let serverProtocols: Set<ServerProtocol> = Set(servers.map(\.serverProtocol))
        if serverProtocols.contains(.jmap) {
            return .jmap
        }
        if serverProtocols.contains(.imap) {
            return .imap
        }
        if serverProtocols.contains(.pop3) {
            return .pop3
        }
        return .imap
    }

    /// Returns the first server matching the specified protocol.
    ///
    /// - Parameter serverProtocol: The protocol of the server to find.
    /// - Returns: A `Server` instance matching the protocol or `nil` if none found.
    public func server(_ serverProtocol: ServerProtocol) -> Server? {
        servers.filter { $0.serverProtocol == serverProtocol }.first
    }

    /// Initialize an `Account` using an email address string.
    ///
    /// - Parameter emailAddress: The email address string.
    public init(_ emailAddress: String) {
        self.init(EmailAddress(emailAddress))
    }

    /// Initialize an `Account` using an `EmailAddress`.
    ///
    /// - Parameter emailAddress: The email address.
    public init(_ emailAddress: EmailAddress) {
        self.init(
            name: emailAddress.value,
            identities: [
                emailAddress
            ]
        )
    }

    /// Configure an `Account` using memberwise initializer.
    ///
    /// - Parameters:
    ///   - id: The unique identifier for the account. Defaults to a new UUID.
    ///   - name: The display name of the account.
    ///   - deletePolicy: The deletion policy for the account. Defaults to `.never`.
    ///   - identities: The list of email identities associated with the account.
    ///   - servers: The list of email servers associated with the account.
    ///   - avatar: The avatar color or identifier for the account.
    public init(
        id: UUID = UUID(),
        name: String = "",
        deletePolicy: DeletePolicy = .never,
        identities: [EmailAddress] = [],
        servers: [Server] = [],
        avatar: String = "user-blue",
    ) {
        self.name = name
        self.deletePolicy = deletePolicy
        self.identities = identities
        self.servers = servers
        self.id = id
        self.avatarColor = avatar
    }
}

/// Adds the `EmailProtocol` enum, representing supported email protocols.
extension Account {
    /// Defines supported email protocols for an account.
    public enum EmailProtocol: String, CaseIterable, CustomStringConvertible, Identifiable, Sendable {
        case imap = "IMAP"
        case jmap = "JMAP"
        case pop3 = "POP3"

        // MARK: CustomStringConvertible
        public var description: String { rawValue }

        // MARK: Identifiable
        public var id: String { rawValue }
    }
}

/// Adds autoconfiguration support to create accounts from email addresses.
extension Account {
    /// Autoconfigure a new account from an email address `String`.
    ///
    /// - Parameter emailAddress: The email address string to autoconfigure.
    /// - Throws: An error if autoconfiguration fails.
    /// - Returns: A configured `Account` instance.
    public static func autoconfigured(_ emailAddress: String) async throws -> Self {
        try await autoconfigured(EmailAddress(emailAddress))
    }

    /// Autoconfigure a new account from an `EmailAddress`.
    ///
    /// - Parameter emailAddress: The email address to autoconfigure.
    /// - Throws: An error if autoconfiguration fails.
    /// - Returns: A configured `Account` instance.
    public static func autoconfigured(_ emailAddress: EmailAddress) async throws -> Self {
        try await Self(emailAddress).autoconfigured()
    }

    /// Autoconfigure a new account using its ``EmailAddress``.
    ///
    /// - Throws: An error if autoconfiguration fails or email address is not found.
    /// - Returns: A configured `Account` instance.
    public func autoconfigured() async throws -> Self {
        do {
            guard let emailAddress else {
                throw AccountError.emailAddressNotFound
            }
            let autoconfig: (ClientConfig, Source) = try await URLSession.shared.autoconfig(emailAddress.value)
            var account: Self = Self(
                id: id,
                name: emailAddress.value,
                identities: [
                    emailAddress
                ],
                servers: (autoconfig.0.emailProvider?.servers ?? []).compactMap { Server($0) }
            )
            account.autoconfigured = autoconfig.1  // Source
            return account
        } catch {
            throw AccountError.autoconfig(error)
        }
    }
}

/// Adds support for configuring accounts specifically for JMAP and Fastmail.
extension Account {
    /// Configure a new account to use JMAP if email address uses Fastmail.
    ///
    /// - Parameter emailAddress: The email address string to configure.
    /// - Throws: An error if configuration fails or email address is not supported.
    /// - Returns: A configured `Account` instance for JMAP.
    public static func jmapConfigured(_ emailAddress: String) async throws -> Self {
        try await jmapConfigured(EmailAddress(emailAddress))
    }

    /// Configure a new account to use JMAP if `EmailAddress` uses Fastmail.
    ///
    /// - Parameter emailAddress: The email address to configure.
    /// - Throws: An error if configuration fails or email address is not supported.
    /// - Returns: A configured `Account` instance for JMAP.
    public static func jmapConfigured(_ emailAddress: EmailAddress) async throws -> Self {
        try await Self(emailAddress).jmapConfigured()
    }

    /// Recoonfigure an account to use JMAP if ``EmailAddress`` uses Fastmail.
    ///
    /// - Throws: An error if email address is not found or not supported.
    /// - Returns: A reconfigured `Account` instance using JMAP.
    public func jmapConfigured() async throws -> Self {
        guard let emailAddress else {
            throw AccountError.emailAddressNotFound
        }
        guard try await emailAddress.isFastmail else {
            throw AccountError.emailAddressNotSupported  // Early JMAP support is exclusive to Fastmail
        }
        return Account(
            id: id,
            name: name,
            identities: [
                emailAddress
            ],
            servers: [
                Server(
                    .jmap,
                    connectionSecurity: .tls,
                    authenticationType: .password,
                    username: emailAddress.value,
                    hostname: "api.fastmail.com"
                )
            ]
        )
    }
}

/// Adds properties for accessing IMAP and JMAP clients associated with the account.
extension Account {
    /// The IMAP client associated with the account.
    ///
    /// - Throws: An error if the server protocol mismatches or connection/login fails.
    /// - Returns: An `IMAPClient` instance connected and logged in.
    var imapClient: IMAPClient {
        get async throws {
            if let client: IMAPClient = Self.clients[id] as? IMAPClient {
                // IMAP Client already exists for account ID; reconnect and return
                if !client.isConnected {
                    try await client.connect()
                    try await client.authenticate()
                }
                return client
            } else {
                // No client exists for account ID; make a new one, connect and return
                guard let incomingServer else {
                    throw IMAPError.serverProtocolMismatch
                }
                let client: IMAPClient = IMAPClient(try IMAP.Server(incomingServer, authorization: incomingAuthorization))
                try await client.connect()
                try await client.authenticate()
                Self.clients[id] = client  // Donate to shared pool
                return client
            }
        }
    }

    /// Create and connect a new IMAP client for the account.
    ///
    /// The client is not added to the shared pool: whoever calls this owns the connection, so a sync's mailbox
    /// selection never interleaves with the UI's on the account's pooled client.
    ///
    /// - Throws: An error if the account has no incoming server, the server is not IMAP, or connecting or signing in
    ///   fails.
    /// - Returns: A connected and authenticated `IMAPClient`.
    public func makeIMAPClient() async throws -> IMAPClient {
        guard let incomingServer else {
            throw IMAPError.serverProtocolMismatch
        }
        let client: IMAPClient = IMAPClient(try IMAP.Server(incomingServer, authorization: incomingAuthorization))
        try await client.connect()
        try await client.authenticate()
        return client
    }

    /// The JMAP client associated with the account.
    ///
    /// - Throws: An error if the server protocol mismatches or session is not found.
    /// - Returns: A `JMAPClient` instance with an active session.
    var jmapClient: JMAPClient {
        get async throws {
            if let client: JMAPClient = Self.clients[id] as? JMAPClient, client.session != nil {
                // JMAP Client already exists for account ID; return
                return client
            } else {
                // No client exists for account ID; start a new session and return
                guard let server: Server = servers.first else {
                    throw JMAPError.serverProtocolMismatch
                }
                let client: JMAPClient = try await .session(try JMAP.Server(server, authorization: authorization))
                guard client.session != nil else {
                    throw JMAPError.sessionNotFound
                }
                return client
            }
        }
    }

    /// The POP3 client associated with the account.
    ///
    /// - Throws: An error if the server protocol mismatches, connecting fails or signing in fails.
    /// - Returns: A connected and authenticated `POP3Client`.
    var pop3Client: POP3Client {
        get async throws {
            if let client: POP3Client = Self.clients[id] as? POP3Client {
                if !client.isConnected {
                    try await client.connect()
                    try await client.authenticate()
                }
                return client
            } else {
                guard let incomingServer else {
                    throw POP3Error.notConnected
                }
                let client: POP3Client = POP3Client(try POP3.Server(incomingServer, authorization: incomingAuthorization))
                try await client.connect()
                try await client.authenticate()
                Self.clients[id] = client
                return client
            }
        }
    }

    /// Create and connect a new POP3 client for the account.
    ///
    /// The client is not added to the shared pool: whoever calls this owns the connection, so a sync's commands never
    /// interleave with the UI's on the account's pooled client.
    ///
    /// - Throws: An error if the account has no incoming server, the server is not POP3, or connecting or signing in
    ///   fails.
    /// - Returns: A connected and authenticated `POP3Client`.
    public func makePOP3Client() async throws -> POP3Client {
        guard let incomingServer else {
            throw POP3Error.notConnected
        }
        let client: POP3Client = POP3Client(try POP3.Server(incomingServer, authorization: incomingAuthorization))
        try await client.connect()
        try await client.authenticate()
        return client
    }

    /// Close and remove the account's pooled client, if it has one.
    static func closePooledClient(for id: UUID) {
        if let client: IMAPClient = Self.clients[id] as? IMAPClient {
            try? client.disconnect()
        }
        if let client: POP3Client = Self.clients[id] as? POP3Client {
            client.disconnect()
        }
        Self.clients[id] = nil
    }

    // Share existing IMAP, JMAP and POP3 clients associated with account
    nonisolated(unsafe) private static var clients: [UUID: Any] = [:]
}

/// Adds functions for accessing emails and email details from the account.
extension Account {
    /// Fetches emails in the specified mailbox.
    ///
    /// Each returned email records the mailbox's name and UIDVALIDITY, so ``email(_:)`` can open the same mailbox later
    /// and tell whether its UIDs still mean the same messages. Returns no emails without fetching when the server
    /// reports the mailbox is empty.
    ///
    /// - Parameter mailbox: The mailbox to fetch emails from. Defaults to the INBOX.
    /// - Throws: An error if fetching fails or protocol is not supported.
    /// - Returns: An array of `Email` objects in the mailbox.
    public func emails(in mailbox: Mailbox = Mailbox("INBOX", role: .inbox)) async throws -> [Email] {
        switch emailProtocol {
        case .imap:
            let client: IMAPClient = try await imapClient
            return try await client.withSelectedMailbox(IMAP.Mailbox.Name(mailbox.name)) { status in
                guard status.messageCount != 0 else {
                    return []  // Fetching `1:*` from an empty mailbox is an error on some servers
                }
                let messages: MessageSet = try await client.fetch()
                return messages.keys.sorted().reversed().map {
                    Email(messages[$0]!, mailboxName: mailbox.name, uidValidity: status.uidValidity)
                }
            }
        case .jmap:
            throw AccountError.emailAddressNotSupported
        case .pop3:
            let client: POP3Client = try await pop3Client
            let entries: [(index: Int, size: Int)] = try await client.list()
            let identifiers: [Int: String] = try await client.uidl()
            await localStore.recordSeen(Array(identifiers.values))
            var emails: [(email: Email, index: Int)] = []
            // POP3 has no server-side paging; load only the newest messages.
            for entry in entries.sorted(by: { $0.index > $1.index }).prefix(50) {
                guard let uid: String = identifiers[entry.index] else { continue }
                let headers: String = try await client.top(entry.index, lines: 0)
                if var email: Email = Email(rawMessage: Data(headers.utf8), uid: uid) {
                    let local: (read: Bool, flagged: Bool) = await localStore.flags(for: uid)
                    if local.read {
                        email.flags.insert(.seen)
                    }
                    if local.flagged {
                        email.flags.insert(.flagged)
                    }
                    emails.append((email, entry.index))
                }
            }
            let deletedUIDLs: Set<String> = await performPOP3Retention(identifiers: identifiers)
            emails.removeAll { deletedUIDLs.contains($0.email.id) }
            return emails.map(\.email)
        }
    }

    /// Apply the account's delete policy to the mail kept on the POP3 server.
    ///
    /// - Throws: An error if the server's message list can't be read.
    /// - Returns: The UIDLs of the messages deleted from the server.
    @discardableResult
    public func performPOP3Retention() async throws -> Set<String> {
        guard emailProtocol == .pop3 else {
            return []
        }
        let client: POP3Client = try await pop3Client
        let identifiers: [Int: String] = try await client.uidl()
        return await performPOP3Retention(identifiers: identifiers)
    }

    /// Delete the messages that outlived the delete policy, recording which messages the server currently holds.
    ///
    /// A failed delete keeps the first-seen dates, so a later pass retries.
    private func performPOP3Retention(identifiers: [Int: String]) async -> Set<String> {
        await localStore.recordSeen(Array(identifiers.values))
        let expiredIndexes: [Int] = POP3Retention.expiredIndexes(
            seen: await localStore.seenDates(),
            policy: deletePolicy,
            identifiers: identifiers,
            now: .now
        )
        guard !expiredIndexes.isEmpty else {
            return []
        }
        let expiredUIDLs: Set<String> = Set(expiredIndexes.compactMap { identifiers[$0] })
        do {
            let client: POP3Client = try await pop3Client
            try await POP3DeleteSequence.run(client, indexes: expiredIndexes)
            await localStore.removeSeen(expiredUIDLs)
            return expiredUIDLs
        } catch {
            // The messages stay on the server; their first-seen dates are kept so the next attempt retries.
            return []
        }
    }

    /// Search a mailbox, newest first.
    ///
    /// A mailbox with a synced local store is searched in the local full-text index, so it works offline. IMAP accounts
    /// whose mailbox has no local data search on the server and fetch the matching headers. POP3 accounts and local
    /// mail folders match the messages they already load. An empty query returns no results without connecting.
    ///
    /// - Parameters:
    ///   - query: The text to look for in the subject, addresses or body.
    ///   - mailbox: The mailbox to search.
    /// - Throws: An error if selecting the mailbox or searching fails.
    /// - Returns: The matching emails.
    public func search(_ query: String, in mailbox: Mailbox) async throws -> [Email] {
        let trimmed: String = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if let store: MailStore = try? mailStore, (try? await store.mailbox(named: mailbox.name)) != nil {
            return try await searchLocal(trimmed, in: mailbox)
        }
        switch emailProtocol {
        case .imap:
            let client: IMAPClient = try await imapClient
            return try await client.withSelectedMailbox(IMAP.Mailbox.Name(mailbox.name)) { status in
                let uids: [UID] = try await client.search(text: trimmed)
                guard let identifiers: IMAP.UIDSet = IMAP.UIDSet(uids) else { return [] }
                let messages: MessageSet = try await client.fetch(uid: identifiers)
                return messages.keys.sorted().reversed().map {
                    Email(messages[$0]!, mailboxName: mailbox.name, uidValidity: status.uidValidity)
                }
            }
        case .jmap:
            throw AccountError.emailAddressNotSupported
        case .pop3:
            return try await emails(inMailbox: mailbox).filter { $0.matches(trimmed) }
        }
    }

    /// Search the mail cached in the local store of one mailbox, newest first.
    ///
    /// Callers fall back to the server search when the account has no local store or the mailbox has not been synced.
    ///
    /// - Parameters:
    ///   - query: The text to look for in the subject or body.
    ///   - mailbox: The mailbox to search.
    /// - Throws: An error if the local store cannot be opened or searched.
    /// - Returns: The matching emails.
    public func searchLocal(_ query: String, in mailbox: Mailbox) async throws -> [Email] {
        try await mailStore.search(query, in: mailbox)
    }

    /// Fetches a single email by its identifier.
    ///
    /// UIDs are only unique within a mailbox, so this opens the email's `mailboxName` before fetching. An email
    /// without one is fetched from whichever mailbox the account's IMAP client last selected.
    ///
    /// The cached copy in the local store is returned first, whether it is the complete message or only its body.
    /// The email's UIDVALIDITY must still match the mailbox's stored one, or the cached content may belong to a
    /// different message. A miss falls back to the server and caches what it fetches.
    ///
    /// The mailbox is opened read-only (`EXAMINE`), since reading needs no write access. If its UIDVALIDITY no longer
    /// matches the email's, the email's UID may now name another message, so this throws instead of fetching (see
    /// `UIDValidity`). thunderbird-android also downloads a message read-only, and drops a folder's stored messages
    /// when its UIDVALIDITY changes.
    ///
    /// - Parameter email: The email identifier to fetch.
    /// - Throws: An error if fetching fails, UID is not available, the mailbox's UIDVALIDITY changed, or protocol is
    ///   unsupported.
    /// - Returns: The fetched `Email` object.
    public func email(_ email: Email) async throws -> Email {
        if Self.localMailboxKind(for: email.mailboxName) == nil, let cached: Email = await cachedEmail(for: email) {
            return cached
        }
        switch emailProtocol {
        case .imap:
            guard let uid: UID = email.uid else {
                throw IMAPError.capabilityNotSupported("UID")
            }
            let client: IMAPClient = try await imapClient
            let message: Message
            if let mailboxName: String = email.mailboxName {
                message = try await client.withSelectedMailbox(IMAP.Mailbox.Name(mailboxName), examine: true) { status in
                    if let expected: UIDValidity = email.uidValidity, let actual: UIDValidity = status.uidValidity, actual != expected {
                        throw IMAPError.unexpectedResponse("UIDVALIDITY of \(mailboxName) changed")
                    }
                    return try await client.fetch(uid: uid)
                }
            } else {
                message = try await client.fetch(uid: uid)
            }
            let fetched: Email = Email(message, mailboxName: email.mailboxName, uidValidity: email.uidValidity)
            await cache(message, for: fetched)
            return fetched
        case .jmap:
            throw AccountError.emailAddressNotSupported
        case .pop3:
            if let kind: LocalMailboxKind = Self.localMailboxKind(for: email.mailboxName) {
                let data: Data = try await localStore.message(email.id, kind: kind)
                guard
                    var fetched: Email = Email(
                        rawMessage: data,
                        uid: email.id,
                        mailboxName: email.mailboxName ?? "local:\(kind.rawValue)"
                    )
                else {
                    throw POP3Error.invalidResponse("Local message \(email.id) not decoded")
                }
                if kind == .sent {
                    fetched.flags.insert(.seen)
                }
                let local: (read: Bool, flagged: Bool) = await localStore.flags(for: email.id)
                if local.read {
                    fetched.flags.insert(.seen)
                }
                if local.flagged {
                    fetched.flags.insert(.flagged)
                }
                return fetched
            }
            let client: POP3Client = try await pop3Client
            let identifiers: [Int: String] = try await client.uidl()
            guard let index: Int = identifiers.first(where: { $0.value == email.id })?.key else {
                throw POP3Error.invalidResponse("UIDL \(email.id) not found")
            }
            let rawMessage: Data = Data(try await client.retrieve(index).utf8)
            guard var fetched: Email = Email(rawMessage: rawMessage, uid: email.id) else {
                throw POP3Error.invalidResponse("Message \(email.id) not decoded")
            }
            let local: (read: Bool, flagged: Bool) = await localStore.flags(for: email.id)
            if local.read {
                fetched.flags.insert(.seen)
            }
            if local.flagged {
                fetched.flags.insert(.flagged)
            }
            await cache(rawMessage, uidl: email.id, parsed: fetched)
            return fetched
        }
    }

    /// The locally stored copy of an email, when its content is cached and its UIDVALIDITY still matches.
    private func cachedEmail(for email: Email) async -> Email? {
        guard let store: MailStore = try? mailStore else {
            return nil
        }
        if let mailboxName: String = email.mailboxName,
            let expected: UIDValidity = email.uidValidity,
            let stored: UIDValidity = try? await store.mailbox(named: mailboxName)?.uidValidity,
            stored != expected
        {
            return nil
        }
        guard let state: ContentState = try? await store.contentState(for: email), state != .metadata,
            let cached: Email = try? await store.emailContent(for: email)
        else {
            return nil
        }
        try? await store.markAccessed(ContentKey.forEmail(email))
        return cached
    }

    /// Save a fetched IMAP message, full raw form, and index its body for local search.
    private func cache(_ message: Message, for email: Email) async {
        guard let rawMessage: Data = message.sections[.complete], let store: MailStore = try? mailStore else {
            return
        }
        await cache(rawMessage, for: email, in: store)
    }

    /// Save a fetched POP3 message and index its body for local search.
    ///
    /// The message is keyed by the local UID the sync's UIDL mapping assigned. Without a mapping there is no stable
    /// key for it, so caching is skipped rather than inventing one.
    private func cache(_ rawMessage: Data, uidl: String, parsed: Email) async {
        guard let store: MailStore = try? mailStore else {
            return
        }
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        guard let mapping: [String: UID] = try? await store.pop3Mapping(in: inbox), let uid: UID = mapping[uidl] else {
            return
        }
        let email: Email = Email(
            messageID: parsed.messageID,
            subject: parsed.subject,
            uid: uid,
            mailboxName: inbox.name,
            id: uidl
        )
        await cache(rawMessage, for: email, in: store)
    }

    private func cache(_ rawMessage: Data, for email: Email, in store: MailStore) async {
        guard (try? await store.saveRawMessage(rawMessage, for: email)) != nil else {
            return
        }
        let parsed: Email? = Email(rawMessage: rawMessage, uid: email.id, mailboxName: email.mailboxName ?? "INBOX")
        try? await store.indexBody(
            subject: parsed?.subject ?? email.subject,
            text: MailSync.indexedText(text: parsed?.body?.text, html: parsed?.body?.html(.none)),
            for: ContentKey.forEmail(email)
        )
    }
}

/// Extends `Account` with mailbox operations on the account's incoming server, for IMAP and JMAP alike.
///
/// These run off the main actor with the account's shared client, and take and return only `Sendable` values, so
/// main-actor code such as `MailboxManager` can call them without handing a client across actors.
extension Account {
    /// Fetch every mailbox on the account's incoming server.
    ///
    /// A POP3 account's folders are known without a connection, so its INBOX and local Sent and Drafts folders are
    /// returned without contacting the server or asking for a password.
    ///
    /// - Parameter previous: Mailboxes from an earlier fetch. An IMAP mailbox with the same name keeps its `id`,
    ///   because IMAP has no stable mailbox identifiers of its own.
    /// - Throws: An error if connecting, signing in or listing fails.
    /// - Returns: The mailboxes, in the order the server listed them.
    public func mailboxes(previous: [Mailbox] = []) async throws -> [Mailbox] {
        switch emailProtocol {
        case .imap:
            let client: IMAPClient = try await imapClient
            let listed: [(IMAP.Mailbox, IMAP.Mailbox.Status?)] = try await client.list()
            let ids: [String: String] = Dictionary(previous.map { ($0.name, $0.id) }, uniquingKeysWith: { first, _ in first })
            return listed.map { Mailbox($0, id: ids[$0.0.path.name.description]) }  // Transfer ids from previous list
        case .jmap:
            let client: JMAPClient = try await jmapClient
            return try await client.mailboxes().map { Mailbox($0) }
        case .pop3:
            return [Mailbox("INBOX", role: .inbox, id: "INBOX")] + Self.localMailboxes()
        }
    }

    /// The local sent and drafts folders every POP3 account has besides its inbox.
    static func localMailboxes() -> [Mailbox] {
        [
            Mailbox(NSLocalizedString("local_sent_mailbox", comment: ""), role: .sent, id: "local:sent"),
            Mailbox(NSLocalizedString("local_drafts_mailbox", comment: ""), role: .drafts, id: "local:drafts")
        ]
    }

    static func localMailboxKind(for mailboxID: String?) -> LocalMailboxKind? {
        switch mailboxID {
        case "local:sent":
            .sent
        case "local:drafts":
            .drafts
        default:
            nil
        }
    }

    /// Fetch the emails in a mailbox, newest first.
    ///
    /// - Parameter mailbox: The mailbox to fetch from.
    /// - Throws: An error if connecting, selecting the mailbox or fetching fails.
    /// - Returns: The mailbox's emails.
    public func emails(inMailbox mailbox: Mailbox) async throws -> [Email] {
        switch emailProtocol {
        case .imap:
            return try await emails(in: mailbox)
        case .jmap:
            let client: JMAPClient = try await jmapClient
            return try await client.emails(in: JMAP.Mailbox(name: mailbox.name, id: mailbox.id)).map { Email($0) }
        case .pop3:
            if let kind: LocalMailboxKind = Self.localMailboxKind(for: mailbox.id) {
                return try await localEmails(kind: kind)
            }
            return try await emails(in: mailbox)
        }
    }

    private func localEmails(kind: LocalMailboxKind) async throws -> [Email] {
        var emails: [Email] = []
        for message in try await localStore.messages(kind) {
            let data: Data = try await localStore.message(message.id, kind: kind)
            guard var email: Email = Email(rawMessage: data, uid: message.id, mailboxName: "local:\(kind.rawValue)") else {
                continue
            }
            if kind == .sent {
                email.flags.insert(.seen)
            }
            let local: (read: Bool, flagged: Bool) = await localStore.flags(for: message.id)
            if local.read {
                email.flags.insert(.seen)
            }
            if local.flagged {
                email.flags.insert(.flagged)
            }
            emails.append(email)
        }
        return emails
    }

    /// Create a mailbox with the given name.
    ///
    /// - Parameter name: The full name of the new mailbox.
    /// - Throws: An error if the server refuses or the request fails.
    public func createMailbox(_ name: String) async throws {
        switch emailProtocol {
        case .imap:
            try await imapClient.create(mailbox: IMAP.Mailbox.Name(name))
        case .jmap:
            try await jmapClient.create(mailbox: JMAP.Mailbox(name: name))
        case .pop3:
            throw POP3Error.unsupported("mailbox management")
        }
    }

    /// Rename a mailbox.
    ///
    /// - Parameters:
    ///   - mailbox: The mailbox to rename.
    ///   - name: Its new full name.
    /// - Throws: An error if the server refuses or the request fails.
    public func rename(_ mailbox: Mailbox, to name: String) async throws {
        switch emailProtocol {
        case .imap:
            try await imapClient.rename(mailbox: IMAP.Mailbox.Name(mailbox.name), to: IMAP.Mailbox.Name(name))
        case .jmap:
            try await jmapClient.update(mailbox: JMAP.Mailbox(name: name, isSubscribed: mailbox.isSubscribed, id: mailbox.id))
        case .pop3:
            throw POP3Error.unsupported("mailbox management")
        }
    }

    /// Delete a mailbox.
    ///
    /// - Parameter mailbox: The mailbox to delete.
    /// - Throws: An error if the server refuses or the request fails.
    public func delete(_ mailbox: Mailbox) async throws {
        switch emailProtocol {
        case .imap:
            try await imapClient.delete(mailbox: IMAP.Mailbox.Name(mailbox.name))
        case .jmap:
            try await jmapClient.destroy(mailbox: JMAP.Mailbox(name: mailbox.name, id: mailbox.id))
        case .pop3:
            throw POP3Error.unsupported("mailbox management")
        }
    }

    /// Subscribe to a mailbox, or unsubscribe from it.
    ///
    /// - Parameters:
    ///   - mailbox: The mailbox to change.
    ///   - isSubscribed: Whether the account should be subscribed to it.
    /// - Throws: An error if the server refuses or the request fails.
    public func setSubscribed(_ mailbox: Mailbox, _ isSubscribed: Bool) async throws {
        switch emailProtocol {
        case .imap:
            let client: IMAPClient = try await imapClient
            if isSubscribed {
                try await client.subscribe(mailbox: IMAP.Mailbox.Name(mailbox.name))
            } else {
                try await client.unsubscribe(mailbox: IMAP.Mailbox.Name(mailbox.name))
            }
        case .jmap:
            try await jmapClient.update(mailbox: JMAP.Mailbox(name: mailbox.name, isSubscribed: isSubscribed, id: mailbox.id))
        case .pop3:
            throw POP3Error.unsupported("mailbox management")
        }
    }
}

/// Extends `Account` with message actions on the account's incoming server.
extension Account {
    /// The first mailbox with the given role.
    ///
    /// - Parameters:
    ///   - role: The role to look for, such as `.trash` or `.archive`.
    ///   - mailboxes: The account's mailboxes, in server order.
    /// - Returns: The matching mailbox, or `nil` if the account has none.
    static func mailbox(for role: Mailbox.Role, in mailboxes: [Mailbox]) -> Mailbox? {
        mailboxes.first { $0.role == role }
    }

    /// The first mailbox with the given role on the account's incoming server.
    public func mailbox(for role: Mailbox.Role) async throws -> Mailbox? {
        Self.mailbox(for: role, in: try await mailboxes())
    }

    /// Mark a message read or unread.
    public func setRead(_ read: Bool, on email: Email) async throws {
        try await set([.seen], add: read, on: email)
    }

    /// Mark a message flagged or unflagged.
    public func setFlagged(_ flagged: Bool, on email: Email) async throws {
        try await set([.flagged], add: flagged, on: email)
    }

    /// Move a message to another mailbox.
    public func move(_ email: Email, to mailbox: Mailbox) async throws {
        switch emailProtocol {
        case .imap:
            guard let uid: UID = email.uid else {
                throw IMAPError.capabilityNotSupported("UID")
            }
            let client: IMAPClient = try await imapClient
            try await client.withSelectedMailbox(IMAP.Mailbox.Name(email.mailboxName ?? "INBOX")) { _ in
                try await client.move(uid: uid, to: IMAP.Mailbox.Name(mailbox.name))
            }
        case .jmap:
            throw AccountError.emailAddressNotSupported
        case .pop3:
            throw POP3Error.unsupported("move")
        }
    }

    /// Delete a message, moving it to the trash mailbox when the account has one.
    public func delete(_ email: Email) async throws {
        switch emailProtocol {
        case .imap:
            if let trash: Mailbox = try await mailbox(for: .trash), trash.name != email.mailboxName {
                try await move(email, to: trash)
            } else {
                guard let uid: UID = email.uid else {
                    throw IMAPError.capabilityNotSupported("UID")
                }
                let client: IMAPClient = try await imapClient
                try await client.withSelectedMailbox(IMAP.Mailbox.Name(email.mailboxName ?? "INBOX")) { _ in
                    try await client.store([.deleted], add: true, uid: uid)
                    try await client.expunge()
                }
            }
        case .jmap:
            throw AccountError.emailAddressNotSupported
        case .pop3:
            if let kind: LocalMailboxKind = Self.localMailboxKind(for: email.mailboxName) {
                try await localStore.delete(email.id, kind: kind)
                return
            }
            let client: POP3Client = try await pop3Client
            let identifiers: [Int: String] = try await client.uidl()
            guard let index: Int = identifiers.first(where: { $0.value == email.id })?.key else {
                throw POP3Error.invalidResponse("UIDL \(email.id) not found")
            }
            try await POP3DeleteSequence.run(client, index: index)
            try await localStore.setRead(false, uid: email.id)
            try await localStore.setFlagged(false, uid: email.id)
            await removeStoredPOP3Message(email)
        }
    }

    /// Archive a message, moving it to the archive mailbox.
    public func archive(_ email: Email) async throws {
        switch emailProtocol {
        case .imap:
            guard let archive: Mailbox = try await mailbox(for: .archive) else {
                throw IMAPError.capabilityNotSupported("ARCHIVE")
            }
            try await move(email, to: archive)
        case .jmap:
            throw AccountError.emailAddressNotSupported
        case .pop3:
            throw POP3Error.unsupported("archive")
        }
    }

    /// Save a copy of a sent message in the Sent mailbox, or in the local store when there is no usable Sent folder.
    public func saveSentCopy(_ rawMessage: Data, metadata: LocalMessageMetadata) async throws {
        if emailProtocol == .imap,
            let sent: Mailbox = try? await mailbox(for: .sent, creating: "Sent")
        {
            do {
                let client: IMAPClient = try await imapClient
                try await client.append(rawMessage, to: IMAP.Mailbox.Name(sent.name), flags: [.seen])
                return
            } catch {
                // Keep the copy locally rather than lose it
            }
        }
        _ = try await localStore.save(
            rawMessage,
            kind: .sent,
            subject: metadata.subject,
            recipients: metadata.recipients,
            date: metadata.date
        )
    }

    /// Save a draft in the Drafts mailbox, or in the local store when there is no usable Drafts folder.
    ///
    /// - Parameters:
    ///   - rawMessage: The message to save.
    ///   - metadata: The details shown in the local drafts list.
    ///   - replacing: A draft to remove after the new one is saved.
    /// - Returns: The new draft's UID, when known.
    public func saveDraft(_ rawMessage: Data, metadata: LocalMessageMetadata, replacing: UID? = nil) async throws -> UID? {
        if emailProtocol == .imap,
            let drafts: Mailbox = try? await mailbox(for: .drafts, creating: "Drafts")
        {
            do {
                let client: IMAPClient = try await imapClient
                try await client.withSelectedMailbox(IMAP.Mailbox.Name(drafts.name)) { _ in
                    if let replacing {
                        try await client.store([.deleted], add: true, uid: replacing)
                        try await client.expunge()
                    }
                    try await client.append(rawMessage, to: IMAP.Mailbox.Name(drafts.name), flags: [.draft])
                }
                return nil  // APPEND doesn't report the new UID here
            } catch {
                // Keep the draft locally rather than lose it
            }
        }
        _ = try await localStore.save(
            rawMessage,
            kind: .drafts,
            subject: metadata.subject,
            recipients: metadata.recipients,
            date: metadata.date
        )
        return nil
    }

    /// Permanently remove a draft from the Drafts mailbox.
    public func deleteDraft(_ email: Email) async throws {
        switch emailProtocol {
        case .imap:
            guard let uid: UID = email.uid else {
                throw IMAPError.capabilityNotSupported("UID")
            }
            let client: IMAPClient = try await imapClient
            try await client.withSelectedMailbox(IMAP.Mailbox.Name(email.mailboxName ?? "Drafts")) { _ in
                try await client.store([.deleted], add: true, uid: uid)
                try await client.expunge()
            }
        case .jmap:
            throw AccountError.emailAddressNotSupported
        case .pop3:
            try await localStore.delete(email.id, kind: .drafts)
        }
    }

    /// The first mailbox with a role, creating a folder with the given name when there is none.
    private func mailbox(for role: Mailbox.Role, creating name: String) async throws -> Mailbox? {
        var listed: [Mailbox] = try await mailboxes()
        if let mailbox: Mailbox = Self.mailbox(for: role, in: listed) {
            return mailbox
        }
        if let mailbox: Mailbox = listed.first(where: { $0.name == name }) {
            return mailbox
        }
        try? await createMailbox(name)
        listed = try await mailboxes()
        return Self.mailbox(for: role, in: listed) ?? listed.first(where: { $0.name == name })
    }

    private func set(_ flags: [Flag], add: Bool, on email: Email) async throws {
        switch emailProtocol {
        case .imap:
            guard let uid: UID = email.uid else {
                throw IMAPError.capabilityNotSupported("UID")
            }
            let client: IMAPClient = try await imapClient
            try await client.withSelectedMailbox(IMAP.Mailbox.Name(email.mailboxName ?? "INBOX")) { _ in
                try await client.store(flags, add: add, uid: uid)
            }
        case .jmap:
            throw AccountError.emailAddressNotSupported
        case .pop3:
            if flags.contains(.seen) {
                try await localStore.setRead(add, uid: email.id)
            }
            if flags.contains(.flagged) {
                try await localStore.setFlagged(add, uid: email.id)
            }
            await updateStoredPOP3Flags(email, flags: flags, add: add)
        }
    }

    /// The synced store row a POP3 message maps to, when there is one.
    ///
    /// Lists served from the store carry the local UID; lists served from the server carry the UIDL only, so the
    /// UIDL mapping translates those.
    private func storedPOP3UID(for email: Email) async -> UID? {
        guard let store: MailStore = try? mailStore else {
            return nil
        }
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        if let uid: UID = email.uid {
            return uid
        }
        return (try? await store.pop3Mapping(in: inbox))?[email.id]
    }

    /// Mirror a POP3 flag change into the synced store, so the list shown from it reflects the change.
    private func updateStoredPOP3Flags(_ email: Email, flags: [Flag], add: Bool) async {
        guard let store: MailStore = try? mailStore, let uid: UID = await storedPOP3UID(for: email),
            var stored: Set<Flag> = try? await store.flags(in: Mailbox("INBOX", role: .inbox), uid: uid)
        else {
            return
        }
        if add {
            stored.formUnion(flags)
        } else {
            stored.subtract(flags)
        }
        try? await store.setFlags(stored, in: Mailbox("INBOX", role: .inbox), uid: uid)
    }

    /// Remove the synced store row of a deleted POP3 message, so it leaves the list without waiting for a sync.
    private func removeStoredPOP3Message(_ email: Email) async {
        guard let store: MailStore = try? mailStore, let uid: UID = await storedPOP3UID(for: email) else {
            return
        }
        let inbox: Mailbox = Mailbox("INBOX", role: .inbox)
        try? await store.deleteMessages(in: inbox, uids: [uid])
        try? await store.reclaimUnreferencedContent()
    }
}

/// Extends `Account` with the on-device store for local folders and POP3 message flags.
extension Account {
    /// The account's local store, shared by every caller for the account.
    public var localStore: LocalMailStore {
        Self.localStores.withLock { stores in
            if let store: LocalMailStore = stores[id] {
                return store
            }
            let store: LocalMailStore = LocalMailStore(accountID: id)
            stores[id] = store
            return store
        }
    }

    /// Replace the local store for an account. Used by tests to point the store at a temporary directory.
    static func setLocalStore(_ store: LocalMailStore, for id: UUID) {
        Self.localStores.withLock { $0[id] = store }
    }

    private static let localStores: Mutex<[UUID: LocalMailStore]> = Mutex([:])
}

/// Extends `Account` with the on-device cache for mailbox message lists.
extension Account {
    /// The account's mailbox cache, shared by every caller for the account.
    public var mailboxCache: MailboxCache {
        Self.mailboxCaches.withLock { caches in
            if let cache: MailboxCache = caches[id] {
                return cache
            }
            let cache: MailboxCache = MailboxCache(accountID: id)
            caches[id] = cache
            return cache
        }
    }

    /// Replace the mailbox cache for an account. Used by tests to point the cache at a temporary directory.
    static func setMailboxCache(_ cache: MailboxCache, for id: UUID) {
        Self.mailboxCaches.withLock { $0[id] = cache }
    }

    private static let mailboxCaches: Mutex<[UUID: MailboxCache]> = Mutex([:])
}

/// Extends `Account` with the on-device store of synced mail.
extension Account {
    /// The account's mail store, shared by every caller for the account.
    ///
    /// - Throws: An error if the store's database cannot be opened.
    /// - Returns: The account's local mail store.
    public var mailStore: MailStore {
        get throws {
            try Self.mailStores.withLock { stores in
                if let store: MailStore = stores[id] {
                    return store
                }
                let store: MailStore = try MailStore(accountID: id)
                stores[id] = store
                return store
            }
        }
    }

    /// Replace the mail store for an account. Used by tests to point the store at a temporary directory.
    static func setMailStore(_ store: MailStore, for id: UUID) {
        Self.mailStores.withLock { $0[id] = store }
    }

    private static let mailStores: Mutex<[UUID: MailStore]> = Mutex([:])
}

/// Extends `Account` with the location and cleanup of its on-device data.
extension Account {
    /// The directory holding the account's synced mail, cached message lists and local messages.
    var localDataDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AlphaMail", isDirectory: true)
            .appendingPathComponent("Accounts", isDirectory: true)
            .appendingPathComponent(id.uuidString, isDirectory: true)
    }

    /// Evict the account's cached local stores, releasing open files before its directory is removed.
    static func evictCachedStores(for id: UUID) {
        Self.mailStores.withLock { $0[id] = nil }
        Self.mailboxCaches.withLock { $0[id] = nil }
        Self.localStores.withLock { $0[id] = nil }
    }
}

/// Private extension providing DNS-based checks for fastmail domains.
private extension EmailAddress {
    /// Checks asynchronously whether the email address is a Fastmail address by querying MX records.
    ///
    /// - Throws: An error if DNS query fails.
    /// - Returns: `true` if the email address domain's MX records indicate Fastmail, otherwise `false`.
    var isFastmail: Bool {
        get async throws {
            let records: [MXRecord] = try await DNSResolver.queryMX(value)
            for record in records {
                guard record.host.hasSuffix("messagingengine.com") else { continue }
                return true
            }
            return false
        }
    }
}
