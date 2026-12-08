// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Account
import SwiftUI

/// A collapsible card in the drawer that shows one account and its folders.
///
/// The label shows the account's avatar, name, and (when the name isn't itself an email address) its first identity's
/// address. Expanding the card lists the account's folders as `MailboxDropdownRowView`s. While collapsed, the label
/// shows the total unread count for the account. Swiping the card right reveals an edit button that opens the account
/// setup form; swiping it left reveals a red delete button that deletes the account, its local mail and its saved
/// passwords from the device after confirmation.
///
/// The account comes from the `FolderManager` in the environment, so callers must inject one for the account to show.
/// Tapping a folder selects its mailbox and closes the drawer.
///
/// The collapsed unread count is the folder manager's `unreadCount`: every folder's unread emails, subfolders
/// included. A folder with a `nil` `unreadEmails` counts as zero.
struct AccountFolderDisclosureView: View {
    @Environment(AccountManager.self) private var accountManager
    @Environment(UnifiedMailboxManager.self) private var unifiedMailboxManager
    @Environment(FolderManager.self) private var folderManager
    @Environment(MailboxSelection.self) private var selection
    @Binding var showDrawer: Bool
    @State private var isExpanded: Bool = false
    @State private var isConfirmingDelete: Bool = false
    @State private var isEditing: Bool = false
    @State private var reveal: Reveal = .none
    @GestureState private var dragOffset: CGFloat = 0.0

    /// Which side of the card a swipe has uncovered.
    private enum Reveal {
        case none, leading, trailing
    }

    /// How far the card slides to reveal a button.
    private static let revealWidth: CGFloat = 64.0

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                editButton
                Spacer(minLength: 0.0)
                deleteButton
            }
            VStack(spacing: 0) {
                header
                if isExpanded {
                    VStack(spacing: 0) {
                        ForEach(folderManager.folders) { folder in
                            MailboxDropdownRowView(folder: folder, showDrawer: $showDrawer)
                        }
                    }
                    .padding(.vertical, 10)
                }
            }
            .padding(.horizontal, 10)
            .background {
                RoundedRectangle(cornerRadius: 24)
                    .foregroundStyle(.white)
            }
            .offset(x: cardOffset)
            .simultaneousGesture(swipeGesture)
        }
        .sheet(isPresented: $isEditing) {
            AccountView(folderManager.account, isPresented: $isEditing)
        }
        .onChange(of: isEditing) { _, editing in
            guard !editing else { return }
            closeSwipe()
            unifiedMailboxManager.update(accounts: accountManager.allAccounts)
        }
        .confirmationDialog(
            Text("delete_account_title"),
            isPresented: $isConfirmingDelete,
            titleVisibility: .visible
        ) {
            Button(role: .destructive) {
                deleteAccount()
            } label: {
                Text("delete_account_button")
            }
            Button(role: .cancel) {
                closeSwipe()
            } label: {
                Text("cancel_button")
            }
        } message: {
            Text("delete_account_message")
        }
    }

    /// The edit button a right swipe reveals in front of the card.
    private var editButton: some View {
        Button {
            isEditing = true
        } label: {
            Image(systemName: "square.and.pencil")
                .font(.system(size: 19.0, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 48.0, height: 48.0)
                .background(Circle().fill(Color.accentColor))
        }
        .buttonStyle(.plain)
        .padding(.leading, 16.0)
        .accessibilityLabel(Text("edit_account_button"))
    }

    /// The red circular delete button a left swipe reveals behind the card.
    private var deleteButton: some View {
        Button {
            isConfirmingDelete = true
        } label: {
            Image(systemName: "trash.fill")
                .font(.system(size: 19.0, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 48.0, height: 48.0)
                .background(Circle().fill(.red))
        }
        .buttonStyle(.plain)
        .padding(.trailing, 16.0)
        .accessibilityLabel(Text("delete_account_button"))
    }

    /// The card's settled offset plus the live drag, clamped to the reveal distance on both sides.
    private var cardOffset: CGFloat {
        let base: CGFloat =
            switch reveal {
            case .none: 0.0
            case .leading: Self.revealWidth
            case .trailing: -Self.revealWidth
            }
        return min(Self.revealWidth, max(-Self.revealWidth, base + dragOffset))
    }

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 20.0)
            .updating($dragOffset) { value, state, _ in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                state = value.translation.width
            }
            .onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                let base: CGFloat =
                    switch reveal {
                    case .none: 0.0
                    case .leading: Self.revealWidth
                    case .trailing: -Self.revealWidth
                    }
                let proposed: CGFloat = base + value.translation.width
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    if proposed < -Self.revealWidth / 2.0 {
                        reveal = .trailing
                    } else if proposed > Self.revealWidth / 2.0 {
                        reveal = .leading
                    } else {
                        reveal = .none
                    }
                }
            }
    }

    private func closeSwipe() {
        withAnimation(.easeInOut(duration: 0.2)) {
            reveal = .none
        }
    }

    /// The account row: a disclosure button, the unread count and the chevron.
    ///
    /// The account name and avatar are their own button so that the chevron beside them stays separate.
    private var header: some View {
        HStack(spacing: 0) {
            Button {
                toggleExpanded()
            } label: {
                HStack {
                    AvatarView(
                        displayName: folderManager.account.name,
                        bubbleColor: Color(folderManager.account.avatarColor)
                    )
                    VStack(alignment: .leading) {
                        Text(folderManager.account.name)
                            .font(.body)
                            .truncationMode(.middle)
                        if (!folderManager.account.name.isEmailAddress) {
                            Text(folderManager.account.identities[0].email)
                                .font(.caption2)
                                .truncationMode(.middle)
                        }
                    }.padding(.horizontal)
                        .foregroundStyle(.black)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("\(folderManager.account.name), \(folderManager.account.identities[0].email)"))
            .accessibilityValue(Text(isExpanded ? "expanded" : "collapsed"))

            if (!isExpanded && folderManager.unreadCount > 0) {
                UnreadCounter(unreadCount: folderManager.unreadCount, hasNew: false)
            }
            Button {
                toggleExpanded()
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13.0, weight: .semibold))
                    .foregroundStyle(.black.opacity(0.55))
                    .rotationEffect(.degrees(isExpanded ? 90.0 : 0.0))
                    .frame(width: 44.0, height: 44.0)
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
        }
        .padding(.vertical, 10)
        .safeAreaPadding(.horizontal)
    }

    private func toggleExpanded() {
        withAnimation(.easeInOut(duration: 0.2)) {
            isExpanded.toggle()
        }
    }

    /// Delete the account and its local data, drop its card, and fall back to another account if it was selected.
    private func deleteAccount() {
        let account: Account = folderManager.account
        accountManager.delete(account)
        unifiedMailboxManager.update(accounts: accountManager.allAccounts)
        selection.initial(accounts: accountManager.allAccounts)
    }
}

#Preview {
    @Previewable @State var mailboxes: FolderManager = FolderManager(account: Account("temp@email.com"))

    AccountFolderDisclosureView(showDrawer: .constant(true))
        .environment(mailboxes)
        .environment(MailboxSelection())
        .environment(AccountManager())
        .environment(UnifiedMailboxManager())
}
