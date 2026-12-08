// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import IMAP
import NIOIMAPCore
import Testing

struct StoreCopyMoveCommandTests {
    @Test func uidStore_sendsAddFlags() throws {
        let command = UIDStoreCommand(UIDSet(7), data: .flags(.add(silent: false, list: [.seen])))
        let exchange = try CommandExchange(command, tag: "A02")
        #expect(try exchange.sent() == "A02 UID STORE 7 +FLAGS (\\Seen)\r\n")

        try exchange.receive("A02 OK STORE completed")
        #expect(exchange.result != nil)
    }

    @Test func uidStore_sendsRemoveFlags() throws {
        let command = UIDStoreCommand(UIDSet(7), data: .flags(.remove(silent: false, list: [.flagged])))
        let exchange = try CommandExchange(command, tag: "A04")
        #expect(try exchange.sent() == "A04 UID STORE 7 -FLAGS (\\Flagged)\r\n")
    }

    @Test func uidStore_succeedsWhenServerReportsUntaggedFetch() throws {
        let command = UIDStoreCommand(UIDSet(7), data: .flags(.add(silent: false, list: [.deleted])))
        let exchange = try CommandExchange(command, tag: "A06")
        try exchange.receive("* 7 FETCH (FLAGS (\\Deleted) UID 7)")
        try exchange.receive("A06 OK STORE completed")
        #expect(exchange.error == nil)
    }

    @Test func uidCopy_sendsCopyToMailbox() throws {
        let command = UIDCopyCommand(UIDSet(7), to: "Archive")
        #expect(try CommandExchange(command, tag: "A03").sent() == "A03 UID COPY 7 \"Archive\"\r\n")
    }

    @Test func uidMove_sendsMoveToMailbox() throws {
        let command = UIDMoveCommand(UIDSet(7), to: "Trash")
        #expect(try CommandExchange(command, tag: "A05").sent() == "A05 UID MOVE 7 \"Trash\"\r\n")
    }
}
