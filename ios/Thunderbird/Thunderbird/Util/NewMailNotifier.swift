// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Account
import UserNotifications

/// Posts a local notification when the inbox gains messages while the app is open.
///
/// `MailboxSyncModel` calls ``observe(_:account:mailbox:)`` after every successful inbox sync. The first observation
/// only records a baseline, so launching or switching into the inbox doesn't notify about existing mail. Delivery is
/// gated by the `new_mail_notifications_enabled` setting, but the baseline advances even when notifications are off.
@MainActor
final class NewMailNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared: NewMailNotifier = NewMailNotifier()

    /// The `UserDefaults`/`@AppStorage` key for the "New Mail Notifications" switch.
    static let enabledKey: String = "new_mail_notifications_enabled"

    private var tracker: NewMailTracker = NewMailTracker()

    private var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: Self.enabledKey)
    }

    /// Track the inbox's messages and notify about the ones that weren't there last time.
    ///
    /// - Parameters:
    ///   - emails: The inbox as just loaded.
    ///   - account: The account the inbox belongs to.
    ///   - mailbox: The mailbox that was refreshed; only inboxes are tracked.
    func observe(_ emails: [Email], account: Account, mailbox: Mailbox) {
        guard mailbox.role == .inbox else { return }
        let newEmails: [Email] = tracker.newEmails(emails, key: "\(account.id)-\(mailbox.id)")
        guard isEnabled, !newEmails.isEmpty else { return }
        deliver(newEmails)
    }

    /// Ask for notification permission, returning whether the app may post notifications.
    func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    private func deliver(_ emails: [Email]) {
        let content: UNMutableNotificationContent = UNMutableNotificationContent()
        content.title = String(localized: "notification_new_mail_title")
        content.body = emails.first?.subject ?? String(localized: "notification_new_mail_body")
        content.sound = .default
        let request: UNNotificationRequest = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil,
        )
        UNUserNotificationCenter.current().add(request)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void,
    ) {
        completionHandler([.banner, .sound])
    }
}
