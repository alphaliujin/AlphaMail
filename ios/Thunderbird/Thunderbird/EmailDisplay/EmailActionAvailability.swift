// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Account

/// Which message actions an account can perform, from its protocol and the roles of its folders.
struct EmailActionAvailability {
    let canArchive: Bool
    let canDelete: Bool
    let canMove: Bool
    let canFlag: Bool
    let canMarkRead: Bool
    /// Whether deleting a message here can't be undone: POP3 has no trash mailbox, and an IMAP account without one
    /// expunges in place. Deleting a message already in the trash mailbox also expunges it.
    let isDeletePermanent: Bool

    private let trashMailboxName: String?

    init(`protocol`: Account.EmailProtocol, roles: Set<Mailbox.Role>, trashMailboxName: String? = nil) {
        self.trashMailboxName = trashMailboxName
        switch `protocol` {
        case .imap:
            canArchive = roles.contains(.archive)
            canDelete = true
            canMove = true
            canFlag = true
            canMarkRead = true
            isDeletePermanent = !roles.contains(.trash)
        case .pop3:
            canArchive = false
            canDelete = true
            canMove = false
            canFlag = true
            canMarkRead = true
            isDeletePermanent = true
        case .jmap:
            canArchive = false
            canDelete = false
            canMove = false
            canFlag = false
            canMarkRead = false
            isDeletePermanent = false
        }
    }

    /// Whether deleting the message in `mailboxName` can't be undone.
    func isPermanentDelete(of mailboxName: String?) -> Bool {
        guard !isDeletePermanent else { return true }
        guard let trashMailboxName, let mailboxName else { return false }
        return mailboxName == trashMailboxName
    }
}
