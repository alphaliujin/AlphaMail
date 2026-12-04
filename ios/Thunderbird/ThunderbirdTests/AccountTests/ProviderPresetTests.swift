// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Account
import Foundation
import Testing

@testable import Thunderbird

struct ProviderPresetTests {
    @Test func makeAccount_usesPresetServers_whenProviderIsAvailable() throws {
        let account: Account = try #require(
            ProviderPreset.qq.makeAccount(email: "user@qq.com", label: "", outgoingPassword: "code")
        )
        #expect(account.incomingServer?.hostname == "imap.qq.com")
        #expect(account.incomingServer?.port == 993)
        #expect(account.incomingServer?.username == "user@qq.com")
        #expect(account.outgoingServer?.hostname == "smtp.qq.com")
        #expect(account.outgoingServer?.port == 465)
        #expect(account.outgoingServer?.connectionSecurity == .tls)
    }

    @Test func makeAccount_usesLocalPartForICloudIncoming() throws {
        let account: Account = try #require(
            ProviderPreset.icloud.makeAccount(email: "user@icloud.com", label: "", outgoingPassword: "pw")
        )
        #expect(account.incomingServer?.username == "user")
        #expect(account.outgoingServer?.username == "user@icloud.com")
        #expect(account.outgoingServer?.port == 587)
        #expect(account.outgoingServer?.connectionSecurity == .startTLS)
    }

    @Test func makeAccount_usesPOP3ForNSFOCUSExternal() throws {
        let account: Account = try #require(
            ProviderPreset.nsfocus.makeAccount(
                email: "user@nsfocus.com",
                label: "",
                incomingPassword: "incoming",
                outgoingPassword: "outgoing"
            )
        )
        #expect(account.incomingServer?.serverProtocol == .pop3)
        #expect(account.incomingServer?.hostname == "mail.nsfocus.com")
        #expect(account.incomingServer?.port == 995)
        #expect(account.incomingServer?.username == "user")
        #expect(account.outgoingServer?.hostname == "mail.nsfocus.com")
        #expect(account.outgoingServer?.port == 465)
        #expect(account.outgoingServer?.connectionSecurity == .tls)
    }

    @Test func makeAccount_usesFullAddressAndPort25ForNSFOCUSInternal() throws {
        let account: Account = try #require(
            ProviderPreset.nsfocus.makeAccount(
                email: "user@intra.nsfocus.com",
                label: "",
                outgoingPassword: "pw"
            )
        )
        #expect(account.incomingServer?.serverProtocol == .pop3)
        #expect(account.incomingServer?.username == "user@intra.nsfocus.com")
        #expect(account.outgoingServer?.username == "user@intra.nsfocus.com")
        #expect(account.outgoingServer?.port == 25)
        let outgoing: Server = try #require(account.outgoingServer)
        #expect(outgoing.connectionSecurity == .none)
    }
}
