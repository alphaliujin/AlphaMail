// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Account
import BoltUI
import SwiftUI

/// Provider choices shown when adding an account.
struct ProviderPickerView: View {
    /// - Parameter path: Navigation path for the account setup flow.
    init(_ path: Binding<NavigationPath>) {
        _path = path
    }

    @Binding private var path: NavigationPath

    private let columns: [GridItem] = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    // MARK: View
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(ProviderPreset.allCases) { provider in
                        if provider.isAvailable {
                            NavigationLink(value: provider) {
                                ProviderCard(provider)
                            }
                            .buttonStyle(.plain)
                        } else {
                            ProviderCard(provider)
                        }
                    }
                }
                VStack(spacing: 10) {
                    NavigationLink(value: AccountDestination.add) {
                        Text("provider_other_mailbox")
                            .padding(10)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    NavigationLink(value: AccountDestination.edit) {
                        Text("account_server_manual_configuration")
                    }
                    .font(.callout)
                }
            }
            .padding()
        }
        .navigationTitle("add_account_header")
    }
}

/// One provider tile in ``ProviderPickerView``.
private struct ProviderCard: View {
    init(_ provider: ProviderPreset) {
        self.provider = provider
    }

    private let provider: ProviderPreset

    // MARK: View
    var body: some View {
        VStack(spacing: 4) {
            Text(LocalizedStringKey(provider.titleKey))
                .font(.headline)
                .multilineTextAlignment(.center)
            Text(LocalizedStringKey(provider.isAvailable ? provider.subtitleKey : "oauth_client_registration_needed"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 84)
        .padding(8)
        .background {
            RoundedRectangle(cornerRadius: 14)
                .fill(.buttonFillOn)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(.gray.opacity(0.35), lineWidth: 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .opacity(provider.isAvailable ? 1.0 : 0.45)
    }
}

#Preview("Provider Picker") {
    @Previewable @State var path: NavigationPath = NavigationPath()

    NavigationStack(path: $path) {
        ProviderPickerView($path)
    }
}
