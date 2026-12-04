// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import NIOCore
import NIOEmbedded
@testable import POP3
import Testing

struct POP3GreetingHandlerTests {
    // In a real pipeline `LineBasedFrameDecoder` strips the line ending; this write sends the line without it.
    @Test func channelRead_fulfillsPromise_andLeavesThePipeline() throws {
        let channel: EmbeddedChannel = EmbeddedChannel()
        let promise: EventLoopPromise<String> = channel.eventLoop.makePromise(of: String.self)
        try channel.pipeline.syncOperations.addHandler(POP3GreetingHandler(promise: promise))

        try channel.writeInbound(ByteBuffer(string: "+OK POP3 ready"))

        #expect(try promise.futureResult.wait() == "+OK POP3 ready")
        let context: ChannelHandlerContext? = try? channel.pipeline.syncOperations.context(
            handlerType: POP3GreetingHandler.self
        )
        #expect(context == nil)
    }

    @Test func errorCaught_failsPromise_andLeavesThePipeline() throws {
        let channel: EmbeddedChannel = EmbeddedChannel()
        let promise: EventLoopPromise<String> = channel.eventLoop.makePromise(of: String.self)
        try channel.pipeline.syncOperations.addHandler(POP3GreetingHandler(promise: promise))
        let context: ChannelHandlerContext = try channel.pipeline.syncOperations.context(
            handlerType: POP3GreetingHandler.self
        )

        context.fireErrorCaught(POP3Error.notConnected)

        do {
            _ = try promise.futureResult.wait()
            Issue.record("Expected a connection failure")
        } catch let error as POP3Error {
            if case .notConnected = error {
            } else {
                Issue.record("Unexpected error: \(error)")
            }
        }
        let remaining: ChannelHandlerContext? = try? channel.pipeline.syncOperations.context(
            handlerType: POP3GreetingHandler.self
        )
        #expect(remaining == nil)
    }
}
