// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Contacts
import Foundation
import Observation

/// Reads the device's contacts for address suggestions.
///
/// Access is requested once. When the user denies it, the directory stays empty so composing still works with manual
/// entry.
@MainActor
@Observable
final class ContactDirectory {
    private(set) var contacts: [ContactAddress] = []
    private var didLoad: Bool = false

    /// Load contacts once, asking for access if it hasn't been asked before.
    func load() async {
        guard !didLoad else { return }
        didLoad = true
        let store: CNContactStore = CNContactStore()
        let granted: Bool = await withCheckedContinuation { continuation in
            store.requestAccess(for: .contacts) { granted, _ in
                continuation.resume(returning: granted)
            }
        }
        guard granted else { return }
        let keys: [CNKeyDescriptor] = [
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor
        ]
        let fetched: [CNContact] = (try? store.unifiedContacts(matching: NSPredicate(value: true), keysToFetch: keys)) ?? []
        contacts = fetched.flatMap { contact in
            let name: String = [contact.givenName, contact.familyName].filter { !$0.isEmpty }.joined(separator: " ")
            return contact.emailAddresses.map { ContactAddress(name: name, address: $0.value as String) }
        }
    }

    /// The contacts matching a partially typed address.
    func suggestions(for query: String, excluding: Set<String> = []) -> [ContactAddress] {
        AddressSuggestions.match(query, in: contacts, excluding: excluding)
    }
}
