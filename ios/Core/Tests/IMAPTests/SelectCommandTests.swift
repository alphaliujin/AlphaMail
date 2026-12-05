// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import IMAP
import NIOIMAP
import Testing

struct SelectCommandTests {
    @Test func select_readsHighestModificationSequence() throws {
        let exchange: CommandExchange<SelectCommand> = try CommandExchange(SelectCommand("INBOX"))
        try exchange.receive("* 2 EXISTS")
        try exchange.receive("* OK [UIDVALIDITY 99] UIDs valid")
        try exchange.receive("* OK [UIDNEXT 7] Predicted next UID")
        try exchange.receive("* OK [HIGHESTMODSEQ 1234] Highest modification sequence")
        try exchange.receive("A01 OK [READ-WRITE] SELECT completed.")

        let status: Mailbox.Status = try #require(exchange.result)
        let expectedValidity: UIDValidity = 99
        #expect(status.uidValidity == expectedValidity)
        #expect(status.nextUID == UID(7))
        #expect(status.highestModificationSequence == ModificationSequenceValue(UInt64(1234)))
        #expect(status.messageCount == 2)
    }
}
