// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// Serializes tests that read or write the account manager's shared accounts file.
actor AccountManagerTestGate {
    func acquire() async {
        if !isHeld {
            isHeld = true
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func release() {
        if waiters.isEmpty {
            isHeld = false
        } else {
            waiters.removeFirst().resume()
        }
    }

    private var isHeld: Bool = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
}

let accountManagerTestGate: AccountManagerTestGate = AccountManagerTestGate()

@MainActor
func withAccountManagerTestGate<T>(_ body: () async throws -> T) async rethrows -> T {
    await accountManagerTestGate.acquire()
    do {
        let result: T = try await body()
        await accountManagerTestGate.release()
        return result
    } catch {
        await accountManagerTestGate.release()
        throw error
    }
}
