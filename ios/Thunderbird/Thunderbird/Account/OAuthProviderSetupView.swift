// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Account
import SwiftUI

/// Signs in to an OAuth2 provider and saves the account.
struct OAuthProviderSetupView: View {
    /// - Parameters:
    ///   - provider: Preset the account was created with.
    ///   - account: The account to sign in; its authorization is replaced with the provider's tokens.
    ///   - isPresented: Binding to the presenting sheet; set to `false` when the account is saved.
    init(_ provider: ProviderPreset, account: Account, isPresented: Binding<Bool>) {
        self.provider = provider
        _account = State(initialValue: account)
        _isPresented = isPresented
    }

    @Environment(AccountManager.self) private var accountManager
    @Environment(\.dismiss) private var dismiss
    @Binding private var isPresented: Bool
    private let provider: ProviderPreset
    @State private var account: Account
    @State private var error: Error?

    /// Save the account once it has tokens, then close the setup flow.
    private func save() {
        guard case .oauth = account.authorization else { return }
        accountManager.set(account)
        isPresented = false
        dismiss()
    }

    // MARK: View
    var body: some View {
        Form {
            Section {
                OAuthButton($account, error: $error) {
                    save()
                }
            } footer: {
                if provider.oauthClientNeedsRegistration {
                    Text("oauth_client_registration_needed")
                }
            }
            if let error {
                Section {
                    Text(error.localizedDescription)
                        .foregroundStyle(.red)
                }
            }
        }
        .navigationTitle(LocalizedStringKey(provider.titleKey))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}
