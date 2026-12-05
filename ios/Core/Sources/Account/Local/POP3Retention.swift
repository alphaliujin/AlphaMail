// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// Decides which POP3 messages have stayed on the server longer than the account's retention policy allows.
public enum POP3Retention {
    /// The UIDs whose first-seen date is strictly before the cutoff.
    ///
    /// - Parameters:
    ///   - seen: The first time each UID was listed, from ``LocalMailStore/seenDates()``.
    ///   - policy: The account's delete policy. Only ``DeletePolicy/after(days:)`` expires messages.
    ///   - now: The current time, passed in so the result is testable.
    /// - Returns: The expired UIDs; empty when the policy isn't ``DeletePolicy/after(days:)``.
    public static func expiredUIDs(seen: [String: Date], policy: DeletePolicy, now: Date) -> Set<String> {
        guard case .after(let days) = policy else { return [] }
        let cutoff: Date = now.addingTimeInterval(-Double(days) * 86_400)
        return Set(seen.filter { $0.value < cutoff }.keys)
    }

    /// The message numbers to delete, highest first, from a POP3 `UIDL` map of index to UID.
    public static func expiredIndexes(
        seen: [String: Date],
        policy: DeletePolicy,
        identifiers: [Int: String],
        now: Date
    ) -> [Int] {
        let expired: Set<String> = expiredUIDs(seen: seen, policy: policy, now: now)
        return identifiers.filter { expired.contains($0.value) }.keys.sorted(by: >)
    }
}
