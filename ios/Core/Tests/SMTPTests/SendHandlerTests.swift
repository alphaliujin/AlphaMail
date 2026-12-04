// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import MIME
import NIOCore
import NIOEmbedded
@testable import SMTP
import Testing

struct SendHandlerTests {
    // Implicit TLS comes from Network.framework, so signing in must not wait for an `NIOSSLClientHandler` (#638).
    @Test func channelRead_sendsAuthLogin_whenSecurityIsImplicitTLS() throws {
        let email: Email = try Email(
            sender: "sender@example.com",
            recipients: ["recipient@example.com"],
            body: try Body(part: Part(data: Data(), contentType: .text(.plain, .ascii)))
        )
        let server: Server = Server(
            .tls,
            hostname: "smtp.example.com",
            username: "user",
            password: "pass",
            port: 465
        )
        let channel: EmbeddedChannel = EmbeddedChannel()
        let done: EventLoopPromise<Void> = channel.eventLoop.makePromise(of: Void.self)
        try channel.pipeline.syncOperations.addHandler(SendHandler(email, recipient: nil, server: server, done: done))

        try channel.writeInbound(Response.ok(220, "Ready"))
        let firstOutbound: Request? = try channel.readOutbound(as: Request.self)
        let first: Request = try #require(firstOutbound)
        if case .hello = first {
        } else {
            Issue.record("Expected EHLO, got \(first)")
        }

        try channel.writeInbound(Response.ok(250, "OK"))
        let secondOutbound: Request? = try channel.readOutbound(as: Request.self)
        let second: Request = try #require(secondOutbound)
        if case .authLogin = second {
        } else {
            Issue.record("Expected AUTH LOGIN after EHLO with implicit TLS, got \(second)")
        }
    }
}
