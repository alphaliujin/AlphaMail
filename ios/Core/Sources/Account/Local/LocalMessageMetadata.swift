// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// The details shown in a local mailbox list without reading the message.
public struct LocalMessageMetadata: Sendable {
    public let subject: String
    public let recipients: [String]
    public let date: Date

    public init(subject: String, recipients: [String], date: Date = Date()) {
        self.subject = subject
        self.recipients = recipients
        self.date = date
    }
}
