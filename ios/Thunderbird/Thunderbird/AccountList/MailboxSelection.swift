// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Account
import Foundation
import Observation

/// The account and mailbox shown in the email list, chosen from the drawer.
@Observable
final class MailboxSelection {
    var accountID: UUID?
    var mailbox: Mailbox?

    /// Select the first account's inbox unless a valid account is already selected.
    func initial(accounts: [Account]) {
        if let accountID, accounts.contains(where: { $0.id == accountID }) {
            return
        }
        accountID = accounts.first?.id
        mailbox = accounts.isEmpty ? nil : Mailbox("INBOX", role: .inbox)
    }

    /// Show a mailbox of another account.
    func select(accountID: UUID, mailbox: Mailbox) {
        self.accountID = accountID
        self.mailbox = mailbox
    }
}
