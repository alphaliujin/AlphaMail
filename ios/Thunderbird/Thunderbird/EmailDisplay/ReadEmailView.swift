// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import BoltUI
import Core
import SwiftUI
import WebKit
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// A full-screen reader for one email.
///
/// A real `Email` is shown with its subject and addresses, its HTML body in a `WebView`, and a toolbar of message
/// actions. It is reloaded from the selected account when the view appears, and opening it marks it read. A
/// placeholder `TempEmail` is shown with the subject, a `SenderView`, an `EmailBodyView`, and any attachments, plus a
/// toolbar of mockup actions.
///
/// - Important: In the `TempEmail` layout the toolbar and menu buttons do nothing, or just show an alert titled with
///   the action's name, except the reply, reply all, forward, and edit as new links, which open `ComposeView`.
struct ReadEmailView: View {
    init(_ temptEmail: TempEmail) {
        self.tempEmail = temptEmail
        email = nil
    }

    init(_ email: Email) {
        self.email = email
        tempEmail = nil
    }

    @Environment(AccountManager.self) private var accountManager: AccountManager
    @Environment(MailboxSelection.self) private var selection: MailboxSelection
    @Environment(UnifiedMailboxManager.self) private var unifiedMailboxManager: UnifiedMailboxManager
    @Environment(MailboxSyncModel.self) private var syncModel: MailboxSyncModel
    @Environment(\.dismiss) private var dismiss
    @State private var isRefreshing: Bool = false
    @State private var email: Email?
    @State private var error: Error?
    @State private var pendingDelete: Email?
    @State private var remoteContentMessageID: String?
    @State private var renderCache: HTMLRenderCache = HTMLRenderCache()
    private let tempEmail: TempEmail?

    private var account: Account? {
        if let accountID: UUID = selection.accountID,
            let account: Account = accountManager.account(for: accountID)
        {
            return account
        }
        return accountManager.allAccounts.first
    }

    /// Reload the email from the selected account, keeping the current copy if the reload fails or there is no
    /// account. Opening the reader marks the message read.
    ///
    /// A cached body-only message is shown first; when it has attachments, its complete form is fetched on demand so
    /// the reader re-renders with real attachment rows once the upgrade lands.
    private func refresh(markRead: Bool = true) async {
        guard let account, let email else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        if let reloaded: Email = try? await account.email(email) {
            self.email = reloaded
        }
        if self.email?.hasUncachedAttachments == true,
            let upgraded: Email = await syncModel.upgradeCachedContent(self.email!, account: account)
        {
            self.email = upgraded
        }
        if markRead, let current: Email = self.email, !current.flags.contains(.seen) {
            try? await account.setRead(true, on: current)
            self.email?.flags.insert(.seen)
        }
    }

    private func perform(_ action: (Account) async throws -> Void) async {
        guard let account else { return }
        do {
            try await action(account)
            await refresh(markRead: false)
        } catch is CancellationError {
        } catch {
            self.error = AccountError(error) ?? error
        }
    }

    private func delete(_ email: Email) async {
        await perform { account in
            try await account.delete(email)
        }
        dismiss()
    }

    private func isDeletePermanent(_ email: Email) -> Bool {
        guard let account else { return false }
        let mailboxes: [Mailbox] = unifiedMailboxManager.mailboxManager(for: account)?.mailboxes ?? []
        return EmailActionAvailability(
            protocol: account.emailProtocol,
            roles: Set(mailboxes.compactMap(\.role)),
            trashMailboxName: mailboxes.first { $0.role == .trash }?.name
        ).isPermanentDelete(of: email.mailboxName)
    }

    private func attachments(of email: Email) -> [EmailAttachment] {
        (email.body?.attachments ?? []).filter { AttachmentInfo($0).isAttachment }
    }

    var body: some View {
        Group {
            if let email {
                VStack(alignment: .leading, spacing: 0) {
                    RealEmailHeaderView(email: email)
                    Divider()
                    if !attachments(of: email).isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("attachments_header")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            ForEach(Array(attachments(of: email).enumerated()), id: \.offset) { item in
                                AttachmentRowView(attachment: item.element)
                            }
                        }
                        .padding()
                        Divider()
                    } else if email.hasUncachedAttachments {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("attachments_header")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            UncachedAttachmentRow {
                                Task { await refresh(markRead: false) }
                            }
                        }
                        .padding()
                        Divider()
                    }
                    if remoteContentMessageID != email.id,
                        let bodyHTML: String = email.body?.html(.none),
                        EmailHTML.hasRemoteContent(bodyHTML)
                    {
                        Button("show_remote_content_button") {
                            remoteContentMessageID = email.id
                        }
                        .padding()
                        Divider()
                    }
                    WebView(
                        htmlString: renderCache.document(
                            id: email.id,
                            allowRemote: remoteContentMessageID == email.id,
                            body: email.body
                        )
                    )
                }
                .toolbar { realEmailToolbar(email) }
                .task {
                    unifiedMailboxManager.update(accounts: accountManager.allAccounts)
                    await refresh()
                }
            } else if let tempEmail {
                VStack(alignment: .leading, spacing: 20) {
                    HStack {
                        Text(tempEmail.headerText)
                            .font(.title3)
                        Spacer()
                        if tempEmail.attachments != nil {
                            Image(systemName: "paperclip").font(.caption)
                        }
                    }
                    ScrollView {
                        VStack(alignment: .leading) {
                            SenderView(email: tempEmail)
                            EmailBodyView(html: tempEmail.bodyText, editable: false)
                            if tempEmail.attachments != nil {
                                AttachmentBlockView(tempEmail.attachments)
                            }
                        }
                    }
                }
                .padding()
                .toolbar {
                    ToolbarItem(placement: .trailing) {
                        Button(action: {
                            AlertManager.shared.showAlert = true
                            AlertManager.shared.alertTitle = "Archive"
                        }) {
                            Image(systemName: "archivebox")
                                .foregroundStyle(.foreground)
                        }
                    }
                    ToolbarItem(placement: .trailing) {
                        Menu {
                            Button(
                                "delete_button",
                                action: {

                                })
                            Button(
                                "archive_button",
                                action: {

                                })
                            Button(
                                "mark_read_button",
                                action: {

                                })
                            Button(
                                "mark_spam_button",
                                action: {

                                })
                            Button(
                                "flag_button",
                                action: {

                                })
                            Button(
                                "mute_button",
                                action: {

                                })
                            if tempEmail.pinned {
                                Button(
                                    "unpin_button",
                                    action: {

                                    })
                            } else {
                                Button(
                                    "pin_button",
                                    action: {

                                    })
                            }

                            Button(
                                "move_button",
                                action: {

                                })

                        } label: {
                            Label("options_button", systemImage: "ellipsis")
                        }
                    }
                    ToolbarItem(placement: .bottom) {
                        NavigationLink {
                            ComposeView(email: tempEmail.asEmail().asReply(all: false))
                        } label: {
                            Image(systemName: "arrowshape.turn.up.left")
                                .foregroundStyle(.foreground)
                        }
                    }
                    ToolbarItem(placement: .bottom) {
                        NavigationLink {
                            ComposeView(email: tempEmail.asEmail().asReply(all: true))
                        } label: {
                            Image(systemName: "arrowshape.turn.up.left.2")
                                .foregroundStyle(.foreground)
                        }
                    }
                    ToolbarItem(placement: .bottom) {
                        Button(action: {
                            AlertManager.shared.showAlert = true
                            AlertManager.shared.alertTitle = "Trash"
                        }) {
                            Image(systemName: "trash")
                                .foregroundStyle(.foreground)
                        }
                    }
                    ToolbarItem(placement: .bottom) {
                        NavigationLink {
                            ComposeView(email: tempEmail.asEmail())
                        } label: {
                            Image(systemName: "arrowshape.turn.up.right")
                                .foregroundStyle(.foreground)
                        }
                    }
                    ToolbarItem(placement: .bottom) {
                        Button(action: {
                            AlertManager.shared.showAlert = true
                            AlertManager.shared.alertTitle = "More"
                        }) {
                            Label("options_button", systemImage: "ellipsis")
                        }
                    }
                }
            }
        }
        .error($error)
        .confirmationDialog(
            Text("delete_permanent_title"),
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { email in
            Button(role: .destructive) {
                pendingDelete = nil
                Task { await delete(email) }
            } label: {
                Text("delete_button")
            }
            Button(role: .cancel) {} label: {
                Text("cancel_button")
            }
        } message: { _ in
            Text("delete_permanent_message")
        }
    }

    @ToolbarContentBuilder private func realEmailToolbar(_ email: Email) -> some ToolbarContent {
        ToolbarItemGroup(placement: .bottom) {
            NavigationLink {
                ComposeView(email: email.asReply(all: false), mode: .reply)
            } label: {
                Image(systemName: "arrowshape.turn.up.left")
            }
            .accessibilityLabel(Text("reply_button"))

            NavigationLink {
                ComposeView(email: email.asForward(), mode: .forward)
            } label: {
                Image(systemName: "arrowshape.turn.up.right")
            }
            .accessibilityLabel(Text("forward_button"))

            Button {
                if isDeletePermanent(email) {
                    pendingDelete = email
                } else {
                    Task { await delete(email) }
                }
            } label: {
                Image(systemName: "trash")
            }
            .accessibilityLabel(Text("delete_button"))
        }
    }
}

/// A placeholder attachment row for a message whose attachments were not downloaded, so viewing them needs a
/// network connection. Tapping it retries the download.
private struct UncachedAttachmentRow: View {
    let retry: () -> Void

    var body: some View {
        Button(action: retry) {
            HStack {
                Image(systemName: "paperclip")
                    .frame(width: 28)
                    .foregroundStyle(.secondary)
                Text("attachment_needs_network")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
        .buttonStyle(.plain)
    }
}

/// The subject, sender, recipients and date shown above a real email's body.
private struct RealEmailHeaderView: View {
    let email: Email

    private var senderText: String {
        email.from.first?.addresses.first?.description ?? email.sender.first?.addresses.first?.description ?? ""
    }

    private var recipientText: String {
        email.to.first?.addresses.first?.description ?? ""
    }

    private var copiedCount: Int {
        email.cc.reduce(0) { $0 + $1.addresses.count }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(email.subject ?? "")
                .font(.title3)
                .fontWeight(.semibold)
            HStack {
                Text(senderText)
                    .font(.subheadline)
                Spacer()
                Text(email.sent ?? email.received ?? Date(), style: .date)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Text("To: \(recipientText)")
                if copiedCount > 0 {
                    Text("+\(copiedCount)")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding()
    }
}

/// A labeled list of an email's attachments.
///
/// - Important: Every attachment shows the same placeholder icon, file name, and size; nothing is read from the data.
struct AttachmentBlockView: View {
    init(_ attachments: [Data]) {
        self.attachments = attachments
    }

    private var attachments: [Data]

    var body: some View {
        VStack(alignment: .leading) {
            Text("^[\(attachments.count) attachment](inflect: true)")
                .font(.footnote)
            ForEach(attachments, id: \.self) { _ in
                SingleAttachment()
            }
        }
    }
}

/// A row for one attachment: an icon, a file name, and a size.
///
/// - Important: A placeholder. It always shows "rockFlying.png" and "1.78 MB".
struct SingleAttachment: View {
    init() {
        //Do Stuff
    }

    var body: some View {
        HStack {
            Image(systemName: "photo")
                .resizable()
                .frame(width: 56, height: 44)
                .foregroundStyle(.gray)
            VStack(alignment: .leading) {
                Text("rockFlying.png")
                Text("1.78 MB")
            }.font(.footnote)
        }
    }
}

#if os(macOS)
/// A web view that renders an HTML string, wrapping `WKWebView` for macOS.
///
/// The string reloads whenever the view updates, with no base URL.
struct WebView: NSViewRepresentable {
    let htmlString: String

    // MARK: NSViewRepresentable
    func makeCoordinator() -> WebViewCoordinator {
        WebViewCoordinator()
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        context.coordinator.load(htmlString, in: view)
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration: WKWebViewConfiguration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view: WKWebView = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        return view
    }
}
#elseif os(iOS)
/// A web view that renders an HTML string, wrapping `WKWebView` for iOS.
///
/// The string reloads whenever the view updates, with no base URL.
struct WebView: UIViewRepresentable {
    let htmlString: String

    // MARK: UIViewRepresentable
    func makeCoordinator() -> WebViewCoordinator {
        WebViewCoordinator()
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        context.coordinator.load(htmlString, in: view)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration: WKWebViewConfiguration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view: WKWebView = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        return view
    }
}
#endif

/// Keeps the web view on the message itself and opens links in the user's browser or mail app.
final class WebViewCoordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
    private var lastHTML: String?

    /// Loads `html` only when it differs from the last document, so unrelated state changes don't reload the reader.
    func load(_ html: String, in view: WKWebView) {
        guard html != lastHTML else {
            return
        }
        lastHTML = html
        view.loadHTMLString(html, baseURL: nil)
    }

    // MARK: WKNavigationDelegate
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        guard let url: URL = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        let scheme: String = url.scheme?.lowercased() ?? ""
        guard scheme == "about" || scheme == "data" else {
            decisionHandler(.cancel)
            if navigationAction.navigationType == .linkActivated, EmailHTML.isAllowedLink(url) {
                openExternally(url)
            }
            return
        }
        decisionHandler(.allow)
    }

    // MARK: WKUIDelegate
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.navigationType == .linkActivated,
            let url: URL = navigationAction.request.url,
            EmailHTML.isAllowedLink(url)
        {
            openExternally(url)
        }
        return nil
    }
}

@MainActor
private func openExternally(_ url: URL) {
    #if os(iOS)
    UIApplication.shared.open(url)
    #elseif os(macOS)
    NSWorkspace.shared.open(url)
    #endif
}

/// The header of a placeholder email: sender, primary recipient, date, and an actions menu.
///
/// Tapping the recipient line opens a sheet listing everyone on the email, grouped by from, sender, reply-to, to and
/// cc. Of the menu's items, only "Edit as new" does anything; it opens `ComposeView`.
///
/// - Note: With no `from` or `to` addresses, the sender or the recipient name is blank.
struct SenderView: View {
    init(email: TempEmail) {
        from = email.from
        sender = email.sender
        recipients = email.cc
        toText = email.to
        date = email.dateSent
        replyTo = email.reply
        fullEmail = email
    }
    private var from: [EmailAddress]
    private var sender: [EmailAddress]
    private var replyTo: [EmailAddress]
    private var recipients: [EmailAddress]
    private var toText: [EmailAddress]
    private var date: Date
    private var fullEmail: TempEmail
    @State private var showSenderRecipientInfo = false
    @State private var showEmailOptions = false

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                HStack {
                    Text(from.first?.value ?? "").font(.title3)
                }
                HStack {
                    Text("To: \(toText.first?.label ?? toText.first?.value ?? "")")
                    if recipients.count > 0 {
                        Text("+\(recipients.count)")
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.accent)
                .onTapGesture {
                    showSenderRecipientInfo = true
                }

            }
            Spacer()
            VStack(alignment: .trailing) {
                Text(date, style: .date)
                    .font(.footnote)
                    .padding(.bottom, 4)
                Menu {
                    Button(
                        "reply_button",
                        action: {

                        })
                    Button(
                        "reply_all_button",
                        action: {

                        })
                    Button(
                        "forward_button",
                        action: {

                        })
                    Button(
                        "forward_as_button",
                        action: {

                        })
                    Button(
                        "flag_button",
                        action: {

                        })
                    Button(
                        "delete_button",
                        action: {

                        })
                    Button(
                        "archive_button",
                        action: {

                        })
                    NavigationLink {
                        ComposeView(email: fullEmail.asEmail())
                    } label: {
                        Text("edit_as_new_button")
                    }

                } label: {
                    Label("options_button", systemImage: "ellipsis")
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.black)
                }
            }

        }
        .sheet(isPresented: $showSenderRecipientInfo) {
            VStack {
                Text(date.formatted(.dateTime.hour().minute().second().month(.abbreviated).day().year()))
                    .font(.caption2)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding([.top, .trailing])

                List {
                    Section(header: Text("from_header")) {
                        ForEach(from) { person in
                            ContactCellView(contact: person)
                        }
                    }.listRowSeparator(.hidden)

                    if !sender.isEmpty {
                        Section(header: Text("sender_header")) {
                            ForEach(sender) { person in
                                ContactCellView(contact: person)
                            }
                        }.listRowSeparator(.hidden)
                    }
                    if !replyTo.isEmpty {
                        Section(header: Text("reply_to_header")) {
                            ForEach(replyTo) { person in
                                ContactCellView(contact: person)
                            }
                        }.listRowSeparator(.hidden)
                    }
                    Section(header: Text("to_header")) {
                        ForEach(toText) { person in
                            ContactCellView(contact: person)
                        }
                        if !recipients.isEmpty {
                            ForEach(recipients) { person in
                                ContactCellView(contact: person)
                            }
                        }
                    }.listRowSeparator(.hidden)

                }
                #if os(iOS)
                .listSectionSpacing(.compact)
                #endif
            }
            .presentationDetents([.medium])

        }

    }
}

/// A row showing one email address: its label, if it has one, above the address.
struct ContactCellView: View {
    let contact: EmailAddress
    init(contact: EmailAddress) {
        self.contact = contact
    }
    var body: some View {
        HStack {
            //TODO: Avatar with initials/icon
            VStack(alignment: .leading) {
                if contact.label != nil { Text(contact.label!) }
                Text(contact.value)
            }.font(.caption)
            //TODO: button for interaction
        }
    }
}

#Preview {
    let tempEmail = TempEmail(
        from: [EmailAddress("sender1@test.com", label: "Sender1")],
        sender: [EmailAddress("sender1@test.com", label: "Sender1")],
        reply: [EmailAddress("sender1@test.com", label: "Sender1")],
        to: [EmailAddress("rheaThun@thundermail.com", label: "Rhea Thunderbird")],
        cc: [],
        bcc: [],
        headerText: "This is the subject line of the email",
        bodyText: """
            <!DOCTYPE html>
            <html style=3D"width: 100%;
            =09=09=09background-color: #fff;">

            <head>
                <meta charset=3D"UTF-8">
            </head>

            <body style=3D"width: 100%;
                             margin: 0;
                             padding: 0;
                             font-family: Helvetica, Arial, sans-serif;
                             font-size: 16px;
                             line-height: 19px;">
                <div style=3D"text-align: left; margin: 72px 0 24px 0; padding: 0 6%">
                    <img src=3D"https://cdn.zeplin.io/assets/webapp/img/emailAssets/log=
            oZeplin@96w.png" style=3D"width: 66px;">
                </div>
                <div style=3D"padding: 0 6%">
                    <p style=3D"margin: 0 0 48px 0;
            color: #574751; font-size: 36px; line-height: 42px; font-weight: 300;">Appr=
            oval requested</p>
                    <p style=3D"margin: 24px 0 0; color: #574751;">
                        Laurel has requested an approval from you for a group of screen=
            s.
                    </p>

                    <div style=3D"
                    margin: 48px 0;
                    width: 456px;
                    height: auto;
                    background-color: #f7f7f7;
                    padding: 24px;
                    overflow: hidden;
                    border-width: 1px;
                    border-radius: 4px;">
                        <div>
                            <div style=3D"display: flex; flex-wrap: wrap; height: 26px;=
            ">
                                <p style=3D"margin-top: 0;">
                                    <span style=3D"color: #554d56; font-weight: 600;">i=
            OS Alpha screens</span>
                                </p>
                                <div
                                    style=3D"display:flex; align-items: center; margin-=
            left: auto; margin-right: 0; background-color: #fff; border-radius: 40px; b=
            order: solid 1px #71717a26; padding: 3px 8px 3px 4px; box-sizing: border-bo=
            x; max-height: 26px;">
                                    <span
                                        style=3D"display: block; width: 17px; height: 1=
            7px; border-radius: 50%; background-color: #fec60b; margin-right: 6px;"></s=
            pan>
                                    <span
                                        style=3D"color: #3f3f46; font-size: 15px; font-=
            weight: 500; line-height: 20px; font-family: Roboto, Helvetica, Arial, sans=
            -serif;">Pending
                                        review</span>
                                </div>
                            </div>
                            <p style=3D"color: #979197;">
                                16 screens =E2=80=A2 7 PM UTC, Dec 3, 2025
                            </p>
                        </div>
                        <table style=3D"margin:16px 0 0; width: 456px; table-layout: fi=
            xed;">
                            <tr style=3D"display: flex; background-color: #edeced; marg=
            in-top: 8px; padding: 12px 16px;">
                                <td
                                    style=3D"color: #3f3f46; margin: 0; text-overflow: =
            ellipsis; overflow: hidden; white-space: nowrap;">
                                    manual set up combined</td>
                            </tr>
                            <tr style=3D"display: flex; background-color: #edeced; marg=
            in-top: 8px; padding: 12px 16px;">
                                <td
                                    style=3D"color: #3f3f46; margin: 0; text-overflow: =
            ellipsis; overflow: hidden; white-space: nowrap;">
                                    manual set up complete</td>
                            </tr>
                            <tr style=3D"display: flex; background-color: #edeced; marg=
            in-top: 8px; padding: 12px 16px;">
                                <td
                                    style=3D"color: #3f3f46; margin: 0; text-overflow: =
            ellipsis; overflow: hidden; white-space: nowrap;">
                                    manual set up protocol</td>
                            </tr>
                            <tr style=3D"display: flex; background-color: #edeced; marg=
            in-top: 8px; padding: 12px 16px;">
                                <td
                                    style=3D"color: #3f3f46; margin: 0; text-overflow: =
            ellipsis; overflow: hidden; white-space: nowrap;">
                                    lrg/WelcomeiOS_v01</td>
                            </tr>
                            <tr style=3D"display: flex; background-color: #edeced; marg=
            in-top: 8px; padding: 12px 16px;">
                                <td
                                    style=3D"color: #3f3f46; margin: 0; text-overflow: =
            ellipsis; overflow: hidden; white-space: nowrap;">
                                    manual set up complete (dark mode)</td>
                            </tr>
                            <tr style=3D"display: flex; background-color: #edeced; marg=
            in-top: 8px; padding: 12px 16px;">
                                <td
                                    style=3D"color: #3f3f46; margin: 0; text-overflow: =
            ellipsis; overflow: hidden; white-space: nowrap;">
                                    lrg/WelcomeiOS_v01 (dark mode)</td>
                            </tr>
                            <tr style=3D"display: flex; background-color: #edeced; marg=
            in-top: 8px; padding: 12px 16px;">
                                <td
                                    style=3D"color: #3f3f46; margin: 0; text-overflow: =
            ellipsis; overflow: hidden; white-space: nowrap;">
                                    manual set up combined (dark mode)</td>
                            </tr>
                            <tr style=3D"display: flex; background-color: #edeced; marg=
            in-top: 8px; padding: 12px 16px;">
                                <td
                                    style=3D"color: #3f3f46; margin: 0; text-overflow: =
            ellipsis; overflow: hidden; white-space: nowrap;">
                                    manual set up protocol (dark mode)</td>
                            </tr>
                            <tr style=3D"display: flex; background-color: #edeced; marg=
            in-top: 8px; padding: 12px 16px;">
                                <td
                                    style=3D"color: #3f3f46; margin: 0; text-overflow: =
            ellipsis; overflow: hidden; white-space: nowrap;">
                                    message-view-threaded v01</td>
                            </tr>
                            <tr style=3D"display: flex; background-color: #edeced; marg=
            in-top: 8px; padding: 12px 16px;">
                                <td
                                    style=3D"color: #3f3f46; margin: 0; text-overflow: =
            ellipsis; overflow: hidden; white-space: nowrap;">
                                    message-view v01</td>
                            </tr>
                            <tr style=3D"display: flex; background-color: #edeced; marg=
            in-top: 8px; padding: 12px 16px;">
                                <td
                                    style=3D"color: #3f3f46; margin: 0; text-overflow: =
            ellipsis; overflow: hidden; white-space: nowrap;">
                                    message-list-v01</td>
                            </tr>
                            <tr style=3D"display: flex; background-color: #edeced; marg=
            in-top: 8px; padding: 12px 16px;">
                                <td
                                    style=3D"color: #3f3f46; margin: 0; text-overflow: =
            ellipsis; overflow: hidden; white-space: nowrap;">
                                    account-drawer-v01</td>
                            </tr>
                            <tr style=3D"display: flex; background-color: #edeced; marg=
            in-top: 8px; padding: 12px 16px;">
                                <td
                                    style=3D"color: #3f3f46; margin: 0; text-overflow: =
            ellipsis; overflow: hidden; white-space: nowrap;">
                                    manual set up: email &amp; password</td>
                                <td style=3D"color: #71717a; margin: 0; white-space: no=
            wrap;">&nbsp;(with 2
                                    variants)</td>
                            </tr>
                            <tr style=3D"display: flex; background-color: #edeced; marg=
            in-top: 8px; padding: 12px 16px;">
                                <td
                                    style=3D"color: #3f3f46; margin: 0; text-overflow: =
            ellipsis; overflow: hidden; white-space: nowrap;">
                                    manual set up: email &amp; password</td>
                                <td style=3D"color: #71717a; margin: 0; white-space: no=
            wrap;">&nbsp;(with 2
                                    variants)</td>
                            </tr>
                        </table>
                    <div style=3D"margin: 24px 0px 0px 0px;">
                        <a href=3D"https://app.zeplin.io/project/66dd0f2b2fe8f1b63cda36=
            f1/screen/693082ba2d6d9960aa30f1fc/approval/69308e7ffe73eae3a622c2bc?aprid&=
            #x3D;68011de527d5e80e5879c010" style=3D"display: inline-block;
                                            text-decoration: none;
                                            text-align: center;
                                            font-weight: 500;
                                            color: #fff;
                                            line-height: 21px;
                                            background-color: #419bf9;
                                            padding: 8px 16px;
                                            border-radius: 4px;
                                            font-size: 18px">
                            Start review
                        </a>
                    </div>
                    </div>
                    <div style=3D"width: 456px; padding: 0 24px; margin-bottom: 12px;">
                        <img src=3D"https://cdn.zeplin.io/assets/webapp/img/emailAssets=
            /divider.png" alt=3D"divider" style=3D"display: block; margin: 0 auto;"/>
                    </div>
                    <p style=3D"margin-top: 36px;
                                        line-height: 17px;
                                        font-size: 14px;
                                        color: #574751;">
                        Let us know if you have any questions:
                        <a href=3D"mailto:support@zeplin.io" style=3D"text-decoration: =
            none;
                color: #419bf9;">support@zeplin.io</a>
                    </p>
                    <p style=3D"margin-top: 6px;
                                        color: #bcb5b9;
                                        font-weight: 300;
                                        line-height: 17px;
                                        font-size: 14px;">
                        Zeplin Crew
                    </p>
                    </p>
                    </div>
                </div>
                <div itemscope=3D"" itemtype=3D"http://schema.org/EmailMessage">
                    <div itemprop=3D"potentialAction" itemscope itemtype=3D"http://sche=
            ma.org/ViewAction">
                        <meta itemprop=3D"name" content=3D"View Approval" />
                        <link itemprop=3D"target"
                            href=3D"https://app.zeplin.io/project/66dd0f2b2fe8f1b63cda3=
            6f1/screen/693082ba2d6d9960aa30f1fc/approval/69308e7ffe73eae3a622c2bc?aprid=
            &#x3D;68011de527d5e80e5879c010" />
                        <link itemprop=3D"url"
                            href=3D"https://app.zeplin.io/project/66dd0f2b2fe8f1b63cda3=
            6f1/screen/693082ba2d6d9960aa30f1fc/approval/69308e7ffe73eae3a622c2bc?aprid=
            &#x3D;68011de527d5e80e5879c010" />
                    </div>
                    <meta itemprop=3D"description" content=3D"Laurel requested a new ap=
            proval" />
                </div>
            <img src=3D"https://ea.pstmrk.it/open?m=3Dv3_1.prYEbRu-rFYkA-lXRGfptA.7K_MD=
            w7phkMmsnY5q9C81S3yDJtlboaBtg7TCAHTLoORT24neThoLwTbbjyrwmEQpWQyAis5SNgwKig3=
            fFdPdDNYfZsOwM4FSljGdaD1g3i69kOhnXs2NKJnvS_U8ckFluLyBZqoUzLmruaP18XhEqmHtAE=
            Cm6fVdlrX_UklmvmTRmARIOlczXke_xB8QUKgfaEUBhih3VQ3IjTzj8Mu7WpSEYaukAYmH-jdW8=
            XiITGtyPXPksNdIrWyFvtX_oKDMxumm2yT1XN-dU3S_JcCKSnG6EnouNiLC9N258c5IP7Tp-shJ=
            KfUD3DNt37T0M-261aY5upbXnz0ebyEu5I5sFV48jPH4prJzSrAwkso4u6vX5Uv8jFe0cmyvbDw=
            AeTxroLWUD6aWb0LaM5LuLL-kOLB6QOE9DvioUNqmxT8LEO8dUr1xHjvru-beXaXe3GpDod4JGI=
            q7kaO5GrVA1m_srjA9P1vniBr3pO_rF6cXxHIQnMZkxVLaZUuxEjCx_5A321Ix75dTVTRPOkhl7=
            o5cPdFT0hh17vW4C-Sygnh4FedQ2oWF6Iox4AK6t__tv2nkHtGjySSegodKhD3fIhP923ytUPty=
            mDBW50_itmnHCI" width=3D"1" height=3D"1" border=3D"0" alt=3D"" /></body>

            </html>

            """,
        dateSent: Date(),
        unread: false,
        newEmail: false,
        attachments: [Data(), Data()],
        isThread: false,
        pinned: true
    )
    ReadEmailView(
        tempEmail
    )
    .environment(AccountManager())
    .environment(MailboxSelection())
    .environment(UnifiedMailboxManager())
    .environment(MailboxSyncModel())
}

/// Extends `ToolbarItemPlacement` with platform-appropriate toolbar placements for the reader.
private extension ToolbarItemPlacement {
    static var trailing: Self {
        #if os(iOS)
        .topBarTrailing
        #else
        .automatic
        #endif
    }

    static var bottom: Self {
        #if os(iOS)
        .bottomBar
        #else
        .automatic
        #endif
    }
}
