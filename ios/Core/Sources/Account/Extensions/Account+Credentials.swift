// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

extension Account {
    /// The credentials used for the incoming server.
    ///
    /// Falls back to ``authorization`` when no incoming-specific credential is stored.
    public var incomingAuthorization: Authorization {
        get { storedAuthorization(for: "incoming") }
        set { set(storedAuthorization: newValue, for: "incoming") }
    }

    /// The credentials used for the outgoing server.
    ///
    /// Falls back to ``authorization`` when no outgoing-specific credential is stored.
    public var outgoingAuthorization: Authorization {
        get { storedAuthorization(for: "outgoing") }
        set { set(storedAuthorization: newValue, for: "outgoing") }
    }

    private func storedAuthorization(for kind: String) -> Authorization {
        guard let emailAddress, !emailAddress.value.isEmpty else {
            return authorization
        }
        return URLCredentialStorage.shared.authorization(for: "\(kind):\(emailAddress.value)") ?? authorization
    }

    private func set(storedAuthorization: Authorization, for kind: String) {
        guard let emailAddress, !emailAddress.value.isEmpty else { return }
        let key: String = "\(kind):\(emailAddress.value)"
        URLCredentialStorage.shared.deleteAuthorization(for: key)
        guard !storedAuthorization.password.isEmpty else { return }
        URLCredentialStorage.shared.set(authorization: storedAuthorization, for: key)
    }
}
