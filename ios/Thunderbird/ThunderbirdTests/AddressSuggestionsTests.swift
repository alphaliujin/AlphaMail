// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Testing

@testable import Thunderbird

struct AddressSuggestionsTests {
    @Test func match_prefersAddressPrefix_andIsCaseInsensitive() {
        let contacts: [ContactAddress] = [
            ContactAddress(name: "张三", address: "zhang@example.com"),
            ContactAddress(name: "Li Si", address: "li@example.com"),
            ContactAddress(name: "Zhang Wei", address: "wei@example.com")
        ]

        #expect(AddressSuggestions.match("ZHANG", in: contacts).map(\.address).first == "zhang@example.com")
        #expect(AddressSuggestions.match("wei", in: contacts).count == 1)
    }

    @Test func match_findsByName_whenAddressDoesNotMatch() {
        let contacts: [ContactAddress] = [ContactAddress(name: "项目组", address: "team@example.com")]

        #expect(AddressSuggestions.match("项目", in: contacts).first?.address == "team@example.com")
    }

    @Test func match_deduplicatesByAddress_andSkipsBlankQuery() {
        let contacts: [ContactAddress] = [
            ContactAddress(name: "A", address: "a@example.com"),
            ContactAddress(name: "A again", address: "A@example.com")
        ]

        #expect(AddressSuggestions.match("a@", in: contacts).count == 1)
        #expect(AddressSuggestions.match("   ", in: contacts).isEmpty)
    }

    @Test func match_excludesOwnAddresses() {
        let contacts: [ContactAddress] = [ContactAddress(name: "Me", address: "me@example.com")]

        #expect(AddressSuggestions.match("me", in: contacts, excluding: ["me@example.com"]).isEmpty)
    }
}
