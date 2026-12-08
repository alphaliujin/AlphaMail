// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Account
import Foundation
import Observation
import POP3

/// A sync failure whose message comes from a ``SyncEvent/failed(_:)`` event.
private struct MailboxSyncFailure: LocalizedError {
    let message: String

    var errorDescription: String? { message }
}

/// Loads one mailbox's list from the local store and receives new mail on demand.
///
/// The list shows the store's messages, so the app stays offline until the user asks to receive: ``load(mailbox:account:)``
/// never contacts the server, and ``receive(mailbox:account:)`` is the only path that does. A receive syncs the
/// account's default mailbox set (every selectable LIST mailbox except Trash and Junk, plus the mailbox being viewed).
/// A successful sync of an inbox then hands the store's inbox list to `NewMailNotifier` once: its tracker baseline keeps
/// the first sync silent and only later arrivals notify. Sync progress is published at most a few times per second.
@MainActor
@Observable
final class MailboxSyncModel {
    private(set) var emails: [Email] = []
    /// Whether more messages exist beyond the page shown.
    private(set) var hasMore: Bool = false
    private var isLoadingMore: Bool = false
    private(set) var progress: (synced: Int, total: Int)?
    private(set) var syncError: Error?
    /// Whether the user must enter the incoming password before this account can receive mail.
    private(set) var needsIncomingPassword: Bool = false
    /// Whether a receive is in flight.
    private(set) var isReceiving: Bool = false
    /// Whether the list shows the legacy mailbox cache because the store has nothing for this mailbox yet.
    private(set) var isShowingCachedMail: Bool = false

    typealias StoreProvider = (Account) throws -> MailStore
    typealias NotifyHandler = @MainActor (_ emails: [Email], _ account: Account, _ mailbox: Mailbox) -> Void
    typealias SyncFactory = @MainActor (_ account: Account, _ store: MailStore) async throws -> MailSync
    typealias MailboxesProvider = (Account) async throws -> [Mailbox]

    private struct Current {
        let account: Account
        let mailbox: Mailbox
    }

    private struct PendingSync {
        let id: UUID
        let task: Task<MailSync, Error>
    }

    private struct Waiter {
        let id: UUID
        let generation: Int
        let continuation: CheckedContinuation<Void, Never>
    }

    private enum Limit {
        static let progressInterval: Duration = .milliseconds(300)
    }

    private let storeProvider: StoreProvider
    private let notify: NotifyHandler
    private let syncFactory: SyncFactory
    private let mailboxesProvider: MailboxesProvider
    private let pageSize: Int

    private var current: Current?
    private var syncs: [UUID: MailSync] = [:]
    private var pending: [UUID: PendingSync] = [:]
    private var consumers: [UUID: Task<Void, Never>] = [:]
    private var completions: [UUID: Int] = [:]
    private var waiters: [UUID: [Waiter]] = [:]
    private var brokenAccounts: Set<UUID> = []
    private var deletedAccounts: Set<UUID> = []
    private var lastProgressUpdate: ContinuousClock.Instant?
    nonisolated(unsafe) private var deletionObserver: NSObjectProtocol?

    init(
        store: @escaping StoreProvider = { try $0.mailStore },
        notify: @escaping NotifyHandler = { emails, account, mailbox in
            NewMailNotifier.shared.observe(emails, account: account, mailbox: mailbox)
        },
        syncFactory: @escaping SyncFactory = MailboxSyncModel.makeSync,
        mailboxes: @escaping MailboxesProvider = { try await $0.mailboxes() },
        pageSize: Int = 200
    ) {
        self.storeProvider = store
        self.notify = notify
        self.syncFactory = syncFactory
        self.mailboxesProvider = mailboxes
        self.pageSize = pageSize
        self.deletionObserver = NotificationCenter.default.addObserver(
            forName: AccountManagerNotification.didDeleteAccount,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            guard let accountID: UUID = notification.userInfo?[AccountManagerNotification.accountIDKey] as? UUID
            else {
                return
            }
            MainActor.assumeIsolated {
                self?.discardDeletedAccount(accountID)
            }
        }
    }

    deinit {
        if let deletionObserver {
            NotificationCenter.default.removeObserver(deletionObserver)
        }
    }

    /// Show the mailbox's cached list. Never contacts the mail server; call ``receive(mailbox:account:)`` for that.
    ///
    /// A local store failure falls back to the network list path.
    func load(mailbox: Mailbox, account: Account) async {
        guard !deletedAccounts.contains(account.id) else {
            if current?.account.id == account.id {
                current = nil
                emails = []
                hasMore = false
                progress = nil
                syncError = nil
                isShowingCachedMail = false
            }
            return
        }
        current = Current(account: account, mailbox: mailbox)
        syncError = nil
        progress = nil
        isShowingCachedMail = false
        hasMore = false
        lastProgressUpdate = nil
        needsIncomingPassword = false

        guard Self.usesLocalStore(account: account, mailbox: mailbox) else {
            await loadFromNetwork(mailbox: mailbox, account: account)
            return
        }

        do {
            let store: MailStore = try storeProvider(account)
            try? await store.refreshStoredHeaders()
            let stored: [Email] = try await store.messages(in: mailbox, limit: pageSize)
            guard isCurrent(account: account, mailbox: mailbox), !Task.isCancelled else { return }
            emails = stored
            hasMore = stored.count == pageSize
            if stored.isEmpty {
                let cached: [Email] = await account.mailboxCache.emails(for: mailbox)
                guard isCurrent(account: account, mailbox: mailbox), !Task.isCancelled else { return }
                if !cached.isEmpty {
                    emails = cached
                    isShowingCachedMail = true
                }
            }
        } catch {
            guard isCurrent(account: account, mailbox: mailbox), !Task.isCancelled else { return }
            await loadFromNetwork(mailbox: mailbox, account: account)
            return
        }
    }

    /// Receive new mail for the account now.
    ///
    /// This is the only path that contacts the mail server. A POP3 account with an unsaved incoming password asks for it
    /// first and keeps it in memory for the rest of the app session.
    func receive(mailbox: Mailbox, account: Account) async {
        guard !deletedAccounts.contains(account.id), !isReceiving else { return }
        guard account.emailProtocol != .jmap else { return }
        current = Current(account: account, mailbox: mailbox)
        needsIncomingPassword = Self.requiresIncomingPassword(for: account)
        guard !needsIncomingPassword else { return }
        guard let store: MailStore = try? storeProvider(account) else { return }
        isReceiving = true
        defer { isReceiving = false }
        syncError = nil

        let generation: Int = completions[account.id, default: 0]
        do {
            let sync: MailSync = try await sync(for: account, store: store)
            switch account.emailProtocol {
            case .imap:
                await sync.sync(mailboxes: await Self.syncMailboxes(account: account, mailbox: mailbox, provider: mailboxesProvider))
            case .pop3:
                _ = try? await account.performPOP3Retention()
                try await sync.syncPOP3()
            case .jmap:
                return
            }
            await waitForCompletion(accountID: account.id, after: generation)
            try? await store.enforceContentLimit()
        } catch is CancellationError {
            return
        } catch {
            syncError = error
            brokenAccounts.insert(account.id)
            if Self.isIncomingAuthenticationFailure(error), !account.incomingPasswordIsSaved {
                needsIncomingPassword = true
            }
            return
        }
        guard isCurrent(account: account, mailbox: mailbox), !Task.isCancelled else { return }
        let window: Int = max(emails.count, pageSize)
        if Self.usesLocalStore(account: account, mailbox: mailbox),
            let reloaded: [Email] = try? await store.messages(in: mailbox, limit: window),
            !reloaded.isEmpty || syncError == nil
        {
            emails = reloaded
            hasMore = reloaded.count == window
            isShowingCachedMail = false
        }
    }

    /// Append the next page of the mailbox's cached list.
    func loadMore() async {
        guard hasMore, !isLoadingMore, let current, !deletedAccounts.contains(current.account.id) else { return }
        guard let store: MailStore = try? storeProvider(current.account) else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        guard let next: [Email] = try? await store.messages(in: current.mailbox, limit: pageSize, offset: emails.count)
        else {
            return
        }
        guard isCurrent(account: current.account, mailbox: current.mailbox), !Task.isCancelled else { return }
        let shown: Set<String> = Set(emails.map(\.id))
        emails.append(contentsOf: next.filter { !shown.contains($0.id) })
        hasMore = next.count == pageSize
    }

    /// The mailboxes a sync covers: the default selection of the server's listed mailboxes.
    ///
    /// A failing LIST falls back to the mailbox being viewed. That mailbox is also kept when it is outside the
    /// default set, such as Trash, so the list the user is looking at still syncs.
    private static func syncMailboxes(
        account: Account,
        mailbox: Mailbox,
        provider: @escaping MailboxesProvider
    ) async -> [Mailbox] {
        let listed: [Mailbox] = (try? await provider(account)) ?? []
        var selection: [Mailbox] = SyncMailboxes.defaultSelection(listed)
        if selection.allSatisfy({ $0.name != mailbox.name }) {
            selection.append(listed.first { $0.name == mailbox.name } ?? mailbox)
        }
        return selection
    }

    /// Store the incoming password in memory and retry the receive that needed it.
    func submitIncomingPassword(_ password: String) async {
        guard let current, !password.isEmpty else { return }
        var account: Account = current.account
        let username: String = account.incomingServer?.username ?? account.emailAddress?.value ?? ""
        account.incomingAuthorization = .basic(user: username, password: password)
        needsIncomingPassword = false
        await receive(mailbox: current.mailbox, account: account)
    }

    func dismissIncomingPasswordPrompt() {
        needsIncomingPassword = false
    }

    /// Upgrade a body-only cached message to its complete raw form, so its attachments download on demand.
    ///
    /// The fetch runs on the account's sync connection. A failed fetch returns `nil` and leaves the cached body, so
    /// the message stays readable offline.
    func upgradeCachedContent(_ email: Email, account: Account) async -> Email? {
        guard !deletedAccounts.contains(account.id) else { return nil }
        guard let store: MailStore = try? storeProvider(account) else { return nil }
        guard let sync: MailSync = try? await sync(for: account, store: store) else { return nil }
        return await sync.upgradeContent(for: email)
    }

    /// Whether the mailbox's list comes from the sync store.
    ///
    /// IMAP mailboxes are synced. POP3 only syncs its INBOX; its local Sent and Drafts folders live in
    /// `LocalMailStore` and must be served by the account's own list path. JMAP has no sync at all.
    private static func usesLocalStore(account: Account, mailbox: Mailbox) -> Bool {
        switch account.emailProtocol {
        case .imap:
            return true
        case .jmap:
            return false
        case .pop3:
            return mailbox.role == .inbox || mailbox.name == "INBOX"
        }
    }

    /// Whether the account cannot sync until the user enters an incoming password that isn't saved.
    private static func requiresIncomingPassword(for account: Account) -> Bool {
        guard account.emailProtocol == .pop3, account.authenticationType != .oauth2 else { return false }
        return !account.incomingPasswordIsSaved && !account.hasIncomingPassword
    }

    /// Whether the error is the incoming server rejecting the password.
    private static func isIncomingAuthenticationFailure(_ error: Error) -> Bool {
        if case POP3Error.authenticationFailed = error {
            return true
        }
        if let error: AccountError = error as? AccountError, case .pop3(let pop3Error) = error,
            case POP3Error.authenticationFailed = pop3Error
        {
            return true
        }
        return false
    }

    private func isCurrent(account: Account, mailbox: Mailbox) -> Bool {
        current?.account.id == account.id && current?.mailbox.id == mailbox.id
    }

    /// The pre-store path: load the list from the server, falling back to the mailbox cache when that fails.
    private func loadFromNetwork(mailbox: Mailbox, account: Account) async {
        do {
            let loaded: [Email] = try await account.emails(inMailbox: mailbox)
            guard isCurrent(account: account, mailbox: mailbox), !Task.isCancelled else { return }
            emails = loaded
        } catch is CancellationError {
        } catch {
            guard isCurrent(account: account, mailbox: mailbox), !Task.isCancelled else { return }
            let cached: [Email] = await account.mailboxCache.emails(for: mailbox)
            if !cached.isEmpty {
                emails = cached
            }
            syncError = AccountError(error) ?? error
        }
    }

    /// This account's sync engine, made on first use and kept so later loads reuse its dedicated connection.
    ///
    /// Creation is memoized before it is awaited: a second load that arrives while the connection is being made joins
    /// the same `Task` instead of opening a second connection.
    private func sync(for account: Account, store: MailStore) async throws -> MailSync {
        guard !deletedAccounts.contains(account.id) else {
            throw CancellationError()
        }
        if brokenAccounts.remove(account.id) != nil {
            await discardSync(for: account.id)
        }
        if let sync: MailSync = syncs[account.id] {
            return sync
        }
        let pendingSync: PendingSync
        if let existing: PendingSync = pending[account.id] {
            pendingSync = existing
        } else {
            let id: UUID = UUID()
            let factory: SyncFactory = self.syncFactory
            let task: Task<MailSync, Error> = Task { @MainActor in
                try await factory(account, store)
            }
            pendingSync = PendingSync(id: id, task: task)
            pending[account.id] = pendingSync
        }
        do {
            let sync: MailSync = try await pendingSync.task.value
            clearPending(accountID: account.id, id: pendingSync.id)
            if deletedAccounts.contains(account.id) {
                await sync.close()
                throw CancellationError()
            }
            if let existing: MailSync = syncs[account.id] {
                return existing
            }
            let events: AsyncStream<SyncEvent> = await sync.events()
            syncs[account.id] = sync
            consumers[account.id] = Task { @MainActor [weak self] in
                await self?.consume(events, accountID: account.id)
            }
            return sync
        } catch {
            clearPending(accountID: account.id, id: pendingSync.id)
            throw error
        }
    }

    private func clearPending(accountID: UUID, id: UUID) {
        if pending[accountID]?.id == id {
            pending[accountID] = nil
        }
    }

    private func discardSync(for accountID: UUID) async {
        consumers.removeValue(forKey: accountID)?.cancel()
        pending.removeValue(forKey: accountID)?.task.cancel()
        if let sync: MailSync = syncs.removeValue(forKey: accountID) {
            await sync.close()
        }
        for waiter in waiters.removeValue(forKey: accountID) ?? [] {
            waiter.continuation.resume()
        }
    }

    /// Stop using a deleted account: close its sync and dedicated connection, forget its state, and ignore its events.
    private func discardDeletedAccount(_ accountID: UUID) {
        deletedAccounts.insert(accountID)
        Task { @MainActor [weak self] in
            await self?.discardSync(for: accountID)
        }
        guard current?.account.id == accountID else { return }
        current = nil
        emails = []
        progress = nil
        syncError = nil
        isShowingCachedMail = false
    }

    private func consume(_ events: AsyncStream<SyncEvent>, accountID: UUID) async {
        for await event in events {
            guard !deletedAccounts.contains(accountID) else { continue }
            switch event {
            case .progress(let synced, let total):
                guard current?.account.id == accountID else { continue }
                publishProgress(synced: synced, total: total)
            case .mailboxStarted, .mailboxFinished:
                break
            case .completed:
                progress = nil
                brokenAccounts.remove(accountID)
                await finish(accountID: accountID, error: nil)
                complete(accountID: accountID)
            case .failed(let message):
                progress = nil
                brokenAccounts.insert(accountID)
                await finish(accountID: accountID, error: MailboxSyncFailure(message: message))
                complete(accountID: accountID)
            }
        }
    }

    private func publishProgress(synced: Int, total: Int) {
        let now: ContinuousClock.Instant = ContinuousClock.now
        if synced < total, let lastProgressUpdate, now - lastProgressUpdate < Limit.progressInterval {
            return
        }
        lastProgressUpdate = now
        progress = (synced, total)
    }

    /// Apply a finished run: clear or set the error, notify about new inbox mail, and show what the run stored.
    private func finish(accountID: UUID, error: Error?) async {
        guard let current, current.account.id == accountID, !deletedAccounts.contains(accountID) else { return }
        syncError = error
        guard Self.usesLocalStore(account: current.account, mailbox: current.mailbox),
            let store: MailStore = try? storeProvider(current.account)
        else {
            return
        }
        if error == nil, current.mailbox.role == .inbox,
            let inbox: [Email] = try? await store.messages(in: current.mailbox, limit: pageSize)
        {
            notify(inbox, current.account, current.mailbox)
        }
        let window: Int = max(emails.count, pageSize)
        if let reloaded: [Email] = try? await store.messages(in: current.mailbox, limit: window),
            error == nil || !reloaded.isEmpty
        {
            emails = reloaded
            hasMore = reloaded.count == window
            isShowingCachedMail = false
        }
    }

    private func complete(accountID: UUID) {
        completions[accountID, default: 0] += 1
        let count: Int = completions[accountID, default: 0]
        var remaining: [Waiter] = []
        for waiter in waiters.removeValue(forKey: accountID) ?? [] {
            if waiter.generation < count {
                waiter.continuation.resume()
            } else {
                remaining.append(waiter)
            }
        }
        if !remaining.isEmpty {
            waiters[accountID] = remaining
        }
    }

    /// Wait for the next terminal event after `generation`, returning early when the load is cancelled.
    private func waitForCompletion(accountID: UUID, after generation: Int) async {
        let id: UUID = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                if completions[accountID, default: 0] > generation || deletedAccounts.contains(accountID) {
                    continuation.resume()
                } else {
                    waiters[accountID, default: []].append(
                        Waiter(id: id, generation: generation, continuation: continuation)
                    )
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelWaiter(accountID: accountID, id: id)
            }
        }
    }

    private func cancelWaiter(accountID: UUID, id: UUID) {
        guard var accountWaiters: [Waiter] = waiters[accountID],
            let index: Int = accountWaiters.firstIndex(where: { $0.id == id })
        else {
            return
        }
        let waiter: Waiter = accountWaiters.remove(at: index)
        waiter.continuation.resume()
        waiters[accountID] = accountWaiters.isEmpty ? nil : accountWaiters
    }

    private static func makeSync(for account: Account, store: MailStore) async throws -> MailSync {
        switch account.emailProtocol {
        case .imap:
            let client: IMAPClient = try await account.makeIMAPClient()
            return MailSync(accountID: account.id, store: store, client: IMAPClientAdapter(client))
        case .pop3:
            let client: POP3Client = try await account.makePOP3Client()
            return MailSync(accountID: account.id, store: store, pop3Client: POP3ClientAdapter(client))
        case .jmap:
            throw AccountError.emailAddressNotSupported
        }
    }
}
