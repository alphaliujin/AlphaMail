// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Account
import SwiftUI

/// Per-account settings: display name, POP3 server retention, signature, password storage, and offline mail.
struct AccountPreferencesView: View {
    @Environment(AccountManager.self) private var accountManager
    @State private var account: Account
    @State private var name: String
    @State private var signature: String
    @State private var retention: MailRetention
    @State private var retentionDays: Int
    @State private var saveIncomingPassword: Bool
    @State private var storageUsage: Int = 0
    @State private var isConfirmingClearOfflineData: Bool = false

    init(_ account: Account) {
        _account = State(initialValue: account)
        _name = State(initialValue: account.name)
        _signature = State(initialValue: account.signature ?? "")
        _saveIncomingPassword = State(initialValue: account.incomingPasswordIsSaved)
        if case .after(let days) = account.deletePolicy {
            _retention = State(initialValue: .days)
            _retentionDays = State(initialValue: days)
        } else {
            _retention = State(initialValue: .forever)
            _retentionDays = State(initialValue: 30)
        }
    }

    private func save() {
        var updated: Account = account
        updated.name = name
        updated.signature = signature.isEmpty ? nil : signature
        if account.emailProtocol == .pop3 {
            updated.deletePolicy = retention == .forever ? .never : .after(days: retentionDays)
            updated.setIncomingPasswordPersistence(saved: saveIncomingPassword)
        }
        accountManager.set(updated)
        account = updated
    }

    private func refreshStorageUsage() async {
        guard let store: MailStore = try? account.mailStore else {
            storageUsage = 0
            return
        }
        storageUsage = (try? await store.storageUsage()) ?? 0
    }

    private func clearOfflineData() async {
        guard let store: MailStore = try? account.mailStore else { return }
        try? await store.clearAllContent()
        await refreshStorageUsage()
    }

    // MARK: View
    var body: some View {
        Form {
            Section {
                TextField("", text: $name)
                    .formInput("account_server_settings_name_label")
                    .autoFormattingDisabled()
            }
            Section("account_signature_label") {
                TextEditor(text: $signature)
                    .frame(minHeight: 100)
                    .autoFormattingDisabled()
            }
            if account.emailProtocol == .pop3 {
                Section("provider_retention_label") {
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
                    Toggle("save_incoming_password_label", isOn: $saveIncomingPassword)
                }
            }
            Section("offline_mail_heading") {
                Text(
                    String(
                        format: NSLocalizedString("offline_storage_usage", comment: ""),
                        ByteCountFormatter.string(fromByteCount: Int64(storageUsage), countStyle: .file)
                    )
                )
                Text("offline_sync_range")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("clear_offline_data_button", role: .destructive) {
                    isConfirmingClearOfflineData = true
                }
            }
        }
        .navigationTitle("account_preferences_title")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("save_button") {
                    save()
                }
            }
        }
        .task {
            await refreshStorageUsage()
        }
        .confirmationDialog(
            "clear_offline_data_confirm_title",
            isPresented: $isConfirmingClearOfflineData,
            titleVisibility: .visible
        ) {
            Button("clear_offline_data_button", role: .destructive) {
                Task {
                    await clearOfflineData()
                }
            }
            Button("cancel_button", role: .cancel) {}
        } message: {
            Text("clear_offline_data_confirm_message")
        }
    }
}
