// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Account
import Autoconfiguration
import Foundation

/// One mail domain offered by a provider, with the server hosts that serve it.
struct ProviderDomain: Identifiable, Hashable, Sendable {
    let domain: String
    let incomingHost: String
    let outgoingHost: String

    var id: String { domain }
}

/// Built-in provider presets offered by the AlphaMail account hub.
enum ProviderPreset: String, CaseIterable, Identifiable, Hashable {
    case nsfocus
    case qq
    case icloud
    case netease
    case chinaMobile
    case chinaTelecom
    case chinaUnicom
    case sina
    case sohu
    case aliyun
    case gmail
    case microsoft

    var id: String { rawValue }

    /// The mail domains the provider offers, or `nil` when it has a single domain and the address is entered in full.
    var domains: [ProviderDomain]? {
        switch self {
        case .nsfocus:
            [
                ProviderDomain(domain: "@nsfocus.com", incomingHost: "mail.nsfocus.com", outgoingHost: "mail.nsfocus.com"),
                ProviderDomain(domain: "@intra.nsfocus.com", incomingHost: "mail.nsfocus.com", outgoingHost: "mail.nsfocus.com")
            ]
        case .qq:
            ["@qq.com", "@foxmail.com", "@vip.qq.com"].map {
                ProviderDomain(domain: $0, incomingHost: "imap.qq.com", outgoingHost: "smtp.qq.com")
            }
        case .icloud:
            ["@icloud.com", "@me.com"].map {
                ProviderDomain(domain: $0, incomingHost: "imap.mail.me.com", outgoingHost: "smtp.mail.me.com")
            }
        case .netease:
            [
                ProviderDomain(domain: "@163.com", incomingHost: "imap.163.com", outgoingHost: "smtp.163.com"),
                ProviderDomain(domain: "@126.com", incomingHost: "imap.126.com", outgoingHost: "smtp.126.com"),
                ProviderDomain(domain: "@yeah.net", incomingHost: "imap.yeah.net", outgoingHost: "smtp.yeah.net")
            ]
        case .gmail:
            [ProviderDomain(domain: "@gmail.com", incomingHost: "imap.gmail.com", outgoingHost: "smtp.gmail.com")]
        case .microsoft:
            ["@outlook.com", "@hotmail.com"].map {
                ProviderDomain(domain: $0, incomingHost: "outlook.office365.com", outgoingHost: "smtp-mail.outlook.com")
            }
        case .chinaMobile, .chinaTelecom, .chinaUnicom, .sina, .sohu, .aliyun:
            nil
        }
    }

    /// Whether the provider signs in through OAuth2 instead of a password.
    var requiresOAuth: Bool {
        switch self {
        case .gmail, .microsoft: true
        default: false
        }
    }

    /// Whether the provider's OAuth2 client ID is still Thunderbird's own, which doesn't accept AlphaMail's redirect
    /// URI, so sign-in can't finish until a client registered for this app is set in Info.plist.
    var oauthClientNeedsRegistration: Bool {
        switch self {
        case .gmail: OAuth2.Configuration.google.clientID == OAuth2.Configuration.googleBuiltInClientID
        case .microsoft: OAuth2.Configuration.microsoft.clientID == OAuth2.Configuration.microsoftBuiltInClientID
        default: false
        }
    }

    /// Whether the provider can be added. OAuth2 providers need a client ID registered for this app's redirect URI.
    var isAvailable: Bool { canStartOAuth }

    /// Whether OAuth2 sign-in can finish for this provider.
    var canStartOAuth: Bool { !requiresOAuth || !oauthClientNeedsRegistration }

    /// Localization key for the provider name.
    var titleKey: String {
        switch self {
        case .nsfocus: "provider_nsfocus_name"
        case .qq: "provider_qq_name"
        case .icloud: "provider_icloud_name"
        case .netease: "provider_netease_name"
        case .chinaMobile: "provider_china_mobile_name"
        case .chinaTelecom: "provider_china_telecom_name"
        case .chinaUnicom: "provider_china_unicom_name"
        case .sina: "provider_sina_name"
        case .sohu: "provider_sohu_name"
        case .aliyun: "provider_aliyun_name"
        case .gmail: "provider_gmail_name"
        case .microsoft: "provider_microsoft_name"
        }
    }

    /// Localization key for the protocol shown under the provider name.
    var subtitleKey: String {
        switch self {
        case .nsfocus: "provider_nsfocus_subtitle"
        default: "provider_subtitle_imap"
        }
    }

    /// Localization key for the password guidance, when the provider needs one.
    var passwordHintKey: String? {
        switch self {
        case .qq: "provider_qq_password_hint"
        case .icloud: "provider_icloud_password_hint"
        case .netease: "provider_netease_password_hint"
        case .chinaMobile, .chinaTelecom, .chinaUnicom, .sina, .sohu: "provider_code_password_hint"
        case .aliyun: "provider_aliyun_password_hint"
        case .gmail, .microsoft: "provider_oauth_password_hint"
        case .nsfocus: nil
        }
    }

    /// Placeholder for the email field.
    var emailPlaceholder: String {
        switch self {
        case .nsfocus: "you@nsfocus.com"
        case .qq: "you@qq.com"
        case .icloud: "you@icloud.com"
        case .netease: "you@163.com"
        case .chinaMobile: "you@139.com"
        case .chinaTelecom: "you@189.cn"
        case .chinaUnicom: "you@wo.cn"
        case .sina: "you@sina.com"
        case .sohu: "you@sohu.com"
        case .aliyun: "you@aliyun.com"
        case .gmail: "you@gmail.com"
        case .microsoft: "you@outlook.com"
        }
    }

    /// Make an account with this provider's servers.
    ///
    /// - Parameters:
    ///   - email: Full email address.
    ///   - label: Optional display name for the identity.
    ///   - incomingPassword: Password for the incoming server. NSFOCUS external mail can use a different one from
    ///     the outgoing password; empty means use the outgoing password.
    ///   - outgoingPassword: Password for the outgoing server. Ignored for providers that sign in with OAuth2.
    ///   - incomingPort: Port for the incoming server. The NSFOCUS external preset checks 996 before 995 without signing in.
    /// - Returns: The configured account.
    func makeAccount(
        email: String,
        label: String,
        incomingPassword: String = "",
        outgoingPassword: String = "",
        incomingPort: Int = 995,
        deletePolicy: DeletePolicy = .never,
        savesIncomingPassword: Bool = true
    ) -> Account? {
        if self == .nsfocus {
            return makeNSFOCUSAccount(
                email: email,
                label: label,
                incomingPassword: incomingPassword,
                outgoingPassword: outgoingPassword,
                incomingPort: incomingPort,
                deletePolicy: deletePolicy,
                savesIncomingPassword: savesIncomingPassword
            )
        }
        let address: EmailAddress = EmailAddress(email)
        var account: Account = Account(address)
        account.deletePolicy = deletePolicy
        account.savesIncomingPassword = savesIncomingPassword ? nil : false
        account.identities = [EmailAddress(email, label: label)]
        account.name = address.value
        let hosts: ProviderDomain? = domains?.first { address.value.lowercased().hasSuffix($0.domain) }
        account.servers = [
            incoming.server(.imap, for: address, hosts: hosts),
            outgoing.server(.smtp, for: address, hosts: hosts)
        ]
        if requiresOAuth {
            account.authenticationType = .oauth2
        } else {
            account.authorization = .basic(user: address.value, password: outgoingPassword)
            account.incomingAuthorization = .basic(user: address.value, password: outgoingPassword)
            account.outgoingAuthorization = .basic(user: address.value, password: outgoingPassword)
        }
        return account
    }

    private func makeNSFOCUSAccount(
        email: String,
        label: String,
        incomingPassword: String,
        outgoingPassword: String,
        incomingPort: Int,
        deletePolicy: DeletePolicy,
        savesIncomingPassword: Bool
    ) -> Account {
        let address: EmailAddress = EmailAddress(email)
        let isInternal: Bool = address.value.lowercased().hasSuffix("@intra.nsfocus.com")
        let username: String = isInternal ? address.value : (address.local ?? address.value)
        var account: Account = Account(address)
        account.deletePolicy = deletePolicy
        account.savesIncomingPassword = savesIncomingPassword ? nil : false
        account.identities = [EmailAddress(email, label: label)]
        account.name = NSLocalizedString(
            isInternal ? "provider_nsfocus_internal_account" : "provider_nsfocus_external_account",
            comment: ""
        )
        account.servers = [
            Server(
                .pop3,
                connectionSecurity: .tls,
                authenticationType: .password,
                username: username,
                hostname: "mail.nsfocus.com",
                port: isInternal ? 995 : incomingPort
            ),
            Server(
                .smtp,
                connectionSecurity: .tls,
                authenticationType: .password,
                username: username,
                hostname: "mail.nsfocus.com",
                port: 465
            )
        ]
        account.authorization = .basic(user: address.value, password: outgoingPassword)
        account.outgoingAuthorization = .basic(user: address.value, password: outgoingPassword)
        let incomingPassword: String =
            isInternal
            ? outgoingPassword
            : (incomingPassword.isEmpty ? outgoingPassword : incomingPassword)
        account.incomingAuthorization = .basic(user: address.value, password: incomingPassword)
        return account
    }

    private var incoming: ServerPreset {
        switch self {
        case .nsfocus: ServerPreset(hostname: "mail.nsfocus.com", port: 995, security: .tls, username: .address)
        case .qq: ServerPreset(hostname: "imap.qq.com", port: 993, security: .tls, username: .address)
        case .icloud: ServerPreset(hostname: "imap.mail.me.com", port: 993, security: .tls, username: .localPart)
        case .netease: ServerPreset(hostname: "imap.163.com", port: 993, security: .tls, username: .address)
        case .chinaMobile: ServerPreset(hostname: "imap.139.com", port: 993, security: .tls, username: .address)
        case .chinaTelecom: ServerPreset(hostname: "imap.189.cn", port: 993, security: .tls, username: .address)
        case .chinaUnicom: ServerPreset(hostname: "imap.wo.cn", port: 993, security: .tls, username: .address)
        case .sina: ServerPreset(hostname: "imap.sina.com", port: 993, security: .tls, username: .address)
        case .sohu: ServerPreset(hostname: "imap.sohu.com", port: 993, security: .tls, username: .address)
        case .aliyun: ServerPreset(hostname: "imap.aliyun.com", port: 993, security: .tls, username: .address)
        case .gmail: ServerPreset(hostname: "imap.gmail.com", port: 993, security: .tls, username: .address)
        case .microsoft: ServerPreset(hostname: "outlook.office365.com", port: 993, security: .tls, username: .address)
        }
    }

    private var outgoing: ServerPreset {
        switch self {
        case .nsfocus: ServerPreset(hostname: "mail.nsfocus.com", port: 465, security: .tls, username: .address)
        case .qq: ServerPreset(hostname: "smtp.qq.com", port: 465, security: .tls, username: .address)
        case .icloud: ServerPreset(hostname: "smtp.mail.me.com", port: 587, security: .startTLS, username: .address)
        case .netease: ServerPreset(hostname: "smtp.163.com", port: 465, security: .tls, username: .address)
        case .chinaMobile: ServerPreset(hostname: "smtp.139.com", port: 465, security: .tls, username: .address)
        case .chinaTelecom: ServerPreset(hostname: "smtp.189.cn", port: 465, security: .tls, username: .address)
        case .chinaUnicom: ServerPreset(hostname: "smtp.wo.cn", port: 465, security: .tls, username: .address)
        case .sina: ServerPreset(hostname: "smtp.sina.com", port: 465, security: .tls, username: .address)
        case .sohu: ServerPreset(hostname: "smtp.sohu.com", port: 465, security: .tls, username: .address)
        case .aliyun: ServerPreset(hostname: "smtp.aliyun.com", port: 465, security: .tls, username: .address)
        case .gmail: ServerPreset(hostname: "smtp.gmail.com", port: 465, security: .tls, username: .address)
        case .microsoft: ServerPreset(hostname: "smtp-mail.outlook.com", port: 587, security: .startTLS, username: .address)
        }
    }
}

/// Host and credentials rule for one preset server.
private struct ServerPreset {
    enum Username {
        case address, localPart
    }

    let hostname: String
    let port: Int
    let security: Server.ConnectionSecurity
    let username: Username

    func server(_ serverProtocol: ServerProtocol, for address: EmailAddress, hosts: ProviderDomain?) -> Server {
        let user: String
        switch username {
        case .address: user = address.value
        case .localPart: user = address.local ?? address.value
        }
        let hostname: String =
            switch serverProtocol {
            case .imap, .pop3: hosts?.incomingHost ?? self.hostname
            case .smtp, .jmap: hosts?.outgoingHost ?? self.hostname
            }
        return Server(
            serverProtocol,
            connectionSecurity: security,
            authenticationType: .password,
            username: user,
            hostname: hostname,
            port: port
        )
    }
}
