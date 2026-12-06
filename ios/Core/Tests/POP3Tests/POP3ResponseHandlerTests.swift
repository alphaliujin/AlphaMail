// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import NIOCore
import NIOEmbedded
@testable import POP3
import Testing

struct POP3ResponseHandlerTests {
    // In a real pipeline `LineBasedFrameDecoder` strips the line endings; these writes send lines without them.
    @Test func channelRead_readsMultilineAndRemovesDotStuffing() throws {
        let channel: EmbeddedChannel = EmbeddedChannel()
        let promise: EventLoopPromise<[String]> = channel.eventLoop.makePromise(of: [String].self)
        try channel.pipeline.syncOperations.addHandler(POP3ResponseHandler(multiline: true, promise: promise))

        try channel.writeInbound(ByteBuffer(string: "+OK 2 messages"))
        try channel.writeInbound(ByteBuffer(string: "1 first"))
        try channel.writeInbound(ByteBuffer(string: "..dotted"))
        try channel.writeInbound(ByteBuffer(string: "."))

        #expect(try promise.futureResult.wait() == ["1 first", ".dotted"])
    }

    @Test func channelRead_fails_whenServerReturnsError() throws {
        let channel: EmbeddedChannel = EmbeddedChannel()
        let promise: EventLoopPromise<[String]> = channel.eventLoop.makePromise(of: [String].self)
        try channel.pipeline.syncOperations.addHandler(POP3ResponseHandler(multiline: false, promise: promise))

        try channel.writeInbound(ByteBuffer(string: "-ERR invalid credentials"))

        do {
            _ = try promise.futureResult.wait()
            Issue.record("Expected a command failure")
        } catch let error as POP3Error {
            if case .commandFailed = error {
            } else {
                Issue.record("Unexpected error: \(error)")
            }
        }
    }

    @Test func channelRead_failsAndCloses_whenMessageExceedsLimit() throws {
        let channel: EmbeddedChannel = EmbeddedChannel()
        let promise: EventLoopPromise<[String]> = channel.eventLoop.makePromise(of: [String].self)
        try channel.pipeline.syncOperations.addHandler(
            POP3ResponseHandler(multiline: true, promise: promise, maximumBytes: 10)
        )

        try channel.writeInbound(ByteBuffer(string: "+OK 1 message"))
        try channel.writeInbound(ByteBuffer(string: "0123456789"))

        do {
            _ = try promise.futureResult.wait()
            Issue.record("Expected a size failure")
        } catch let error as POP3Error {
            guard case .messageTooLarge(let limit) = error else {
                Issue.record("Unexpected error: \(error)")
                return
            }
            #expect(limit == 10)
        }
        #expect(channel.isActive == false)
    }
}
