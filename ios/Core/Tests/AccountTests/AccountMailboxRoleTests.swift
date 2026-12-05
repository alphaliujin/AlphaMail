// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Account
import Testing

struct AccountMailboxRoleTests {
    @Test func mailboxForRole_returnsMatchingMailbox() {
        let sent: Mailbox = Mailbox("Sent", role: .sent)
        let archive: Mailbox = Mailbox("Archive", role: .archive)
        #expect(Account.mailbox(for: .archive, in: [sent, archive]) == archive)
    }

    @Test func mailboxForRole_returnsNilWhenRoleIsMissing() {
        #expect(Account.mailbox(for: .trash, in: [Mailbox("Sent", role: .sent)]) == nil)
    }
}
