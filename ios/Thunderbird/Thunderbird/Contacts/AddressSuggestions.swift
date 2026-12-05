// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// One email address from the device's contacts.
struct ContactAddress: Identifiable, Hashable, Sendable {
    let name: String
    let address: String

    var id: String { address }
}

/// Matches a typed recipient against contacts.
enum AddressSuggestions {
    /// The contacts whose address or name matches the query, best match first.
    ///
    /// - Parameters:
    ///   - query: The text typed into an address field.
    ///   - contacts: The contacts to search.
    ///   - excluding: Addresses that must not be suggested, such as the account's own.
    ///   - limit: The most suggestions to return. Defaults to 8.
    /// - Returns: Matching contacts, deduplicated by address; empty for a blank query.
    static func match(
        _ query: String,
        in contacts: [ContactAddress],
        excluding: Set<String> = [],
        limit: Int = 8
    ) -> [ContactAddress] {
        let trimmed: String = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return [] }
        let excluded: Set<String> = Set(excluding.map { $0.lowercased() })
        var seen: Set<String> = []
        let matches: [(contact: ContactAddress, score: Int)] = contacts.compactMap { contact in
            let address: String = contact.address.lowercased()
            guard !excluded.contains(address), !seen.contains(address) else { return nil }
            let name: String = contact.name.lowercased()
            let score: Int
            if address.hasPrefix(trimmed) {
                score = 0
            } else if name.hasPrefix(trimmed) {
                score = 1
            } else if address.contains(trimmed) {
                score = 2
            } else if name.contains(trimmed) {
                score = 3
            } else {
                return nil
            }
            seen.insert(address)
            return (contact, score)
        }
        return
            matches
            .sorted {
                if $0.score != $1.score {
                    return $0.score < $1.score
                }
                return $0.contact.name.localizedCaseInsensitiveCompare($1.contact.name) == .orderedAscending
            }
            .prefix(limit)
            .map(\.contact)
    }
}
