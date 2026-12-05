// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Thunderbird
import Account
import Testing

struct EmailActionAvailabilityTests {
    @Test func availability_hidesArchiveWithoutRole() {
        let availability: EmailActionAvailability = EmailActionAvailability(
            protocol: .imap,
            roles: [.inbox, .trash]
        )
        #expect(!availability.canArchive)
        #expect(availability.canDelete)
    }

    @Test func availability_hidesMoveForPOP3() {
        let availability: EmailActionAvailability = EmailActionAvailability(
            protocol: .pop3,
            roles: [.inbox]
        )
        #expect(!availability.canMove)
        #expect(!availability.canArchive)
        #expect(availability.canDelete)
    }

    @Test func availability_showsArchiveForIMAPWithArchiveRole() {
        let availability: EmailActionAvailability = EmailActionAvailability(
            protocol: .imap,
            roles: [.inbox, .archive]
        )
        #expect(availability.canArchive)
        #expect(availability.canMove)
    }
}
