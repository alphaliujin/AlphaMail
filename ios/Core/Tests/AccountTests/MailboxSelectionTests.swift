// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Account
import Testing

struct MailboxSelectionTests {
    @Test func defaultSelection_excludesTrashAndJunk_keepsAll() {
        let mailboxes: [Mailbox] = [
            Mailbox("INBOX", role: .inbox),
            Mailbox("[Gmail]/All Mail"),  // `Mailbox.Role` has no `all` case, so All Mail carries no role
            Mailbox("Sent", role: .sent),
            Mailbox("Trash", role: .trash),
            Mailbox("Junk", role: .junk),
            Mailbox("Archive", role: .archive),
            Mailbox("Drafts", role: .drafts),
            Mailbox("Receipts")
        ]

        let selection: [Mailbox] = SyncMailboxes.defaultSelection(mailboxes)

        #expect(selection.map(\.name) == ["INBOX", "[Gmail]/All Mail", "Sent", "Archive", "Drafts", "Receipts"])
    }

    @Test func defaultSelection_preservesServerOrder() {
        let mailboxes: [Mailbox] = [
            Mailbox("Junk", role: .junk),
            Mailbox("Zebra"),
            Mailbox("Trash", role: .trash),
            Mailbox("Alpha")
        ]

        #expect(SyncMailboxes.defaultSelection(mailboxes).map(\.name) == ["Zebra", "Alpha"])
    }
}
