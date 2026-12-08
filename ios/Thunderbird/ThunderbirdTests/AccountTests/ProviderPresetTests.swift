// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Account
import Autoconfiguration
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

    @Test func makeAccount_usesFullAddressAndEncryptedSMTPForNSFOCUSInternal() throws {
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
        #expect(account.outgoingServer?.port == 465)
        let outgoing: Server = try #require(account.outgoingServer)
        #expect(outgoing.connectionSecurity == .tls)
    }

    @Test func domains_qq_listsAllMailDomains() {
        #expect(ProviderPreset.qq.domains?.map(\.domain) == ["@qq.com", "@foxmail.com", "@vip.qq.com"])
        #expect(ProviderPreset.qq.domains?.allSatisfy { $0.incomingHost == "imap.qq.com" } == true)
        #expect(ProviderPreset.qq.domains?.allSatisfy { $0.outgoingHost == "smtp.qq.com" } == true)
    }

    @Test func domains_netease_listsAllMailDomains() {
        #expect(ProviderPreset.netease.domains?.map(\.domain) == ["@163.com", "@126.com", "@yeah.net"])
        #expect(ProviderPreset.netease.domains?.first { $0.domain == "@126.com" }?.incomingHost == "imap.126.com")
        #expect(ProviderPreset.netease.domains?.first { $0.domain == "@yeah.net" }?.outgoingHost == "smtp.yeah.net")
    }

    @Test func makeAccount_uses126Servers_for126Address() throws {
        let account: Account = try #require(
            ProviderPreset.netease.makeAccount(email: "user@126.com", label: "", outgoingPassword: "code")
        )
        #expect(account.incomingServer?.hostname == "imap.126.com")
        #expect(account.outgoingServer?.hostname == "smtp.126.com")
        #expect(account.incomingServer?.username == "user@126.com")
    }

    @Test func makeAccount_usesICloudServers_forMeAddress() throws {
        let account: Account = try #require(
            ProviderPreset.icloud.makeAccount(email: "user@me.com", label: "", outgoingPassword: "pw")
        )
        #expect(account.incomingServer?.hostname == "imap.mail.me.com")
        #expect(account.incomingServer?.username == "user")
        #expect(account.outgoingServer?.username == "user@me.com")
    }

    @Test func domains_areNil_forSingleDomainPresets() {
        #expect(ProviderPreset.chinaMobile.domains == nil)
        #expect(ProviderPreset.aliyun.domains == nil)
    }

    @Test func makeAccount_storesRetentionPolicy() throws {
        let account: Account = try #require(
            ProviderPreset.nsfocus.makeAccount(
                email: "user@nsfocus.com",
                label: "",
                outgoingPassword: "secret",
                deletePolicy: .after(days: 14)
            )
        )
        #expect(account.deletePolicy == .after(days: 14))
    }

    @Test func makeAccount_usesOAuthServers_forGmail() throws {
        let account: Account = try #require(
            ProviderPreset.gmail.makeAccount(email: "user@gmail.com", label: "User", outgoingPassword: "")
        )
        #expect(account.authenticationType == .oauth2)
        #expect(account.incomingServer?.hostname == "imap.gmail.com")
        #expect(account.incomingServer?.port == 993)
        #expect(account.outgoingServer?.hostname == "smtp.gmail.com")
        #expect(account.outgoingServer?.port == 465)
        #expect(account.outgoingServer?.connectionSecurity == .tls)
        #expect(account.authorization.password.isEmpty)
    }

    @Test func makeAccount_usesOAuthServers_forMicrosoft() throws {
        let account: Account = try #require(
            ProviderPreset.microsoft.makeAccount(email: "user@outlook.com", label: "", outgoingPassword: "")
        )
        #expect(account.authenticationType == .oauth2)
        #expect(account.incomingServer?.hostname == "outlook.office365.com")
        #expect(account.outgoingServer?.hostname == "smtp-mail.outlook.com")
        #expect(account.outgoingServer?.port == 587)
        #expect(account.outgoingServer?.connectionSecurity == .startTLS)
    }

    @Test func domains_microsoft_listsOutlookAndHotmail() {
        #expect(ProviderPreset.microsoft.domains?.map(\.domain) == ["@outlook.com", "@hotmail.com"])
    }

    @Test func defaultsToSavingIncomingPassword_isFalseForNSFOCUS() {
        #expect(ProviderSetupView.defaultsToSavingIncomingPassword(for: .nsfocus) == false)
    }

    @Test func defaultsToSavingIncomingPassword_isTrueForOtherProviders() {
        #expect(ProviderSetupView.defaultsToSavingIncomingPassword(for: .qq) == true)
        #expect(ProviderSetupView.defaultsToSavingIncomingPassword(for: .gmail) == true)
    }

    @Test func provider_gmailOAuthClientNotReady_disablesEntry() {
        let registered: Bool = OAuth2.Configuration.google.clientID != OAuth2.Configuration.googleBuiltInClientID

        #expect(ProviderPreset.gmail.canStartOAuth == registered)
        #expect(ProviderPreset.gmail.isAvailable == registered)
    }

    @Test func provider_passwordProvider_isAvailable() {
        #expect(ProviderPreset.qq.canStartOAuth)
        #expect(ProviderPreset.qq.isAvailable)
    }
}
