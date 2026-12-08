// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import BoltUI
import Core
import SwiftUI

/// The app's main screen: the list of emails, with a compose button and the account drawer.
///
/// The list shows the mailbox selected in `MailboxSelection`, which starts as the first account's inbox, and loads it
/// from the local store when the view appears and when another mailbox is selected. The app stays offline until the
/// receive button in the toolbar fetches new mail; nothing is synced automatically. Selecting an email pushes
/// `ReadEmailView`, and the compose button pushes `ComposeView`. The menu button in the toolbar opens `DrawerView`,
/// which changes the selection. `ContentView` presents this view once an account exists.
///
/// - Important: An empty store shows an empty list with a placeholder. The [empty state] (`mailbox_empty`) also shows
///   before the first receive. `MailboxSyncModel` reports progress and a retry banner while a receive runs or fails.
struct EmailListView: View {
    @Environment(AccountManager.self) private var accountManager: AccountManager
    @Environment(UnifiedMailboxManager.self) private var unifiedMailboxManager: UnifiedMailboxManager
    let selection: MailboxSelection
    @State private var model: MailboxSyncModel = MailboxSyncModel()
    @State private var searchText: String = ""
    @State private var searchResults: [Email]?
    @State private var error: Error?
    @State private var pendingDelete: Email?
    @State private var path: NavigationPath = NavigationPath()
    @State private var selections: Set<UUID> = []
    @State private var showDrawer: Bool = false
    @State private var incomingPassword: String = ""
    #if os(iOS)
    @State private var editMode: EditMode = .inactive
    #endif

    private var account: Account? {
        if let accountID: UUID = selection.accountID,
            let account: Account = accountManager.account(for: accountID)
        {
            return account
        }
        return accountManager.allAccounts.first
    }

    /// Whether the list shows cached mail because its last sync failed or the store has nothing yet.
    private var isOffline: Bool {
        (model.syncError != nil || model.isShowingCachedMail) && !model.emails.isEmpty
    }

    private var availability: EmailActionAvailability {
        let mailboxes: [Mailbox] = account.flatMap { unifiedMailboxManager.mailboxManager(for: $0) }?.mailboxes ?? []
        return EmailActionAvailability(
            protocol: account?.emailProtocol ?? .imap,
            roles: Set(mailboxes.compactMap(\.role)),
            trashMailboxName: mailboxes.first { $0.role == .trash }?.name
        )
    }

    private func perform(_ action: (Account) async throws -> Void) async {
        guard let account else { return }
        do {
            try await action(account)
            await refresh()
        } catch is CancellationError {
        } catch {
            self.error = AccountError(error) ?? error
        }
    }

    /// The emails the list shows: search results when searching, otherwise the loaded mailbox.
    private var displayedEmails: [Email] {
        searchResults ?? model.emails
    }

    /// Load the selected mailbox from the local store into the list.
    ///
    /// Does nothing if there are no accounts. Never contacts the mail server; receiving is a separate, explicit action.
    @MainActor
    private func refresh() async {
        unifiedMailboxManager.update(accounts: accountManager.allAccounts)
        selection.initial(accounts: accountManager.allAccounts)
        guard let accountID: UUID = selection.accountID,
            let account: Account = accountManager.account(for: accountID)
        else {
            return
        }
        let mailbox: Mailbox = selection.mailbox ?? Mailbox("INBOX", role: .inbox)
        await model.load(mailbox: mailbox, account: account)
    }

    /// Receive new mail for the selected account now.
    ///
    /// The only path that contacts the mail server. The list keeps showing the local store's copy while it runs.
    @MainActor
    private func receive() async {
        unifiedMailboxManager.update(accounts: accountManager.allAccounts)
        selection.initial(accounts: accountManager.allAccounts)
        guard let accountID: UUID = selection.accountID,
            let account: Account = accountManager.account(for: accountID)
        else {
            return
        }
        let mailbox: Mailbox = selection.mailbox ?? Mailbox("INBOX", role: .inbox)
        await model.receive(mailbox: mailbox, account: account)
    }

    /// Search the selected mailbox, falling back to the loaded list when the server can't search.
    private func search() async {
        let query: String = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            searchResults = nil
            return
        }
        guard let account: Account else { return }
        let mailbox: Mailbox = selection.mailbox ?? Mailbox("INBOX", role: .inbox)
        do {
            try await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            searchResults = try await account.search(query, in: mailbox)
        } catch is CancellationError {
        } catch {
            let stored: [Email] = (try? await account.mailStore.search(query, in: mailbox)) ?? []
            let ids: Set<String> = Set(stored.map(\.id))
            searchResults = stored + model.emails.filter { !ids.contains($0.id) && $0.matches(query) }
        }
    }

    // MARK: View
    var body: some View {
        NavigationStack(path: $path) {
            ZStack(alignment: .bottomTrailing) {
                List(displayedEmails, id: \.id, selection: $selections) { email in
                    NavigationLink(destination: {
                        if selection.mailbox?.role == .drafts {
                            ComposeView(email: email, deletingDraft: email)
                        } else {
                            ReadEmailView(email)
                        }
                    }) {
                        EmailCellView(email: email)
                    }
                    .listRowSeparator(.hidden)
                    .navigationLinkIndicatorVisibility(.hidden)
                    .accessibilityHidden(showDrawer)
                    .onAppear {
                        guard searchResults == nil, email.id == displayedEmails.last?.id else { return }
                        Task { await model.loadMore() }
                    }
                    .swipeActions(edge: .trailing) {
                        if model.syncError == nil, !model.isShowingCachedMail {
                            if availability.canDelete {
                                Button(role: .destructive) {
                                    if availability.isPermanentDelete(of: email.mailboxName) {
                                        pendingDelete = email
                                    } else {
                                        Task { await perform { try await $0.delete(email) } }
                                    }
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .accessibilityLabel(Text("delete_button"))
                            }
                            if availability.canFlag {
                                if email.flags.contains(.flagged) {
                                    Button {
                                        Task { await perform { try await $0.setFlagged(false, on: email) } }
                                    } label: {
                                        Image(systemName: "flag.slash")
                                    }
                                    .accessibilityLabel(Text("unflag_button"))
                                } else {
                                    Button {
                                        Task { await perform { try await $0.setFlagged(true, on: email) } }
                                    } label: {
                                        Image(systemName: "flag")
                                    }
                                    .accessibilityLabel(Text("flag_button"))
                                }
                            }
                            if availability.canMarkRead {
                                if email.flags.contains(.seen) {
                                    Button {
                                        Task { await perform { try await $0.setRead(false, on: email) } }
                                    } label: {
                                        Image(systemName: "envelope.badge")
                                    }
                                    .accessibilityLabel(Text("mark_unread_button"))
                                } else {
                                    Button {
                                        Task { await perform { try await $0.setRead(true, on: email) } }
                                    } label: {
                                        Image(systemName: "envelope.open")
                                    }
                                    .accessibilityLabel(Text("mark_read_button"))
                                }
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .overlay {
                    if displayedEmails.isEmpty {
                        if searchText.isEmpty {
                            ContentUnavailableView("mailbox_empty", systemImage: "tray")
                        } else {
                            ContentUnavailableView("search_no_results", systemImage: "magnifyingglass")
                        }
                    }
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        if let progress: (synced: Int, total: Int) = model.progress {
                            Text(
                                String(
                                    format: NSLocalizedString("sync_progress", comment: ""),
                                    Int64(progress.synced),
                                    Int64(progress.total)
                                )
                            )
                            .font(.footnote)
                            .padding(6)
                            .frame(maxWidth: .infinity)
                            .background(.blue.opacity(0.1))
                        }
                        if model.syncError != nil {
                            Button {
                                Task { await receive() }
                            } label: {
                                Label("sync_failed_retry", systemImage: "arrow.clockwise")
                                    .font(.footnote)
                                    .padding(6)
                                    .frame(maxWidth: .infinity)
                            }
                            .background(.red.opacity(0.1))
                        }
                        if isOffline {
                            Text("offline_cached_mail_banner")
                                .font(.footnote)
                                .padding(6)
                                .frame(maxWidth: .infinity)
                                .background(.yellow.opacity(0.2))
                        }
                    }
                }
                .searchable(text: $searchText, prompt: Text("search_prompt"))
                Button {
                    path.append("compose")
                } label: {
                    Image("compose")
                        .font(.title.weight(.regular))
                        .padding(.all, 12)
                        .padding(.leading, 5)
                        .background(Color(white: 0.9))
                        .foregroundColor(.muted)
                        .clipShape(Circle())
                }.background(.clear)
                    .accessibilityHidden(showDrawer)
                    .padding()
                    .navigationDestination(for: String.self) { destination in
                        if destination == "compose" {
                            ComposeView()
                        }
                    }
                DrawerView(showDrawer: $showDrawer)
                    .accessibilityHidden(!showDrawer)
            }
            .navigationTitle(selection.mailbox?.displayName ?? String(localized: "inbox_header"))
            .toolbar {
                ToolbarItem(placement: .leading) {
                    Button {
                        showDrawer = true
                    } label: {
                        Label("Account", systemImage: "line.3.horizontal").labelStyle(.iconOnly)
                    }.accessibilityHidden(showDrawer)
                }
                ToolbarItem(placement: .trailing) {
                    Button {
                        Task { await receive() }
                    } label: {
                        Label("receive_button", systemImage: "arrow.down.circle")
                    }
                    .disabled(model.isReceiving)
                    .accessibilityHidden(showDrawer)
                }
            }
            .task(id: selection.mailbox?.id) {
                searchText = ""
                searchResults = nil
                await refresh()
            }
            .task(id: searchText) {
                await search()
            }
        }
        .environment(selection)
        .environment(model)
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
                Task { await perform { try await $0.delete(email) } }
            } label: {
                Text("delete_button")
            }
            Button(role: .cancel) {} label: {
                Text("cancel_button")
            }
        } message: { _ in
            Text("delete_permanent_message")
        }
        .alert(
            "incoming_password_prompt_title",
            isPresented: Binding(
                get: { model.needsIncomingPassword },
                set: { if !$0 { model.dismissIncomingPasswordPrompt() } }
            )
        ) {
            SecureField("incoming_password_prompt_field", text: $incomingPassword)
            Button("cancel_button", role: .cancel) {
                incomingPassword = ""
                model.dismissIncomingPasswordPrompt()
            }
            Button("incoming_password_prompt_submit") {
                let password: String = incomingPassword
                incomingPassword = ""
                Task { await model.submitIncomingPassword(password) }
            }
        } message: {
            Text("incoming_password_prompt_message")
        }
    }
}

#Preview("Email List View") {
    @Previewable @State var flags: FeatureFlags = FeatureFlags(distribution: .current)
    @Previewable @State var accountManager: AccountManager = AccountManager()
    @Previewable @State var mailboxManager: UnifiedMailboxManager = UnifiedMailboxManager()

    EmailListView(selection: MailboxSelection())
        .environment(accountManager)
        .environment(mailboxManager)
        .environment(flags)
}

/// Extends `ToolbarItemPlacement` with platform-appropriate toolbar placements for the email list.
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
