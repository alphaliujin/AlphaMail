// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import IMAP
import Testing

struct IDCommandTests {
    @Test func name() {
        #expect(IDCommand().name == "id")
    }

    @Test func exchange_sendsIdentificationAndAcceptsResponse() throws {
        let exchange: CommandExchange<IDCommand> = try CommandExchange(IDCommand())
        let sent: String = try exchange.sent()
        #expect(sent.hasPrefix("A01 ID ("))
        #expect(sent.contains("\"name\" \"AlphaMail\""))
        #expect(sent.contains("\"version\" \"1.0\""))
        try exchange.receive("* ID (\"name\" \"Dovecot\" \"version\" \"2.3.21\")")
        try exchange.receive("A01 OK ID completed")
        #expect(exchange.outcome != nil)
    }
}
