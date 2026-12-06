// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation
import Synchronization

extension Account {
    /// Whether the incoming password is written to the keychain. Older accounts without the setting save it.
    public var incomingPasswordIsSaved: Bool { savesIncomingPassword ?? true }

    /// Whether an incoming-specific password is available in memory or the keychain.
    public var hasIncomingPassword: Bool {
        guard let emailAddress, !emailAddress.value.isEmpty else {
            return !authorization.password.isEmpty
        }
        if Self.incomingPasswords.withLock({ $0[id] }) != nil {
            return true
        }
        return URLCredentialStorage.shared.authorization(for: "incoming:\(emailAddress.value)") != nil
    }

    /// Change whether the incoming password is saved, moving the current password between the keychain and memory.
    ///
    /// - Parameter saved: `true` to write the incoming password to the keychain; `false` to keep it only until the app
    ///   exits and remove any saved copy.
    public mutating func setIncomingPasswordPersistence(saved: Bool) {
        let current: Authorization = incomingAuthorization
        savesIncomingPassword = saved ? nil : false
        guard !current.password.isEmpty else { return }
        incomingAuthorization = current
    }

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

    /// Incoming passwords that the user chose not to save, kept only until the app exits.
    private static let incomingPasswords: Mutex<[UUID: Authorization]> = Mutex([:])

    static func clearIncomingPasswordCache(for id: UUID) {
        incomingPasswords.withLock {
            $0[id] = nil
        }
    }

    private func storedAuthorization(for kind: String) -> Authorization {
        guard let emailAddress, !emailAddress.value.isEmpty else {
            return authorization
        }
        if kind == "incoming", let cached: Authorization = Self.incomingPasswords.withLock({ $0[id] }) {
            return cached
        }
        return URLCredentialStorage.shared.authorization(for: "\(kind):\(emailAddress.value)") ?? authorization
    }

    private func set(storedAuthorization: Authorization, for kind: String) {
        guard let emailAddress, !emailAddress.value.isEmpty else { return }
        let key: String = "\(kind):\(emailAddress.value)"
        if kind == "incoming", !incomingPasswordIsSaved {
            Self.incomingPasswords.withLock {
                $0[id] = storedAuthorization.password.isEmpty ? nil : storedAuthorization
            }
            URLCredentialStorage.shared.deleteAuthorization(for: key)
            return
        }
        if kind == "incoming" {
            Self.clearIncomingPasswordCache(for: id)
        }
        URLCredentialStorage.shared.deleteAuthorization(for: key)
        guard !storedAuthorization.password.isEmpty else { return }
        URLCredentialStorage.shared.set(authorization: storedAuthorization, for: key)
    }
}
