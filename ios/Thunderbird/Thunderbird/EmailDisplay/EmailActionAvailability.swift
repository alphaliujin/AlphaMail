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

    init(`protocol`: Account.EmailProtocol, roles: Set<Mailbox.Role>) {
        switch `protocol` {
        case .imap:
            canArchive = roles.contains(.archive)
            canDelete = true
            canMove = true
            canFlag = true
            canMarkRead = true
        case .pop3:
            canArchive = false
            canDelete = true
            canMove = false
            canFlag = true
            canMarkRead = true
        case .jmap:
            canArchive = false
            canDelete = false
            canMove = false
            canFlag = false
            canMarkRead = false
        }
    }
}
