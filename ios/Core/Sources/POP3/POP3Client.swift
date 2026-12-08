// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import NIOCore
import NIOExtras
import NIOTransportServices
import Synchronization

/// A POP3 client that keeps one connection open and runs one command at a time.
///
/// Supports the commands AlphaMail needs: `USER`/`PASS`, `STAT`, `LIST`, `UIDL`, `TOP`, `RETR`, `DELE` and `QUIT`.
/// TLS is implicit (POP3S); plaintext is allowed for local testing.
public final class POP3Client {
    /// The largest message body kept in memory; a larger message fails instead of exhausting memory.
    public static let maximumMessageBytes: Int = 50 * 1024 * 1024

    public let server: Server

    public var isConnected: Bool { channel?.isActive == true }

    public init(
        _ server: Server,
        connectTimeout: TimeAmount = .seconds(30),
        responseTimeout: TimeAmount = .seconds(60)
    ) {
        self.server = server
        self.connectTimeout = connectTimeout
        self.responseTimeout = responseTimeout
        group = NIOTSEventLoopGroup(loopCount: 1, defaultQoS: .utility)
    }

    /// Open the connection and read the server's greeting.
    ///
    /// The greeting handler joins the pipeline while the channel is initialized, before the socket connects: servers
    /// send the greeting as soon as the handshake completes, and a handler added after `connect()` returns can miss it
    /// and sit out the response timeout.
    public func connect() async throws {
        if channel != nil {
            guard !isConnected else { return }
            disconnect()
        }
        let greeting: EventLoopPromise<String> = group.next().makePromise(of: String.self)
        let bootstrap: NIOClientTCPBootstrap = NIOClientTCPBootstrap(
            NIOTSConnectionBootstrap(group: group).connectTimeout(connectTimeout),
            tls: NIOTSClientTLSProvider()
        )
        if server.connectionSecurity == .tls {
            bootstrap.enableTLS()
        }
        let channel: Channel =
            try await bootstrap
            .channelInitializer { channel in
                channel.pipeline.addHandler(ByteToMessageHandler(LineBasedFrameDecoder()))
                    .flatMap { channel.pipeline.addHandler(POP3GreetingHandler(promise: greeting)) }
            }
            .connect(host: server.hostname, port: server.port)
            .get()
        self.channel = channel
        let task: Scheduled<Void> = scheduleTimeout(for: greeting)
        defer { task.cancel() }
        do {
            let line: String = try await greeting.futureResult.get()
            guard line.hasPrefix("+OK") else {
                throw POP3Error.invalidResponse(line)
            }
        } catch {
            disconnect()
            throw error
        }
    }

    /// Sign in with `USER` and `PASS`.
    public func authenticate() async throws {
        _ = try await execute(Command("USER \(server.username)", multiline: false))
        do {
            _ = try await execute(Command("PASS \(server.password)", multiline: false))
        } catch {
            throw POP3Error.authenticationFailed("\(error)")
        }
    }

    /// The number of messages and their total size, from `STAT`.
    public func stat() async throws -> (count: Int, size: Int) {
        let response: [String] = try await execute(Command("STAT", multiline: false))
        let text: String = response.first ?? ""
        let parts: [Substring] = text.split(separator: " ")
        guard parts.count >= 3, let count: Int = Int(parts[1]), let size: Int = Int(parts[2]) else {
            throw POP3Error.invalidResponse(text)
        }
        return (count, size)
    }

    /// Every message's number and size, from `LIST`.
    public func list() async throws -> [(index: Int, size: Int)] {
        let lines: [String] = try await execute(Command("LIST", multiline: true))
        return try lines.map { line in
            let parts: [Substring] = line.split(separator: " ")
            guard parts.count == 2, let index: Int = Int(parts[0]), let size: Int = Int(parts[1]) else {
                throw POP3Error.invalidResponse(line)
            }
            return (index, size)
        }
    }

    /// Every message's number and unique identifier, from `UIDL`.
    public func uidl() async throws -> [Int: String] {
        let lines: [String] = try await execute(Command("UIDL", multiline: true))
        var identifiers: [Int: String] = [:]
        for line in lines {
            let parts: [Substring] = line.split(separator: " ", maxSplits: 1)
            guard parts.count == 2, let index: Int = Int(parts[0]) else {
                throw POP3Error.invalidResponse(line)
            }
            identifiers[index] = String(parts[1])
        }
        return identifiers
    }

    /// The first `lines` lines of a message, including its headers, from `TOP`.
    public func top(_ index: Int, lines: Int = 0) async throws -> String {
        try await execute(Command("TOP \(index) \(lines)", multiline: true)).joined(separator: "\r\n")
    }

    /// The whole message, from `RETR`.
    public func retrieve(_ index: Int) async throws -> String {
        try await execute(Command("RETR \(index)", multiline: true)).joined(separator: "\r\n")
    }

    /// Mark a message for deletion with `DELE`.
    public func delete(_ index: Int) async throws {
        _ = try await execute(Command("DELE \(index)", multiline: false))
    }

    /// End the session with `QUIT`.
    public func quit() async throws {
        _ = try await execute(Command("QUIT", multiline: false))
        disconnect()
    }

    /// Close the connection without `QUIT`.
    public func disconnect() {
        channel?.close(promise: nil)
        channel = nil
    }

    private struct Command {
        let text: String
        let multiline: Bool

        init(_ text: String, multiline: Bool) {
            self.text = text
            self.multiline = multiline
        }
    }

    private func scheduleTimeout<T>(for promise: EventLoopPromise<T>) -> Scheduled<Void> {
        let interval: TimeAmount = responseTimeout
        let seconds: Int64 = interval.nanoseconds / 1_000_000_000
        return group.next().scheduleTask(in: interval) {
            promise.fail(POP3Error.timedOut(seconds: seconds))
        }
    }

    private func execute(_ command: Command) async throws -> [String] {
        let turn: EventLoopPromise<Void> = group.next().makePromise(of: Void.self)
        let previous: EventLoopFuture<Void>? = previousCommand.withLock { previous in
            defer { previous = turn.futureResult }
            return previous
        }
        defer { turn.succeed() }
        try? await previous?.get()
        guard let channel, channel.isActive else {
            throw POP3Error.notConnected
        }
        let promise: EventLoopPromise<[String]> = channel.eventLoop.makePromise(of: [String].self)
        let handler: POP3ResponseHandler = POP3ResponseHandler(multiline: command.multiline, promise: promise)
        let task: Scheduled<Void> = scheduleTimeout(for: promise)
        defer {
            channel.pipeline.removeHandler(handler, promise: nil)
            task.cancel()
        }
        try await channel.pipeline.addHandler(handler).get()
        try await channel.writeAndFlush(ByteBuffer(string: "\(command.text)\r\n")).get()
        return try await promise.futureResult.get()
    }

    private let group: EventLoopGroup
    private let connectTimeout: TimeAmount
    private let responseTimeout: TimeAmount
    private var channel: Channel?
    private let previousCommand: Mutex<EventLoopFuture<Void>?> = Mutex(nil)
}

/// Reads the server's greeting line, then leaves the pipeline so commands can attach their own handlers.
final class POP3GreetingHandler: ChannelInboundHandler, RemovableChannelHandler, @unchecked Sendable {
    typealias InboundIn = ByteBuffer
    typealias InboundOut = ByteBuffer

    init(promise: EventLoopPromise<String>) {
        self.promise = promise
    }

    private let promise: EventLoopPromise<String>

    // MARK: ChannelInboundHandler
    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let line: String = String(buffer: unwrapInboundIn(data))
        context.pipeline.removeHandler(self, promise: nil)
        promise.succeed(line)
    }

    func errorCaught(context: ChannelHandlerContext, error: any Error) {
        context.pipeline.removeHandler(self, promise: nil)
        promise.fail(error)
    }
}

/// Reads one POP3 response: a single `+OK`/`-ERR` line, or a multiline block ended by a `.` line.
final class POP3ResponseHandler: ChannelInboundHandler, RemovableChannelHandler, @unchecked Sendable {
    typealias InboundIn = ByteBuffer
    typealias InboundOut = ByteBuffer

    init(
        multiline: Bool,
        promise: EventLoopPromise<[String]>,
        maximumBytes: Int = POP3Client.maximumMessageBytes
    ) {
        self.multiline = multiline
        self.promise = promise
        self.maximumBytes = maximumBytes
    }

    private let multiline: Bool
    private let promise: EventLoopPromise<[String]>
    private let maximumBytes: Int
    private var receivedFirstLine: Bool = false
    private var receivedBytes: Int = 0
    private var lines: [String] = []

    // MARK: ChannelInboundHandler
    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let line: String = String(buffer: unwrapInboundIn(data))
        guard receivedFirstLine else {
            receivedFirstLine = true
            if line.hasPrefix("-ERR") {
                promise.fail(POP3Error.commandFailed(line))
            } else if line.hasPrefix("+OK") {
                if !multiline {
                    promise.succeed([line])
                }
            } else {
                promise.fail(POP3Error.invalidResponse(line))
            }
            return
        }
        if line == "." {
            promise.succeed(lines)
            return
        }
        let unfolded: String = line.hasPrefix("..") ? String(line.dropFirst()) : line
        receivedBytes += unfolded.utf8.count + 2
        guard receivedBytes <= maximumBytes else {
            promise.fail(POP3Error.messageTooLarge(maximumBytes))
            lines.removeAll()
            context.close(promise: nil)
            return
        }
        lines.append(unfolded)
    }

    func errorCaught(context: ChannelHandlerContext, error: any Error) {
        promise.fail(error)
        context.fireErrorCaught(error)
    }
}
