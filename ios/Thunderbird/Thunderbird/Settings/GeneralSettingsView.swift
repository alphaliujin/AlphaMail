// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Account
import SwiftUI

/// The app's settings screen: the signed-in accounts, a way to add one, and a few miscellaneous links.
///
/// Reached from the drawer's Settings link (`DrawerView`). It lists every account in `AccountManager.allAccounts`, each
/// with a menu to sign it out, and links to ``ManualAccount`` to add another and to ``FeatureFlagDebugView``.
///
/// - Important: The "Sign out" menu item asks for confirmation, then calls `AccountManager.delete(_:)`, which removes
///   the account, its stored authorization and its local mail from the device.
/// - Important: "Add Account" opens the manual setup form, not the autoconfiguration sign-in flow.
/// - Note: "New Mail Notifications" requests notification permission when turned on; if permission is refused, the
///   switch turns itself back off and an alert explains how to allow notifications in Settings.
/// - Note: The "General Settings", "Miscellaneous", "Add Account" and "Feature Flags" titles have no entry in
///   `Localizable.strings`, so they show in English in every language.
///   `.navigationTitle("settings_header")` is applied to the `NavigationStack` itself rather than to the list inside
///   it, so it probably doesn't set the title (verify).
struct GeneralSettingsView: View {
    @Environment(AccountManager.self) private var accountManager: AccountManager
    @AppStorage(NewMailNotifier.enabledKey) private var newMailNotificationsEnabled: Bool = false
    @State private var showNotificationDeniedAlert: Bool = false
    @State private var pendingSignOut: Account?

    var body: some View {
        NavigationStack {
            List {
                Section("General Settings") {
                    Toggle("new_mail_notifications_label", isOn: $newMailNotificationsEnabled)
                        .onChange(of: newMailNotificationsEnabled) { _, enabled in
                            guard enabled else { return }
                            Task {
                                guard await !NewMailNotifier.shared.requestAuthorization() else { return }
                                newMailNotificationsEnabled = false
                                showNotificationDeniedAlert = true
                            }
                        }
                }
                Section("accounts_heading") {
                    ForEach(accountManager.allAccounts) { account in
                        HStack {
                            NavigationLink(destination: {
                                AccountPreferencesView(account)
                            }) {
                                Text(account.name)
                            }
                            .navigationLinkIndicatorVisibility(.hidden)
                            Spacer()
                            Menu {
                                Button(action: {
                                    pendingSignOut = account
                                }) {
                                    Text("account_sign_out_button")
                                }
                            } label: {
                                Label("options_button", systemImage: "ellipsis")
                                    .labelStyle(.iconOnly)
                                    .foregroundStyle(.black)
                            }.compositingGroup()

                        }
                    }
                    NavigationLink(destination: {
                        ManualAccount()
                    }) {
                        Label("Add Account", systemImage: "plus")
                    }.navigationLinkIndicatorVisibility(.hidden)
                }
                Section("Miscellaneous") {
                    NavigationLink("Feature Flags", destination: FeatureFlagDebugView())
                }
            }
        }.navigationTitle("settings_header")
            .alert("notification_permission_denied_title", isPresented: $showNotificationDeniedAlert) {
            } message: {
                Text("notification_permission_denied_message")
            }
            .confirmationDialog(
                Text("sign_out_title"),
                isPresented: Binding(
                    get: { pendingSignOut != nil },
                    set: { if !$0 { pendingSignOut = nil } }
                ),
                titleVisibility: .visible,
                presenting: pendingSignOut
            ) { account in
                Button(role: .destructive) {
                    pendingSignOut = nil
                    accountManager.delete(account)
                } label: {
                    Text("account_sign_out_button")
                }
                Button(role: .cancel) {} label: {
                    Text("cancel_button")
                }
            } message: { _ in
                Text("sign_out_message")
            }
    }
}
