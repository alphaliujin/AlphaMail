// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import EmailAddress
@testable import SMTP
import Testing

struct SMTPErrorTests {

    // MARK: CustomStringConvertible
    @Test func description() {
        #expect(SMTPError.response("failure-description").description == "Response: failure-description")
    }

    @Test func description_namesRecipient_whenRecipientFailed() {
        let error: SMTPError = .recipientFailed(EmailAddress("you@example.com"), .response("mailbox unavailable"))
        #expect(error.description == "Sending to you@example.com failed: Response: mailbox unavailable")
    }
}
