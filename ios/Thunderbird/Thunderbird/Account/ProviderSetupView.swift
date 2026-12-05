// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Account
import BoltUI
import SwiftUI

/// The mail domains of the NSFOCUS mail service.
enum NSFOCUSDomain: String, CaseIterable, Identifiable, Hashable {
    case external = "@nsfocus.com"
    case intra = "@intra.nsfocus.com"

    var id: String { rawValue }
}

/// How long POP3 messages stay on the server.
enum MailRetention: String, CaseIterable, Identifiable {
    case forever
    case days

    var id: String { rawValue }
}

/// Adds an account using a provider preset.
struct ProviderSetupView: View {
    /// - Parameters:
    ///   - provider: Preset to create the account with.
    ///   - isPresented: Binding to the presenting sheet; set to `false` when the account is saved.
    init(_ provider: ProviderPreset, isPresented: Binding<Bool> = .constant(false)) {
        self.provider = provider
        _isPresented = isPresented
        _selectedDomain = State(initialValue: provider.domains?.first?.domain ?? "")
    }

    @Environment(AccountManager.self) private var accountManager
    @Binding private var isPresented: Bool
    private let provider: ProviderPreset
    @State private var email: String = ""
    @State private var localPart: String = ""
    @State private var selectedDomain: String
    @State private var nsfocusAccount: String = ""
    @State private var nsfocusDomain: NSFOCUSDomain = .external
    @State private var label: String = ""
    @State private var incomingPassword: String = ""
    @State private var outgoingPassword: String = ""
    @State private var retention: MailRetention = .forever
    @State private var retentionDays: Int = 30
    @State private var saveIncomingPassword: Bool = true
    @State private var isSaving: Bool = false
    @State private var errorMessage: String?
    @State private var oauthAccount: Account?
    @State private var showOAuthSetup: Bool = false

    private var isNSFOCUS: Bool { provider == .nsfocus }
    private var isInternalNSFOCUS: Bool { isNSFOCUS && nsfocusDomain == .intra }
    private var hasDomainPicker: Bool { provider.domains != nil }
    private var fullEmail: String {
        if isNSFOCUS {
            return nsfocusAccount + nsfocusDomain.rawValue
        }
        if hasDomainPicker {
            return localPart + selectedDomain
        }
        return email
    }
    private var isDisabled: Bool {
        guard !isSaving, fullEmail.isEmailAddress else { return true }
        return !provider.requiresOAuth && outgoingPassword.isEmpty
    }

    /// Save the preset account, probing the NSFOCUS external incoming ports before dismissing.
    private func save() async {
        guard !isDisabled else { return }
        isSaving = true
        defer { isSaving = false }
        let address: String = fullEmail
        var incomingPort: Int = 995
        var incomingPasswordToUse: String = incomingPassword
        if isNSFOCUS && !isInternalNSFOCUS {
            let username: String = EmailAddress(address).local ?? address
            let candidate: String = incomingPassword.isEmpty ? outgoingPassword : incomingPassword
            async let preferredPort: POP3ProbeOutcome = POP3Probe.probe(
                hostname: "mail.nsfocus.com",
                port: 996,
                username: username,
                password: candidate
            )
            async let standardPort: POP3ProbeOutcome = POP3Probe.probe(
                hostname: "mail.nsfocus.com",
                port: 995,
                username: username,
                password: candidate
            )
            let (preferred, standard): (POP3ProbeOutcome, POP3ProbeOutcome) = await (preferredPort, standardPort)
            switch (preferred, standard) {
            case (.success, _):
                incomingPort = 996
            case (_, .success):
                incomingPort = 995
            case (.authenticationFailed, _), (_, .authenticationFailed):
                errorMessage = NSLocalizedString("provider_setup_failed_auth", comment: "")
                return
            default:
                errorMessage = NSLocalizedString("provider_setup_failed", comment: "")
                return
            }
            incomingPasswordToUse = candidate
        }
        guard
            let account: Account = provider.makeAccount(
                email: address,
                label: label,
                incomingPassword: incomingPasswordToUse,
                outgoingPassword: outgoingPassword,
                incomingPort: incomingPort,
                deletePolicy: retention == .forever ? .never : .after(days: retentionDays),
                savesIncomingPassword: saveIncomingPassword
            )
        else {
            return
        }
        accountManager.set(account)
        isPresented = false
    }

    /// Create the OAuth account from the entered address and open the provider's sign-in page.
    private func continueOAuth() {
        guard let account: Account = provider.makeAccount(email: fullEmail, label: label) else { return }
        oauthAccount = account
        showOAuthSetup = true
    }

    /// Move a pasted full address into the account field and domain picker.
    private func normalizeNSFOCUSAccount() {
        let value: String = nsfocusAccount.trimmingCharacters(in: .whitespaces)
        guard let at: String.Index = value.firstIndex(of: "@") else { return }
        guard let domain: NSFOCUSDomain = NSFOCUSDomain(rawValue: String(value[at...]).lowercased()) else { return }
        nsfocusDomain = domain
        nsfocusAccount = String(value[..<at])
    }

    /// Split a pasted full address into the local part and a domain the provider serves.
    private func normalizeDomainAddress() {
        let value: String = localPart.trimmingCharacters(in: .whitespaces)
        guard let at: String.Index = value.firstIndex(of: "@") else { return }
        let domain: String = String(value[at...]).lowercased()
        guard provider.domains?.contains(where: { $0.domain == domain }) == true else { return }
        selectedDomain = domain
        localPart = String(value[..<at])
    }

    // MARK: View
    var body: some View {
        Form {
            Section {
                if isNSFOCUS {
                    TextField("you", text: $nsfocusAccount)
                        .formInput("account_server_settings_email_value_label", isRequired: true)
                        .autoFormattingDisabled()
                        #if os(iOS)
                    .keyboardType(.emailAddress)
                    .submitLabel(.continue)
                        #endif
                        .onChange(of: nsfocusAccount) {
                            normalizeNSFOCUSAccount()
                        }
                    Picker("provider_nsfocus_domain_label", selection: $nsfocusDomain) {
                        ForEach(NSFOCUSDomain.allCases) { domain in
                            Text(domain.rawValue).tag(domain)
                        }
                    }
                    .pickerStyle(.segmented)
                    if nsfocusAccount.contains("@") {
                        Text("provider_nsfocus_local_part_hint")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                } else if hasDomainPicker {
                    TextField("you", text: $localPart)
                        .formInput("account_server_settings_email_value_label", isRequired: true)
                        .autoFormattingDisabled()
                        #if os(iOS)
                    .keyboardType(.emailAddress)
                    .submitLabel(.continue)
                        #endif
                        .onChange(of: localPart) {
                            normalizeDomainAddress()
                        }
                    Picker("provider_domain_label", selection: $selectedDomain) {
                        ForEach(provider.domains ?? []) { domain in
                            Text(domain.domain).tag(domain.domain)
                        }
                    }
                    .pickerStyle(.segmented)
                    if localPart.contains("@") {
                        Text("provider_local_part_hint")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                } else {
                    TextField(provider.emailPlaceholder, text: $email)
                        .formInput("account_server_settings_email_value_label", isRequired: true)
                        .autoFormattingDisabled()
                        #if os(iOS)
                    .keyboardType(.emailAddress)
                    .submitLabel(.continue)
                        #endif
                }
                TextField("Pat Example", text: $label)
                    .formInput("account_server_settings_email_label_label")
                    .autoFormattingDisabled()
            }
            Section {
                if provider.requiresOAuth {
                    if let hintKey: String = provider.passwordHintKey {
                        Text(LocalizedStringKey(hintKey))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        continueOAuth()
                    } label: {
                        Text("oauth_continue_button")
                    }
                    .disabled(!fullEmail.isEmailAddress)
                } else if isNSFOCUS && !isInternalNSFOCUS {
                    PasswordField("provider_outgoing_password_label", text: $outgoingPassword)
                        .formInput("provider_outgoing_password_label", isRequired: true)
                    PasswordField("provider_incoming_password_label", text: $incomingPassword)
                        .formInput("provider_incoming_password_label")
                    Toggle("save_incoming_password_label", isOn: $saveIncomingPassword)
                    Text("provider_nsfocus_external_hint")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if isNSFOCUS {
                    PasswordField("account_server_settings_authentication_password_cleartext", text: $outgoingPassword)
                        .formInput("account_server_settings_authentication_password_cleartext", isRequired: true)
                    Text("provider_nsfocus_internal_hint")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    PasswordField("account_server_settings_authentication_password_cleartext", text: $outgoingPassword)
                        .formInput("account_server_settings_authentication_password_cleartext", isRequired: true)
                    if let hintKey: String = provider.passwordHintKey {
                        Text(LocalizedStringKey(hintKey))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if isNSFOCUS {
                Section {
                    Picker("provider_retention_label", selection: $retention) {
                        Text("provider_retention_forever").tag(MailRetention.forever)
                        Text("provider_retention_days").tag(MailRetention.days)
                    }
                    .pickerStyle(.segmented)
                    if retention == .days {
                        Stepper(value: $retentionDays, in: 1...365) {
                            Text("\(retentionDays)")
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !provider.requiresOAuth {
                Button(action: {
                    Task { await save() }
                }) {
                    HStack {
                        if isSaving {
                            ProgressView()
                        }
                        Text("save_button")
                    }
                    .padding(5.5)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isDisabled)
                .padding()
            }
        }
        .navigationTitle(LocalizedStringKey(provider.titleKey))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .alert(
            "provider_setup_failed_title",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button("done_button") {}
        } message: {
            Text(errorMessage ?? "")
        }
        .navigationDestination(isPresented: $showOAuthSetup) {
            if let oauthAccount {
                OAuthProviderSetupView(provider, account: oauthAccount, isPresented: $isPresented)
            }
        }
    }
}

#Preview("Provider Setup") {
    @Previewable @State var accountManager: AccountManager = AccountManager()

    NavigationStack {
        ProviderSetupView(.qq)
            .environment(accountManager)
    }
}
