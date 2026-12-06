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

    // An OAuth account sends AUTH XOAUTH2 with its access token, then goes straight to MAIL FROM.
    @Test func channelRead_sendsXOAUTH2ThenMailFrom_whenServerHasToken() throws {
        let email: Email = try Email(
            sender: "sender@example.com",
            recipients: ["recipient@example.com"],
            body: try Body(part: Part(data: Data(), contentType: .text(.plain, .ascii)))
        )
        let server: Server = Server(
            .tls,
            hostname: "smtp.example.com",
            username: "user@example.com",
            password: "",
            oauthToken: "ACCESS",
            port: 465
        )
        let channel: EmbeddedChannel = EmbeddedChannel()
        let done: EventLoopPromise<Void> = channel.eventLoop.makePromise(of: Void.self)
        try channel.pipeline.syncOperations.addHandler(SendHandler(email, recipient: nil, server: server, done: done))

        try channel.writeInbound(Response.ok(220, "Ready"))
        _ = try channel.readOutbound(as: Request.self)
        try channel.writeInbound(Response.ok(250, "OK"))

        let authOutbound: Request? = try channel.readOutbound(as: Request.self)
        let auth: Request = try #require(authOutbound)
        guard case .authXOAUTH2(let user, let token) = auth else {
            Issue.record("Expected AUTH XOAUTH2, got \(auth)")
            return
        }
        #expect(user == "user@example.com")
        #expect(token == "ACCESS")

        try channel.writeInbound(Response.ok(235, "Accepted"))
        let mailOutbound: Request? = try channel.readOutbound(as: Request.self)
        let mail: Request = try #require(mailOutbound)
        guard case .mailFrom(let sender) = mail else {
            Issue.record("Expected MAIL FROM after XOAUTH2, got \(mail)")
            return
        }
        #expect(sender.value == "sender@example.com")
    }

    // A reply that arrives after the server already reported an error fails the send, without crashing the app (#647).
    @Test func channelRead_failsDone_whenServerRepliesAfterError() throws {
        let email: Email = try Email(
            sender: "sender@example.com",
            recipients: ["recipient@example.com"],
            body: try Body(part: Part(data: Data(), contentType: .text(.plain, .ascii)))
        )
        let server: Server = Server(
            .none,
            hostname: "smtp.example.com",
            username: "user",
            password: "pass",
            port: 25
        )
        let channel: EmbeddedChannel = EmbeddedChannel()
        let done: EventLoopPromise<Void> = channel.eventLoop.makePromise(of: Void.self)
        try channel.pipeline.syncOperations.addHandler(SendHandler(email, recipient: nil, server: server, done: done))

        try channel.writeInbound(Response.error("500 denied"))
        try channel.writeInbound(Response.ok(250, "OK"))

        do {
            try done.futureResult.wait()
            Issue.record("Expected the send to fail")
        } catch let error as SMTPError {
            #expect(error == .response("500 denied"))
        }
    }
}
