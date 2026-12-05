// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

@testable import Thunderbird
import Testing

struct AutoRefreshTests {
    @Test func run_callsActionRepeatedly_untilCancelled() async throws {
        let counter: Counter = Counter()
        let task: Task<Void, Never> = Task {
            await AutoRefresh(interval: .milliseconds(10)).run {
                await counter.increment()
            }
        }

        var attempts: Int = 0
        while await counter.value == 0 && attempts < 500 {
            try await Task.sleep(for: .milliseconds(10))
            attempts += 1
        }
        #expect(await counter.value >= 1)

        task.cancel()
        await task.value
        let stopped: Int = await counter.value
        try await Task.sleep(for: .milliseconds(40))

        #expect(await counter.value == stopped)
    }

    @Test func run_stopsWithoutCallingAction_whenCancelledFirst() async throws {
        let counter: Counter = Counter()
        let task: Task<Void, Never> = Task {
            await AutoRefresh(interval: .milliseconds(10)).run {
                await counter.increment()
            }
        }

        task.cancel()
        try await Task.sleep(for: .milliseconds(40))

        #expect(await counter.value == 0)
    }
}

private actor Counter {
    private(set) var value: Int = 0

    func increment() {
        value += 1
    }
}
