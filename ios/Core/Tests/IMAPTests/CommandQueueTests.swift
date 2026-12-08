// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import IMAP
import Foundation
import NIOCore
import NIOPosix
import Synchronization
import Testing

struct CommandQueueTests {
    //Expect: Send the second command only after the server has answered the first.
    //Case: When two commands are started at the same time on one connected client.
    @Test func execute_runsCommandsOneAtATime_whenCommandsStartTogether() async throws {
        // Arrange
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        let recorder = OverlapRecorder()
        let listener: Channel = try await SlowIMAPServer.listen(on: group, recorder: recorder)
        let input = Server(.none, hostname: "127.0.0.1", port: listener.localAddress!.port!)
        let expected: Bool = false
        nonisolated(unsafe) let client = IMAPClient(input, logger: nil)
        try await client.connect()

        // Act
        async let first: [IdleEvent] = client.noop()
        async let second: [IdleEvent] = client.noop()
        _ = try await (first, second)
        let actual: Bool = recorder.overlapped

        // Assert
        #expect(actual == expected)

        try? client.disconnect()
        try await listener.close()
        try await group.shutdownGracefully()
    }

    //Expect: A mailbox's SELECT and the commands that follow it reach the server together, before another caller's.
    //Case: Two callers select different mailboxes at the same time on one connected client.
    @Test func withSelectedMailbox_keepsEachMailboxSequenceTogether() async throws {
        // Arrange
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        let recorder = OverlapRecorder()
        let listener: Channel = try await SlowIMAPServer.listen(on: group, recorder: recorder)
        let input = Server(.none, hostname: "127.0.0.1", port: listener.localAddress!.port!)
        nonisolated(unsafe) let client = IMAPClient(input, logger: nil)
        try await client.connect()

        // Act
        async let first: Void = client.withSelectedMailbox(Mailbox.Name("A")) { _ in
            _ = try await client.noop()
            _ = try await client.noop()
        }
        async let second: Void = client.withSelectedMailbox(Mailbox.Name("B")) { _ in
            _ = try await client.noop()
            _ = try await client.noop()
        }
        _ = try await (first, second)

        // Assert
        let commands: [String] = recorder.commands
        #expect(Self.containsInOrder(["SELECT A", "NOOP", "NOOP"], in: commands))
        #expect(Self.containsInOrder(["SELECT B", "NOOP", "NOOP"], in: commands))

        try? client.disconnect()
        try await listener.close()
        try await group.shutdownGracefully()
    }

    private static func containsInOrder(_ sequence: [String], in commands: [String]) -> Bool {
        guard commands.count >= sequence.count else { return false }
        for start in 0...(commands.count - sequence.count) where Array(commands[start..<(start + sequence.count)]) == sequence {
            return true
        }
        return false
    }
}

/// Notes whether a command reached the server while an earlier one was still unanswered, and the commands' order.
private final class OverlapRecorder: Sendable {
    var overlapped: Bool { state.withLock { $0.overlapped } }
    var commands: [String] { state.withLock { $0.commands } }

    func received() {
        state.withLock { state in
            state.overlapped = state.overlapped || state.outstanding > 0
            state.outstanding += 1
        }
    }

    func answered() {
        state.withLock { $0.outstanding -= 1 }
    }

    func command(_ text: String) {
        state.withLock { $0.commands.append(text) }
    }

    private let state: Mutex<(outstanding: Int, overlapped: Bool, commands: [String])> = Mutex((0, false, []))
}

/// Plain-text IMAP server: greets, answers `CAPABILITY` straight away, and answers any other command with `OK` after a
/// short delay, long enough for a second command to arrive if the client doesn't wait.
private final class SlowIMAPServer: ChannelInboundHandler, Sendable {
    typealias InboundIn = ByteBuffer
    typealias OutboundOut = ByteBuffer

    static func listen(on group: EventLoopGroup, recorder: OverlapRecorder) async throws -> Channel {
        try await ServerBootstrap(group: group)
            .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    try channel.pipeline.syncOperations.addHandler(SlowIMAPServer(recorder: recorder))
                }
            }
            .bind(host: "127.0.0.1", port: 0)
            .get()
    }

    init(recorder: OverlapRecorder) {
        self.recorder = recorder
    }

    func channelActive(context: ChannelHandlerContext) {
        write("* OK ready\r\n", context: context)
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        var buffer: ByteBuffer = unwrapInboundIn(data)
        let lines: [Substring] = (buffer.readString(length: buffer.readableBytes) ?? "").split(separator: "\r\n")
        for line in lines {
            let words: [Substring] = line.split(separator: " ")
            guard words.count >= 2 else { continue }
            if words[1].uppercased() == "CAPABILITY" {
                write("* CAPABILITY IMAP4rev1\r\n\(words[0]) OK CAPABILITY completed\r\n", context: context)
                continue
            }
            let name: String = words[1].uppercased()
            if name == "SELECT" || name == "EXAMINE", let mailbox: Substring = words.last {
                recorder.command("\(name) \(mailbox.trimmingCharacters(in: CharacterSet(charactersIn: "\"")))")
            } else {
                recorder.command(name)
            }
            recorder.received()
            let reply: String = "\(words[0]) OK \(words[1]) completed\r\n"
            let loopBound = NIOLoopBound(context, eventLoop: context.eventLoop)
            context.eventLoop.scheduleTask(in: .milliseconds(100)) {
                self.recorder.answered()
                self.write(reply, context: loopBound.value)
            }
        }
    }

    private let recorder: OverlapRecorder

    private func write(_ string: String, context: ChannelHandlerContext) {
        context.writeAndFlush(wrapOutboundOut(context.channel.allocator.buffer(string: string)), promise: nil)
    }
}
