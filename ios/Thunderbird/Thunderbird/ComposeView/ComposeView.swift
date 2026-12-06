// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Account
import Core
import SwiftUI
import UniformTypeIdentifiers

/// What a compose screen is for, which its navigation title names.
enum ComposeMode {
    case new
    case reply
    case forward
}

/// Compose and send a plain-text message.
struct ComposeView: View {
    /// - Parameters:
    ///   - email: Existing message to reply to or forward. Its subject and addresses prefill the draft.
    ///   - deletingDraft: A draft opened for editing; it's removed after the message is sent.
    ///   - mode: Whether this is a new message, a reply or a forward, for the title.
    init(email: Email? = nil, deletingDraft: Email? = nil, mode: ComposeMode = .new) {
        let draft: ComposeDraft = ComposeDraft(email)
        _draft = State(initialValue: draft)
        _showsCcBcc = State(initialValue: !draft.cc.isEmpty || !draft.bcc.isEmpty)
        _draftUID = State(initialValue: deletingDraft?.uid)
        self.deletingDraft = deletingDraft
        self.mode = mode
    }

    @Environment(AccountManager.self) private var accountManager
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ComposeDraft
    @State private var showsCcBcc: Bool
    @State private var richText: RichTextController = RichTextController()
    @State private var isSending: Bool = false
    @State private var isSavingDraft: Bool = false
    @State private var didSend: Bool = false
    @State private var didSaveDraft: Bool = false
    @State private var showLeavePrompt: Bool = false
    @State private var showFileImporter: Bool = false
    @State private var draftUID: UID?
    @State private var errorMessage: String?
    private let deletingDraft: Email?
    private let mode: ComposeMode

    /// The navigation title for the compose mode.
    private var titleKey: LocalizedStringKey {
        switch mode {
        case .new: "compose_title"
        case .reply: "compose_reply_title"
        case .forward: "compose_forward_title"
        }
    }

    /// The account the message is sent from.
    private var selectedAccount: Account? {
        accountManager.allAccounts.first { $0.id == draft.accountID } ?? accountManager.allAccounts.first
    }

    /// Whether the send button is enabled.
    private var canSend: Bool {
        selectedAccount != nil && !draft.to.isEmpty && !isSending
    }

    private var hasContent: Bool {
        !draft.to.isEmpty || !draft.cc.isEmpty || !draft.bcc.isEmpty || !draft.subject.isEmpty || !draft.body.isEmpty
            || !draft.attachments.isEmpty
    }

    /// The HTML the rich text editor edits, which stays empty until the view appears.
    private var bodyHTML: Binding<String> {
        Binding(
            get: { draft.bodyHTML ?? "" },
            set: { draft.bodyHTML = $0 }
        )
    }

    /// Show the selected account's signature below the editor.
    private func updateSignature() {
        draft.signature = selectedAccount?.signature ?? ""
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
            try? await account.saveSentCopy(email.rawMessage, metadata: draft.metadata)
            if let deletingDraft {
                try? await account.deleteDraft(deletingDraft)
            }
            didSend = true
        } catch {
            errorMessage = ComposeDraft.errorMessage(for: error)
        }
    }

    /// Save the current message to the Drafts mailbox.
    private func saveDraft() async {
        guard let account: Account = selectedAccount else { return }
        guard case .basic = account.authorization else {
            errorMessage = ComposeDraftError.noPassword.errorDescription
            return
        }
        isSavingDraft = true
        defer { isSavingDraft = false }
        do {
            let email: OutgoingEmail = try draft.outgoingEmail(account: account)
            _ = try await account.saveDraft(email.rawMessage, metadata: draft.metadata, replacing: draftUID)
            draftUID = nil  // The old draft has been replaced
            didSaveDraft = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func addAttachment(_ url: URL) {
        let accessed: Bool = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }
        do {
            let data: Data = try Data(contentsOf: url)
            guard data.count <= ComposeDraft.attachmentLimitBytes else {
                errorMessage = NSLocalizedString("compose_error_attachment_too_large", comment: "")
                return
            }
            draft.attachments.append(ComposeAttachment(filename: url.lastPathComponent, data: data))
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
                if showsCcBcc {
                    MultiAddressBar("cc_header", $draft.cc)
                    MultiAddressBar("bcc_header", $draft.bcc)
                } else {
                    Button("cc_bcc_button") {
                        showsCcBcc = true
                    }
                    .font(.footnote)
                }
                TextField("subject_header", text: $draft.subject)
            }
            Section {
                VStack(spacing: 0) {
                    HStack(spacing: 20) {
                        Button {
                            richText.toggleBold()
                        } label: {
                            Image(systemName: "bold")
                        }
                        .accessibilityLabel(Text("bold_button"))
                        Button {
                            richText.toggleItalic()
                        } label: {
                            Image(systemName: "italic")
                        }
                        .accessibilityLabel(Text("italic_button"))
                        Button {
                            richText.toggleUnderline()
                        } label: {
                            Image(systemName: "underline")
                        }
                        .accessibilityLabel(Text("underline_button"))
                        Spacer()
                    }
                    .padding(.vertical, 6)
                    Divider()
                    RichTextEditor(html: bodyHTML, plainText: $draft.body, controller: richText)
                        .frame(minHeight: 220)
                }
                if !draft.signature.isEmpty {
                    Divider()
                    Text(verbatim: "--\n\(draft.signature)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                ForEach(draft.attachments) { attachment in
                    HStack {
                        Image(systemName: "paperclip")
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading) {
                            Text(attachment.filename)
                                .lineLimit(1)
                            Text(attachment.sizeText)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            draft.attachments.removeAll { $0.id == attachment.id }
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .accessibilityLabel(Text("remove_attachment_button"))
                    }
                }
                Button {
                    showFileImporter = true
                } label: {
                    Label("add_attachment_button", systemImage: "paperclip")
                }
            } header: {
                Text("attachments_header")
            }
        }
        .navigationTitle(titleKey)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .leading) {
                Button {
                    if hasContent && !didSend {
                        showLeavePrompt = true
                    } else {
                        dismiss()
                    }
                } label: {
                    Image(systemName: "chevron.backward")
                }
                .accessibilityLabel(Text("back_button"))
            }
            ToolbarItem(placement: .trailing) {
                Button {
                    Task { await saveDraft() }
                } label: {
                    if isSavingDraft {
                        ProgressView()
                    } else {
                        Image(systemName: "square.and.arrow.down")
                    }
                }
                .disabled(isSending || selectedAccount == nil)
                .accessibilityLabel(Text("save_draft_button"))
            }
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
            if draft.bodyHTML == nil {
                draft.bodyHTML = draft.body.isEmpty ? "<p></p>" : "<p>\(ComposeDraft.htmlEscaped(draft.body))</p>"
            }
            updateSignature()
        }
        .onChange(of: draft.accountID) {
            updateSignature()
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.data],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                for url in urls {
                    addAttachment(url)
                }
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
        .confirmationDialog("compose_leave_title", isPresented: $showLeavePrompt) {
            Button("save_draft_button") {
                Task {
                    await saveDraft()
                    dismiss()
                }
            }
            Button("discard_button", role: .destructive) {
                dismiss()
            }
            Button("cancel_button", role: .cancel) {}
        }
        .alert("compose_sent_title", isPresented: $didSend) {
            Button("done_button") {
                dismiss()
            }
        }
        .alert("compose_draft_saved_title", isPresented: $didSaveDraft) {
            Button("done_button") {}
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
    static var leading: Self {
        #if os(iOS)
        .topBarLeading
        #else
        .automatic
        #endif
    }

    static var trailing: Self {
        #if os(iOS)
        .topBarTrailing
        #else
        .automatic
        #endif
    }
}
