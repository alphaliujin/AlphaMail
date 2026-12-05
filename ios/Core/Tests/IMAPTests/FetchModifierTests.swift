// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import IMAP
import Foundation
import NIOIMAPCore
import Testing

struct FetchModifierTests {
    @Test func uidFetch_sendsChangedSince() throws {
        let command = UIDFetchCommand(
            UIDSet(range: UID(1)...UID(9)),
            attributes: [.flags],
            modifiers: [.changedSince(ChangedSinceModifier(modificationSequence: 42))]
        )
        #expect(try CommandExchange(command, tag: "A02").sent().contains("CHANGEDSINCE 42"))
    }

    @Test func fetch_completeSection_exposesRawBytes() throws {
        let command = UIDFetchCommand(UIDSet(range: UID(1)...UID(9)), attributes: [.bodySection(peek: true, .complete, nil)])
        let exchange = try CommandExchange(command, tag: "A03")
        let raw: String = "Content-Type: text/plain\r\n\r\nHello"
        try exchange.receive("* 1 FETCH (UID 9 BODY[] {\(raw.utf8.count)}\r\n\(raw))")
        try exchange.receive("A03 OK FETCH completed")

        let messages: MessageSet = try #require(exchange.result)
        let message: Message = try #require(messages[SequenceNumber(1)])
        #expect(message.sections[.complete] == Data(raw.utf8))
        #expect(message.uid == UID(9))
        #expect(message.body != nil)
    }

    @Test func uidSearch_allSendsSearchAll() throws {
        let command = UIDSearchCommand(key: .all)
        #expect(try CommandExchange(command, tag: "A04").sent() == "A04 UID SEARCH ALL\r\n")
    }
}
