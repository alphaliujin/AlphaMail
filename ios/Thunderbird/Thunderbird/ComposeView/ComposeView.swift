// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Account
import Core
import SwiftUI

/// Compose and send a plain-text message.
struct ComposeView: View {
    /// - Parameter email: Existing message to reply to or forward. Its subject and addresses prefill the draft.
    init(email: Email? = nil) {
        _draft = State(initialValue: ComposeDraft(email))
    }

    @Environment(AccountManager.self) private var accountManager
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ComposeDraft
    @State private var isSending: Bool = false
    @State private var didSend: Bool = false
    @State private var errorMessage: String?

    /// The account the message is sent from.
    private var selectedAccount: Account? {
        accountManager.allAccounts.first { $0.id == draft.accountID } ?? accountManager.allAccounts.first
    }

    /// Whether the send button is enabled.
    private var canSend: Bool {
        selectedAccount != nil && !draft.to.isEmpty && !isSending
    }

    /// Build the message and send it through the account's SMTP server.
    private func send() async {
        guard let account: Account = selectedAccount else { return }
        guard case .basic = account.authorization else {
            errorMessage = ComposeDraftError.noPassword.errorDescription
            return
        }
        isSending = true
        defer { isSending = false }
        do {
            let email: OutgoingEmail = try draft.outgoingEmail(account: account)
            try await account.smtpClient().send(email)
            didSend = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: View
    var body: some View {
        Form {
            Section {
                Picker("from_header", selection: $draft.accountID) {
                    ForEach(accountManager.allAccounts) { account in
                        Text(account.name)
                            .tag(Optional(account.id))
                    }
                }
                MultiAddressBar("to_header", $draft.to)
                MultiAddressBar("cc_header", $draft.cc)
                MultiAddressBar("bcc_header", $draft.bcc)
                TextField("subject_header", text: $draft.subject)
            }
            Section {
                TextEditor(text: $draft.body)
                    .frame(minHeight: 220)
            }
        }
        .navigationTitle("compose_title")
        .toolbar {
            ToolbarItem(placement: .trailing) {
                Button(action: {
                    Task { await send() }
                }) {
                    if isSending {
                        ProgressView()
                    } else {
                        Image(systemName: "paperplane.fill")
                    }
                }
                .disabled(!canSend)
                .accessibilityLabel(Text("send_button"))
            }
        }
        .onAppear {
            if draft.accountID == nil {
                draft.accountID = accountManager.allAccounts.first?.id
            }
        }
        .alert("compose_sent_title", isPresented: $didSend) {
            Button("done_button") {
                dismiss()
            }
        }
        .alert(
            "compose_failed_title",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button("done_button") {}
        } message: {
            Text(errorMessage ?? "")
        }
    }
}

private extension ToolbarItemPlacement {
    static var trailing: Self {
        #if os(iOS)
        .topBarTrailing
        #else
        .automatic
        #endif
    }
}
