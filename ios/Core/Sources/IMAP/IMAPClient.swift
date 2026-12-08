// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import MIME
import NIO
import NIOIMAP
import NIOIMAPCore
import NIOSSL
import OSLog
import Synchronization

/// Configure `IMAPClient` with a single ``Server``.
public class IMAPClient {
    public let server: Server

    public private(set) var capabilities: Set<Capability> = []
    public var isConnected: Bool { channel != nil && channel!.isActive }
    public var isIdling: Bool { idleHandler != nil }

    public func isSupported(_ capability: Capability) throws {
        guard capabilities.contains(capability) else {
            throw IMAPError.capabilityNotSupported(capability)
        }
    }

    /// Bootstrap NIO channel, connect to the configured ``Server``.
    public func connect() async throws {
        logger?.info("Connecting to \(self.server)…")
        resetInactiveChannel()
        guard channel == nil else {
            logger?.error("\(IMAPError.alreadyConnected)")
            throw IMAPError.alreadyConnected
        }
        do {
            self.channel =
                try await ClientBootstrap
                .bootstrap(server: server, logger: logger, group: group)
                .connect(host: server.hostname, port: server.port)
                .get()
            logger?.info("Connected to \(self.server)")
            try await refreshCapabilities()
        } catch {
            logger?.error("\(error)")
            throw IMAPError(error)
        }
    }

    /// Disconnect NIO channel from configured ``Server``; reset to ready for new connection.
    public func disconnect() throws {
        guard let channel else {
            logger?.error("\(IMAPError.notConnected)")
            throw IMAPError.notConnected
        }
        channel.close(promise: nil)
        self.channel = nil
    }

    /// Authenticate with connected IMAP ``Server``. Provided ``Authentication`` overrides `Server` configuration authentication.
    ///
    /// - Throws: ``IMAPError/authenticationFailed(_:failure:)`` when the server rejects an `OAUTHBEARER` or `XOAUTH2`
    ///   token, typically because it has expired. The rejection arrives as soon as the server sends it; `failure`
    ///   carries the server's reason when it gave one.
    /// - Throws: ``IMAPError/authenticationCredentialNotFound`` when no ``Authentication`` is provided or configured.
    /// - Throws: ``IMAPError/capabilityNotSupported(_:)`` when the server doesn't advertise the OAuth mechanism.
    /// - Throws: ``IMAPError/commandFailed(_:)`` for every other failure, including a timeout.
    /// - Note: `PLAIN` credentials that `AUTHENTICATE` rejects are tried again with `LOGIN`, so a wrong password
    ///   surfaces as the `LOGIN` command failing and not as `authenticationFailed`.
    public func authenticate(_ authentication: Authentication? = nil) async throws {
        guard let authentication: Authentication = authentication ?? server.authentication else {
            throw IMAPError.authenticationCredentialNotFound
        }
        logger?.info("Authenticating \(authentication)…")
        switch authentication {
        case .oauthbearer:
            try isSupported(.authenticate(.oauthBearer))
            let capabilities: [Capability] = try await execute(command: AuthenticateCommand(authentication))
            merge(capabilities: capabilities)
        case .xoauth2:
            try isSupported(.authenticate(.xoauth2))
            let capabilities: [Capability] = try await execute(command: AuthenticateCommand(authentication))
            merge(capabilities: capabilities)
        case .plain(let user, let password):
            do {
                try isSupported(.saslIR)
                let capabilities: [Capability] = try await execute(command: AuthenticateCommand(authentication))
                merge(capabilities: capabilities)
            } catch {
                try await login(username: user, password: password)
                return
            }
        }
        try await identifyClientIfSupported()
    }

    /// Log in to connected IMAP ``Server`` using basic credentials.
    public func login(username: String, password: String) async throws {
        logger?.info("Logging in \(username)…")
        let capabilities: [Capability] = try await execute(command: LoginCommand(username: username, password: password))
        merge(capabilities: capabilities)
        try await identifyClientIfSupported()
    }

    /// Identify this client when the server advertises the `ID` capability (RFC 2971).
    private func identifyClientIfSupported() async throws {
        guard capabilities.contains(.id) else { return }
        do {
            try await execute(command: IDCommand())
        } catch {
            logger?.warning("Client identification failed: \(error)")
        }
    }

    /// Log out from connected IMAP ``Server``; leave active NIO channel connection intact.
    public func logout() async throws {
        logger?.info("Logging out…")
        try await execute(command: VoidCommand(.logout))
    }

    /// Fetch namespaces available to authenticated user.`
    public func namespace() async throws -> [Namespace] {
        logger?.info("Fetching namespace…")
        let namespace: [Namespace] = try await execute(command: NamespaceCommand())
        logger?.info("Namespaces: \(namespace)")
        return namespace
    }

    /// Start idle on connected ``Server``; handle ``IdleEvent`` pushes.
    @discardableResult public func idle() async throws -> AsyncStream<IdleEvent> {
        try isSupported(.idle)
        logger?.info("Idle start…")
        return try await idleStart()
    }

    /// Stop idling on connected ``Server``.
    public func done() async throws {
        logger?.info("Idle done…")
        try await idleDone()
    }

    /// Poll ``Server`` for ``IdleEvent`` when not idling.
    public func noop() async throws -> [IdleEvent] {
        logger?.info("Noop…")
        guard !isIdling else {
            // NIOIMAP automatically keeps idle alive and streams idle events
            // Manual `noop` polling is blocked by NIOIMAP during idle
            throw IMAPError.commandNotSupported("Noop during idle")
        }
        return try await execute(command: NoopCommand())
    }

    /// List all mailboxes on logged-in IMAP ``Server``; status is omitted unless server supports `LIST-STATUS`.
    public func list(wildcard: Character = .wildcard) async throws -> [(Mailbox, Mailbox.Status?)] {
        logger?.info("Listing mailboxes…")
        return try await execute(command: ListCommand(options: .standard.filtered(capabilities), wildcard: wildcard))
    }

    /// Select current working mailbox in read/write mode.
    @discardableResult public func select(mailbox name: MailboxName) async throws -> Mailbox.Status {
        logger?.info("Selecting mailbox \(name)…")
        return try await execute(command: SelectCommand(name))
    }

    /// Select a working mailbox in read-only mode.
    public func examine(mailbox name: MailboxName) async throws -> Mailbox.Status {
        logger?.info("Examining mailbox \(name)…")
        return try await execute(command: ExamineCommand(name))
    }

    /// Select or examine a mailbox and run `body` while no other command changes the selected mailbox.
    ///
    /// A `SELECT` only sets the connection's working mailbox; the commands that follow depend on it. Serializing single
    /// commands is not enough, so callers that select a mailbox and then act use this to hold the connection for the
    /// whole sequence.
    ///
    /// - Parameters:
    ///   - name: The mailbox to select.
    ///   - examine: Whether to open the mailbox read-only.
    ///   - body: The commands to run while the mailbox stays selected.
    /// - Returns: Whatever `body` returns.
    @discardableResult
    public func withSelectedMailbox<T>(
        _ name: Mailbox.Name,
        examine: Bool = false,
        _ body: (Mailbox.Status) async throws -> T
    ) async throws -> T {
        await mailboxSequence.acquire()
        do {
            let status: Mailbox.Status =
                examine
                ? try await self.examine(mailbox: name)
                : try await select(mailbox: name)
            let result: T = try await body(status)
            await mailboxSequence.release()
            return result
        } catch {
            await mailboxSequence.release()
            throw error
        }
    }

    /// Fetch the current status for a mailbox.
    public func status(mailbox name: MailboxName) async throws -> Mailbox.Status {
        logger?.info("Refreshing mailbox \(name) status…")
        return try await execute(command: StatusCommand(name, attributes: .standard + .extended(capabilities)))
    }

    /// Expunge messages flagged as deleted in current working mailbox.
    public func expunge() async throws {
        logger?.info("Expunging selected mailbox…")
        try await execute(command: VoidCommand(.expunge))
    }

    /// Unselect current working mailbox; don't expunge messages flagged as deleted.
    public func unselect() async throws {
        logger?.info("Unselecting mailbox…")
        try await execute(command: VoidCommand(.unselect))
    }

    /// Create a new mailbox.
    public func create(mailbox name: MailboxName) async throws {
        logger?.info("Creating \"\(name)\" mailbox…")
        try await execute(command: CreateCommand(name))
    }

    /// Rename an existing mailbox.
    public func rename(mailbox name: MailboxName, to targetName: MailboxName) async throws {
        logger?.info("Renaming \"\(name)\" mailbox to \"\(targetName)\"…")
        try await execute(command: RenameCommand(name, to: targetName))
    }

    /// Delete an existing mailbox.
    public func delete(mailbox name: MailboxName) async throws {
        logger?.info("Deleting \"\(name)\" mailbox…")
        try await execute(command: DeleteCommand(name))
    }

    /// Subscribe to an existing mailbox.
    public func subscribe(mailbox name: MailboxName) async throws {
        logger?.info("Subscribing \"\(name)\" mailbox…")
        try await execute(command: SubscribeCommand(name))
    }

    /// Unsubscribe from an existing mailbox.
    public func unsubscribe(mailbox name: MailboxName) async throws {
        logger?.info("Unsubscribing \"\(name)\" mailbox…")
        try await execute(command: UnsubscribeCommand(name))
    }

    /// Expunge and unselect current working mailbox.
    public func close() async throws {
        logger?.info("Closing selected mailbox…")
        try await execute(command: VoidCommand(.close))
    }

    /// Fetch a set of messages by mailbox ``SequenceNumber``; fetches all headers and omits message body by default.
    ///
    /// `changedSince` limits the fetch to messages modified since that modification sequence.
    public func fetch(_ set: SequenceSet = .all, attributes: [FetchAttribute] = .header, changedSince: UInt64? = nil) async throws -> MessageSet {
        logger?.info("Fetching messages by mailbox sequence number…")
        let modifiers: [FetchModifier] = Self.fetchModifiers(changedSince)
        return try await execute(command: FetchCommand(set, attributes: attributes.filtered(capabilities), modifiers: modifiers))
    }

    /// Fetch a specific message by ``SequenceNumber``; fetches complete message by default.
    public func fetch(_ number: SequenceNumber, attributes: [FetchAttribute] = .complete, changedSince: UInt64? = nil) async throws -> Message {
        logger?.info("Fetching message \(number)…")
        let messages: MessageSet = try await fetch(SequenceSet(number), attributes: attributes, changedSince: changedSince)
        guard let message: Message = messages.first?.value else {
            throw IMAPError.commandFailed("Message \(number) not found")
        }
        return message
    }

    /// Fetch a set of messages by ``UID``; fetches all headers and omits message body by default.
    ///
    /// `changedSince` limits the fetch to messages modified since that modification sequence.
    public func fetch(uid set: UIDSet, attributes: [FetchAttribute] = .header, changedSince: UInt64? = nil) async throws -> MessageSet {
        logger?.info("Fetching messages by UID…")
        let modifiers: [FetchModifier] = Self.fetchModifiers(changedSince)
        return try await execute(command: UIDFetchCommand(set, attributes: attributes.filtered(capabilities), modifiers: modifiers))
    }

    /// Fetch a specific message by ``UID``; fetches complete message by default.
    public func fetch(uid: UID, attributes: [FetchAttribute] = .complete, changedSince: UInt64? = nil) async throws -> Message {
        logger?.info("Fetching message UID \(uid)…")
        let messages: MessageSet = try await fetch(uid: UIDSet(uid), attributes: attributes, changedSince: changedSince)
        guard let message: Message = messages.first?.value else {
            throw IMAPError.commandFailed("Message UID \(uid) not found")
        }
        return message
    }

    private static func fetchModifiers(_ changedSince: UInt64?) -> [FetchModifier] {
        changedSince.map { [.changedSince(ChangedSinceModifier(modificationSequence: ModificationSequenceValue($0)))] } ?? []
    }

    /// Search the selected mailbox and return the matching UIDs.
    public func search(_ key: SearchKey, charset: CharacterSetName? = nil) async throws -> [UID] {
        logger?.info("Searching the selected mailbox…")
        return try await execute(command: UIDSearchCommand(key: key, charset: charset))
    }

    /// Search the selected mailbox for the UIDs of all its messages.
    public func searchAll() async throws -> [UID] {
        return try await search(.all)
    }

    /// Search the selected mailbox for text in any header or the body.
    ///
    /// A query that isn't ASCII is sent with `CHARSET UTF-8`, as RFC 3501 requires.
    public func search(text: String) async throws -> [UID] {
        return try await search(.text(ByteBuffer(string: text)), charset: Self.searchCharset(for: text))
    }

    static func searchCharset(for text: String) -> CharacterSetName? {
        text.allSatisfy(\.isASCII) ? nil : "UTF-8"
    }

    /// Add or remove message flags by UID.
    ///
    /// The caller selects the message's mailbox first.
    public func store(_ flags: [Flag], add: Bool, uid: UID) async throws {
        let data: StoreData = .flags(add ? .add(silent: false, list: flags) : .remove(silent: false, list: flags))
        try await execute(command: UIDStoreCommand(UIDSet(uid), data: data))
    }

    /// Copy a message by UID to another mailbox.
    ///
    /// The caller selects the message's mailbox first.
    public func copy(uid: UID, to mailbox: MailboxName) async throws {
        try await execute(command: UIDCopyCommand(UIDSet(uid), to: mailbox))
    }

    /// Move a message by UID to another mailbox.
    ///
    /// The caller selects the message's mailbox first.
    public func move(uid: UID, to mailbox: MailboxName) async throws {
        try await execute(command: UIDMoveCommand(UIDSet(uid), to: mailbox))
    }

    /// Append a raw message to a mailbox.
    ///
    /// APPEND streams the message in parts: the command, the literal header, the bytes, and the finish. It can't use
    /// the single tagged-command path, so it takes its turn in the command queue and writes the parts itself.
    public func append(_ message: Data, to mailbox: MailboxName, flags: [Flag] = []) async throws {
        let turn: EventLoopPromise<Void> = group.next().makePromise(of: Void.self)
        let previous: EventLoopFuture<Void>? = previousCommand.withLock { previous in
            defer { previous = turn.futureResult }
            return previous
        }
        defer { turn.succeed() }
        try? await previous?.get()
        guard let channel, channel.isActive else {
            throw IMAPError.notConnected
        }
        let promise: EventLoopPromise<Void> = channel.eventLoop.makePromise(of: Void.self)
        let tag: String = UUID().uuidString(1)
        let handler: AppendHandler = AppendHandler(tag: tag, promise: promise)
        let task: Scheduled = group.next().scheduleTask(in: .seconds(60)) {
            promise.fail(IMAPError.timedOut(seconds: 60))
        }
        defer {
            channel.pipeline.removeHandler(handler, promise: nil)
            task.cancel()
        }
        do {
            try await channel.pipeline.addHandler(handler).get()
            for part in Self.appendParts(tag: tag, mailbox: mailbox, flags: flags, message: message) {
                try await channel.writeAndFlush(IMAPClientHandler.Message.part(.append(part))).get()
            }
            try await promise.futureResult.get()
            logger?.debug("Appended message to \(mailbox)")
        } catch {
            promise.fail(IMAPError(error))
            throw IMAPError(error)
        }
    }

    static func appendParts(tag: String, mailbox: MailboxName, flags: [Flag], message: Data) -> [AppendCommand] {
        var buffer: ByteBuffer = ByteBufferAllocator().buffer(capacity: message.count)
        buffer.writeBytes(message)
        let message: AppendMessage = AppendMessage(
            options: AppendOptions(flagList: flags),
            data: AppendData(byteCount: message.count)
        )
        return [
            .start(tag: Command.Tag(stringLiteral: tag), appendingTo: mailbox),
            .beginMessage(message: message),
            .messageBytes(buffer),
            .endMessage,
            .finish
        ]
    }

    public init(
        _ server: Server,
        logger: Logger? = Logger(subsystem: "org.alphamail", category: "IMAP")
    ) {
        group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        self.server = server
        self.logger = logger
    }

    // Run IMAP command through NIO `IMAPClientHandler` in channel and handle results. Commands run one at a time, in
    // call order: each waits for the previous command to succeed, fail or time out before its handler is added, so no
    // two handlers see each other's untagged responses. The timeout starts once the command's turn comes. Idle doesn't
    // go through here and isn't queued.
    //
    // IMAP allows pipelining (RFC 9051, section 5.5), but untagged responses don't say which command they answer, and
    // every handler in the pipeline reads them. thunderbird-android sends a command and reads its tagged reply under
    // one lock on the connection, so it never has two in flight either:
    // https://github.com/thunderbird/thunderbird-android/blob/a4213a3d3b1b30cd6baeaf9c7d480e0e60323665/mail/protocols/imap/src/main/java/com/fsck/k9/mail/store/imap/RealImapConnection.kt#L745-L767
    //
    // This orders single commands, not sequences: two callers' `SELECT` + `FETCH` can still interleave on the shared
    // connection. Android avoids that by giving each open folder its own pooled connection (`RealImapStore`).
    private func execute<T: IMAPCommand>(command: T) async throws -> T.Result {
        let turn: EventLoopPromise<Void> = group.next().makePromise(of: Void.self)
        let previous: EventLoopFuture<Void>? = previousCommand.withLock { previous in
            defer { previous = turn.futureResult }
            return previous
        }
        defer { turn.succeed() }  // Runs last, after the handler is removed; frees the next command
        try? await previous?.get()  // Never fails
        let logger: Logger? = logger  // Copy logger instead of capturing
        logger?.debug("Executing \(command)…")
        guard let channel, channel.isActive else {
            logger?.error("\(IMAPError.notConnected)")
            throw IMAPError.notConnected
        }
        let promise: EventLoopPromise<T.Result> = channel.eventLoop.makePromise(of: T.Result.self)
        let tag: String = UUID().uuidString(1)  // Hold onto specific auto-generated tag
        let handler: T.Handler = command.handler(tag: tag, promise: promise)
        let seconds: Int64 = max(command.timeout, 1)
        let task: Scheduled = group.next().scheduleTask(in: .seconds(seconds)) {
            let error: IMAPError = .timedOut(seconds: seconds)
            logger?.error("\(error)")
            promise.fail(error)
        }
        defer {
            channel.pipeline.removeHandler(handler, promise: nil)
            task.cancel()
        }
        do {
            try await channel.pipeline.addHandler(handler).get()
            let message: IMAPClientHandler.Message = IMAPClientHandler.OutboundIn.part(.tagged(command.tagged(tag)))
            try await channel.writeAndFlush(message).get()
            let result: T.Result = try await promise.futureResult.get()
            logger?.debug("\(command.description.capitalized(.sentence)) succeeded")
            if let clientBug = handler.clientBug {
                logger?.debug("CLIENTBUG: \(clientBug)")
            }
            return result
        } catch {
            promise.fail(error)
            logger?.error("\(error)")
            // Reported as "command failed", except a rejected credential, which callers must be able to recognize
            throw IMAPError(error, executing: command)
        }
    }

    // Start idle through NIO `IMAPClientHandler` and stream results from special, long-running handler
    private func idleStart() async throws -> AsyncStream<IdleEvent> {
        let logger: Logger? = logger  // Copy logger instead of capturing
        logger?.debug("Executing idle start…")
        guard !isIdling else {
            throw IMAPError.commandFailed("Idle already started")
        }
        guard let channel, channel.isActive else {
            logger?.error("\(IMAPError.notConnected)")
            throw IMAPError.notConnected
        }
        var continuation: AsyncStream<IdleEvent>.Continuation?
        let idleEvents: AsyncStream<IdleEvent> = AsyncStream { continuation = $0 }
        let promise: EventLoopPromise<Void> = channel.eventLoop.makePromise(of: Void.self)
        let tag: String = UUID().uuidString(1)  // Hold onto specific auto-generated tag
        idleHandler = IdleHandler(tag: tag, promise: promise, continuation: continuation)
        let seconds: Int64 = .timeout
        let task: Scheduled = group.next().scheduleTask(in: .seconds(seconds)) {
            let error: IMAPError = .timedOut(seconds: seconds)
            logger?.error("\(error)")
            promise.fail(error)
        }
        defer { task.cancel() }
        do {
            try await channel.pipeline.addHandler(idleHandler!).get()
            let command: TaggedCommand = TaggedCommand(tag: Command.Tag(stringLiteral: tag), command: .idleStart)
            let message: IMAPClientHandler.Message = IMAPClientHandler.OutboundIn.part(.tagged(command))
            try await channel.writeAndFlush(message).get()
            return idleEvents
        } catch {
            promise.fail(error)
            logger?.error("\(error)")
            idleHandler = nil
            throw IMAPError.commandFailed("Idle start failed")
        }
    }

    // End idle and clean up
    private func idleDone() async throws {
        guard let channel, channel.isActive else {
            logger?.error("\(IMAPError.notConnected)")
            throw IMAPError.notConnected
        }
        guard let idleHandler else { return }
        try? await channel.writeAndFlush(IMAPClientHandler.OutboundIn.part(.idleDone)).get()
        logger?.info("Idle done")
        defer {
            channel.pipeline.removeHandler(idleHandler, promise: nil)
            self.idleHandler = nil
        }
        try await idleHandler.promise.futureResult.get()
    }

    private func refreshCapabilities() async throws {
        logger?.info("Refreshing capabilities…")
        capabilities = Set(try await execute(command: CapabilityCommand()))
        logger?.info("Capabilities: \(self.capabilities)")
    }

    private func resetInactiveChannel() {
        guard let channel, !channel.isActive else { return }
        self.channel = nil
        logger?.info("Channel reset; ready to connect")
    }

    private func merge(capabilities: [Capability]) {
        guard !capabilities.isEmpty else { return }
        logger?.info("Merging capabilities…")
        for capability in capabilities {
            self.capabilities.insert(capability)
        }
        logger?.info("Capabilities: \(self.capabilities)")
    }

    // Completes when the most recently queued command finishes; see `execute(command:)`. A lock, not actor isolation,
    // because `Account` shares one client per account with callers on any thread.
    private let previousCommand: Mutex<EventLoopFuture<Void>?> = Mutex(nil)
    // Held across a mailbox selection and the commands that depend on it.
    private let mailboxSequence: MailboxSequenceLock = MailboxSequenceLock()
    private var idleHandler: IdleHandler?
    private var channel: Channel?
    private var count: Int = 0
    private let group: EventLoopGroup
    private let logger: Logger?
}

extension Character {
    public static let delimiter: Self = "."
    public static let wildcard: Self = "*"

    static let prefix: Self = "a"
}

private extension ClientBootstrap {
    static func bootstrap(
        server: Server,
        logger: Logger? = nil,
        group: EventLoopGroup
    ) -> Self {
        Self(group: group).channelInitializer { channel in
            channel.eventLoop.makeCompletedFuture {
                var handlers: [ChannelHandler] = [
                    // LoggingHandler(logger), // Enable byte-level logging
                    IMAPClientHandler(parserOptions: .max)
                ]
                // TLS is a handler like any other, and it has to come first so that it wraps everything the IMAP
                // handler reads and writes. Only add it when the server expects TLS: with `.none` the server speaks
                // plain text from the first byte, so a TLS handshake would get no answer and the connection would
                // never reach CAPABILITY. `.startTLS` gets the handler too, because STARTTLS isn't implemented here
                // yet and those servers are connected to with TLS from the start.
                if server.connectionSecurity != .none {
                    handlers.insert(try TLSClientHandler(serverHostname: server.hostname), at: 0)
                }
                try channel.pipeline.syncOperations.addHandlers(handlers)
            }
        }
    }
}

/// Waits for the tagged response that ends an `APPEND` and passes every other response along.
final class AppendHandler: ChannelInboundHandler, RemovableChannelHandler, @unchecked Sendable {
    typealias InboundIn = Response

    let tag: Command.Tag
    let promise: EventLoopPromise<Void>

    init(tag: String, promise: EventLoopPromise<Void>) {
        self.tag = Command.Tag(stringLiteral: tag)
        self.promise = promise
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let response: Response = unwrapInboundIn(data)
        if case .tagged(let tagged) = response, tagged.tag == tag {
            switch tagged.state {
            case .ok:
                promise.succeed(())
            case .bad(let text), .no(let text):
                promise.fail(IMAPError.commandFailed(text.text))
            }
        }
        context.fireChannelRead(data)
    }

    func removeHandler(context: ChannelHandlerContext, removalToken: ChannelHandlerContext.RemovalToken) {
        context.leavePipeline(removalToken: removalToken)
    }
}

extension NIOSSLContext {
    /// The client TLS configuration, which requires TLS 1.2 or newer.
    static var tlsConfiguration: TLSConfiguration {
        var configuration: TLSConfiguration = .makeClientConfiguration()
        configuration.minimumTLSVersion = .tlsv12
        return configuration
    }

    static var ssl: Self { try! Self(configuration: tlsConfiguration) }
}

private func TLSClientHandler(serverHostname: String? = nil) throws -> NIOSSLClientHandler {
    try NIOSSLClientHandler(context: .ssl, serverHostname: serverHostname)
}

/// Limits that keep one message from exhausting memory.
enum IMAPLimits {
    /// The largest message body the parser keeps in memory; a larger body fails instead of exhausting memory.
    static let maximumMessageBytes: UInt64 = 50 * 1024 * 1024
}

extension ResponseParser.Options {
    static var max: Self {
        Self(
            bufferLimit: 1024 * 1024,
            messageAttributeLimit: .max,
            bodySizeLimit: IMAPLimits.maximumMessageBytes,
            literalSizeLimit: IMAPDefaults.literalSizeLimit
        )
    }
}

/// Serializes mailbox-scoped command sequences on one connection.
private actor MailboxSequenceLock {
    func acquire() async {
        if !isHeld {
            isHeld = true
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func release() {
        if waiters.isEmpty {
            isHeld = false
        } else {
            waiters.removeFirst().resume()
        }
    }

    private var isHeld: Bool = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
}
