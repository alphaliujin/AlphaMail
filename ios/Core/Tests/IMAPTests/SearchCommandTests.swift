// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import IMAP
import NIOCore
import NIOIMAPCore
import Testing

struct SearchCommandTests {
    @Test func uidSearch_sendsTextQuery() throws {
        let command = UIDSearchCommand(key: .text(ByteBuffer(string: "report")))
        let exchange = try CommandExchange(command, tag: "A02")
        #expect(try exchange.sent() == "A02 UID SEARCH TEXT \"report\"\r\n")

        try exchange.receive("* SEARCH 2 5 7")
        try exchange.receive("A02 OK SEARCH completed")

        #expect(exchange.result == [UID(rawValue: 2), UID(rawValue: 5), UID(rawValue: 7)])
    }

    @Test func uidSearch_sendsCharset() throws {
        let command = UIDSearchCommand(key: .text(ByteBuffer(string: "report")), charset: "UTF-8")
        #expect(try CommandExchange(command, tag: "A03").sent() == "A03 UID SEARCH CHARSET UTF-8 TEXT \"report\"\r\n")
    }

    @Test func searchCharset_usesUTF8_whenTextIsNotASCII() {
        #expect(IMAPClient.searchCharset(for: "报告") == "UTF-8")
        #expect(IMAPClient.searchCharset(for: "report") == nil)
    }

    @Test func uidSearch_failsOnNo() throws {
        let command = UIDSearchCommand(key: .text(ByteBuffer(string: "report")))
        let exchange = try CommandExchange(command, tag: "A04")
        try exchange.receive("A04 NO SEARCH failed")
        #expect(exchange.error != nil)
    }

    @Test func uidSet_initFromArray_isNilWhenEmpty() {
        #expect(UIDSet([UID(rawValue: 7)])?.set == NIOIMAPCore.UIDSet(UID(rawValue: 7)))
        #expect(UIDSet([]) == nil)
    }
}
