// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Thunderbird
import Account
import Foundation
import Testing

struct MailboxSelectionTests {
    @Test func initialSelection_usesFirstAccountInbox() {
        let accounts: [Account] = [Account("a@example.com"), Account("b@example.com")]
        let selection: MailboxSelection = MailboxSelection()
        selection.initial(accounts: accounts)
        #expect(selection.accountID == accounts[0].id)
        #expect(selection.mailbox?.role == .inbox)
    }

    @Test func selectFolder_changesMailbox() {
        let selection: MailboxSelection = MailboxSelection()
        let mailbox: Mailbox = Mailbox("Archive", role: .archive)
        let accountID: UUID = UUID()
        selection.select(accountID: accountID, mailbox: mailbox)
        #expect(selection.accountID == accountID)
        #expect(selection.mailbox == mailbox)
    }

    @Test func initialSelection_keepsValidSelectedAccount() {
        let accounts: [Account] = [Account("a@example.com"), Account("b@example.com")]
        let selection: MailboxSelection = MailboxSelection()
        let sent: Mailbox = Mailbox("Sent", role: .sent)
        selection.select(accountID: accounts[1].id, mailbox: sent)

        selection.initial(accounts: accounts)

        #expect(selection.accountID == accounts[1].id)
        #expect(selection.mailbox == sent)
    }
}
