// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import NIOCore
import NIOPosix
@testable import POP3
import Testing

struct POP3ClientTests {
    @Test func connect_reconnects_afterServerClosesConnection() async throws {
        let group: MultiThreadedEventLoopGroup = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        let listener: Channel = try await ClosingPOP3Server.listen(on: group)
        let server: Server = Server(
            .none,
            hostname: "127.0.0.1",
            port: listener.localAddress?.port ?? 0,
            username: "user",
            password: "pass"
        )
        let client: POP3Client = POP3Client(server, connectTimeout: .seconds(2), responseTimeout: .seconds(2))
        try await client.connect()
        #expect(client.isConnected)

        let clock: ContinuousClock = ContinuousClock()
        let deadline: ContinuousClock.Instant = clock.now + .seconds(3)
        while client.isConnected, clock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!client.isConnected)

        try await client.connect()
        #expect(client.isConnected)

        client.disconnect()
        try await listener.close()
        try await group.shutdownGracefully()
    }
}

private final class ClosingPOP3ServerHandler: ChannelInboundHandler, Sendable {
    typealias InboundIn = ByteBuffer

    func channelActive(context: ChannelHandlerContext) {
        context.writeAndFlush(NIOAny(ByteBuffer(string: "+OK ready\r\n")), promise: nil)
        let loopBound: NIOLoopBound<ChannelHandlerContext> = NIOLoopBound(context, eventLoop: context.eventLoop)
        context.eventLoop.scheduleTask(in: .milliseconds(100)) {
            loopBound.value.close(promise: nil)
        }
    }
}

private enum ClosingPOP3Server {
    static func listen(on group: EventLoopGroup) async throws -> Channel {
        try await ServerBootstrap(group: group)
            .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    try channel.pipeline.syncOperations.addHandler(ClosingPOP3ServerHandler())
                }
            }
            .bind(host: "127.0.0.1", port: 0)
            .get()
    }
}
