// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Account
import Testing

@testable import Thunderbird

struct NewMailTrackerTests {
    @Test func tracker_firstObservation_isSilent() {
        var tracker: NewMailTracker = NewMailTracker()
        let emails: [Email] = [Email(subject: "A", id: "a")]

        #expect(tracker.newEmails(emails, key: "inbox").isEmpty)
    }

    @Test func tracker_returnsOnlyNewEmails_later() {
        var tracker: NewMailTracker = NewMailTracker()
        _ = tracker.newEmails([Email(subject: "A", id: "a")], key: "inbox")

        let new: [Email] = tracker.newEmails(
            [Email(subject: "B", id: "b"), Email(subject: "A", id: "a")],
            key: "inbox"
        )

        #expect(new.map(\.id) == ["b"])
    }

    @Test func tracker_keepsSeparateBaselines_perKey() {
        var tracker: NewMailTracker = NewMailTracker()
        _ = tracker.newEmails([Email(subject: "A", id: "a")], key: "one")
        _ = tracker.newEmails([], key: "two")

        #expect(tracker.newEmails([Email(subject: "A", id: "a")], key: "two").map(\.id) == ["a"])
        #expect(tracker.newEmails([Email(subject: "A", id: "a")], key: "one").isEmpty)
    }

    @Test func tracker_forgetsRemovedEmails() {
        var tracker: NewMailTracker = NewMailTracker()
        _ = tracker.newEmails([Email(subject: "A", id: "a"), Email(subject: "B", id: "b")], key: "inbox")
        _ = tracker.newEmails([Email(subject: "A", id: "a")], key: "inbox")

        #expect(!tracker.newEmails([Email(subject: "B", id: "b")], key: "inbox").isEmpty)
    }
}
