// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Account

/// Remembers the message ids last seen in a mailbox so a refresh can tell which messages are new.
///
/// The first observation for a key only records the baseline, so opening a mailbox or launching the app doesn't report
/// every message as new.
struct NewMailTracker {
    private var baselines: [String: Set<String>] = [:]

    /// The messages that weren't in the previous observation, and replace the baseline with this observation.
    ///
    /// - Parameters:
    ///   - emails: The mailbox's messages as loaded now.
    ///   - key: The mailbox being observed; each key keeps its own baseline.
    /// - Returns: The messages whose ids weren't seen before; empty on the first observation for `key`.
    mutating func newEmails(_ emails: [Email], key: String) -> [Email] {
        let current: Set<String> = Set(emails.map(\.id))
        defer { baselines[key] = current }
        guard let previous: Set<String> = baselines[key] else { return [] }
        return emails.filter { !previous.contains($0.id) }
    }
}
