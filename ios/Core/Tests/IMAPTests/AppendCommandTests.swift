// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import IMAP
import Foundation
import NIOCore
import NIOEmbedded
import NIOIMAP
import NIOIMAPCore
import Testing

struct AppendCommandTests {
    @Test func append_sendsStartAndWaitsForContinuation() throws {
        let exchange: AppendExchange = try AppendExchange(mailbox: "Sent", flags: [.seen], message: Data("Hello".utf8))
        #expect(try exchange.sent() == "A01 APPEND \"Sent\" (\\Seen) {5}\r\n")

        try exchange.receive("+ Ready")
        #expect(try exchange.sent() == "Hello\r\n")

        try exchange.receive("A01 OK APPEND completed")
        #expect(exchange.error == nil)
    }

    @Test func append_sendsDraftFlag() throws {
        let parts: [AppendCommand] = IMAPClient.appendParts(
            tag: "A01",
            mailbox: "Drafts",
            flags: [.draft],
            message: Data("Hi".utf8)
        )
        guard case .beginMessage(let message) = parts[1] else {
            Issue.record("Expected beginMessage")
            return
        }
        #expect(message.options.flagList == [.draft])
        #expect(message.data.byteCount == 2)
    }

    @Test func append_failsOnNo() throws {
        let exchange: AppendExchange = try AppendExchange(mailbox: "Sent", flags: [], message: Data("Hello".utf8))
        try exchange.receive("+ Ready")
        try exchange.receive("A01 NO APPEND failed")
        #expect(exchange.error != nil)
    }
}

/// Drives the same streaming parts `IMAPClient.append` sends through `IMAPClientHandler`.
final class AppendExchange {
    init(mailbox: String, flags: [Flag], message: Data, tag: String = "A01") throws {
        promise = channel.eventLoop.makePromise(of: Void.self)
        promise.futureResult.assumeIsolated().whenComplete { [recorder] result in
            recorder.outcome = result.mapError { IMAPError($0) }
        }
        try channel.pipeline.syncOperations.addHandler(IMAPClientHandler())
        try channel.pipeline.syncOperations.addHandler(AppendHandler(tag: tag, promise: promise))
        for part in IMAPClient.appendParts(tag: tag, mailbox: MailboxName(mailbox), flags: flags, message: message) {
            _ = channel.writeAndFlush(IMAPClientHandler.Message.part(.append(part)))
        }
    }

    deinit {
        promise.fail(IMAPError.notConnected)
    }

    private final class Recorder {
        var outcome: Result<Void, IMAPError>?
    }

    private let channel: EmbeddedChannel = EmbeddedChannel()
    private let promise: EventLoopPromise<Void>
    private let recorder: Recorder = Recorder()

    var outcome: Result<Void, IMAPError>? { recorder.outcome }

    var error: IMAPError? {
        guard case .failure(let error) = outcome else { return nil }
        return error
    }

    func receive(_ line: String) throws {
        try channel.writeInbound(ByteBuffer(string: "\(line)\r\n"))
    }

    func sent() throws -> String {
        var sent: String = ""
        while let buffer: ByteBuffer = try channel.readOutbound(as: ByteBuffer.self) {
            sent += String(buffer: buffer)
        }
        return sent
    }
}
