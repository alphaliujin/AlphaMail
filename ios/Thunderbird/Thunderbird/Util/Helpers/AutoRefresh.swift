// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// Repeats an action while the app stays in the foreground.
struct AutoRefresh: Sendable {
    /// How often the action runs. Defaults to 30 minutes.
    let interval: Duration

    init(interval: Duration = .seconds(1800)) {
        self.interval = interval
    }

    /// Run the action after each interval until the surrounding task is cancelled.
    func run(_ action: @escaping @Sendable @MainActor () async -> Void) async {
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: interval)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await action()
        }
    }
}
