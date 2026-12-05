// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Account
import Foundation
import Testing

struct POP3RetentionTests {
    @Test func expiredUIDs_returnsOnlyMessagesOlderThanCutoff() {
        let now: Date = Date(timeIntervalSince1970: 10 * 86_400)
        let seen: [String: Date] = [
            "old": now.addingTimeInterval(-8 * 86_400),
            "new": now.addingTimeInterval(-6 * 86_400)
        ]

        #expect(POP3Retention.expiredUIDs(seen: seen, policy: .after(days: 7), now: now) == ["old"])
    }

    @Test func expiredUIDs_keepsMessagesExactlyAtCutoff() {
        let now: Date = Date(timeIntervalSince1970: 10 * 86_400)
        let cutoff: Date = now.addingTimeInterval(-7 * 86_400)
        let seen: [String: Date] = ["boundary": cutoff]

        #expect(POP3Retention.expiredUIDs(seen: seen, policy: .after(days: 7), now: now).isEmpty)
    }

    @Test func expiredUIDs_isEmpty_whenPolicyIsNever() {
        let now: Date = Date(timeIntervalSince1970: 10 * 86_400)
        let seen: [String: Date] = ["old": Date(timeIntervalSince1970: 0)]

        #expect(POP3Retention.expiredUIDs(seen: seen, policy: .never, now: now).isEmpty)
    }

    @Test func expiredUIDs_isEmpty_forOtherPolicies() {
        let now: Date = Date(timeIntervalSince1970: 10 * 86_400)
        let seen: [String: Date] = ["old": Date(timeIntervalSince1970: 0)]

        #expect(POP3Retention.expiredUIDs(seen: seen, policy: .onDelete, now: now).isEmpty)
        #expect(POP3Retention.expiredUIDs(seen: seen, policy: .markAsRead, now: now).isEmpty)
    }

    @Test func expiredIndexes_returnsIndexesInDescendingOrder() {
        let now: Date = Date(timeIntervalSince1970: 10 * 86_400)
        let seen: [String: Date] = [
            "uid-a": now.addingTimeInterval(-9 * 86_400),
            "uid-b": now.addingTimeInterval(-1 * 86_400),
            "uid-c": now.addingTimeInterval(-8 * 86_400)
        ]
        let identifiers: [Int: String] = [1: "uid-a", 2: "uid-b", 3: "uid-c"]

        #expect(
            POP3Retention.expiredIndexes(seen: seen, policy: .after(days: 7), identifiers: identifiers, now: now)
                == [3, 1]
        )
    }
}
