// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

/// A mailbox that exists only on this device, used by POP3 accounts which have no server folders.
public enum LocalMailboxKind: String, Codable, Sendable {
    case sent
    case drafts
}
