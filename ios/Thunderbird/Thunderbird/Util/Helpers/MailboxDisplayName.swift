// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Account
import Foundation

extension Mailbox {
    /// The mailbox name to show in the app, localized for the standard folders.
    var displayName: String {
        switch role {
        case .inbox:
            String(localized: "inbox_localized")
        case .archive:
            String(localized: "archive_localized")
        case .drafts:
            String(localized: "draft_localized")
        case .sent:
            String(localized: "sent_localized")
        case .junk:
            String(localized: "spam_localized")
        case .trash:
            String(localized: "trash_localized")
        case nil:
            name
        }
    }
}
