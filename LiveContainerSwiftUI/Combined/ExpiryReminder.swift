//
//  ExpiryReminder.swift
//  Hangar
//
//  Native apps signed with a free Apple ID expire after 7 days. The installer's own warnings don't
//  reach the user (they fail to schedule from its background process), so Hangar schedules its own:
//  notifications 2 days, 1 day and 6 hours before the soonest active app expires, plus a banner in
//  Library from 2 days before. Rescheduled every time Hangar opens or the app list changes.
//

import Foundation
import UserNotifications

enum ExpiryReminder {
    static let enabledKey = "HangarExpiryReminders"
    private static let idPrefix = "hangar-expiry-"
    private static let offsets: [(id: String, seconds: TimeInterval, text: String)] = [
        ("48h", 48 * 3600, "in 2 days"),
        ("24h", 24 * 3600, "tomorrow"),
        ("6h", 6 * 3600, "in 6 hours"),
    ]

    static var isEnabled: Bool {
        LCUtils.appGroupUserDefault.object(forKey: enabledKey) as? Bool ?? true
    }

    /// The active native app that expires first, if any.
    static func soonest(in snapshot: NativeAppsSnapshot?) -> NativeApp? {
        snapshot?.activeApps.min { $0.expirationDate < $1.expirationDate }
    }

    /// Reads the current app list and (re)schedules the reminders. Safe to call often.
    static func update() {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { pending in
            let old = pending.map(\.identifier).filter { $0.hasPrefix(idPrefix) }
            center.removePendingNotificationRequests(withIdentifiers: old)

            guard isEnabled, let app = soonest(in: NativeAppsReader.load().0) else { return }
            let now = Date()
            let upcoming = offsets.filter { app.expirationDate.addingTimeInterval(-$0.seconds) > now }
            guard !upcoming.isEmpty else { return }

            center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                guard granted else { return }
                for offset in upcoming {
                    let content = UNMutableNotificationContent()
                    content.title = "\(app.name) expires \(offset.text)"
                    content.body = "Open Hangar with LocalDevVPN on and tap Refresh all now, or your native apps stop opening."
                    content.sound = .default
                    let fireDate = app.expirationDate.addingTimeInterval(-offset.seconds)
                    let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
                    let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
                    center.add(UNNotificationRequest(identifier: idPrefix + offset.id, content: content, trigger: trigger))
                }
            }
        }
    }

    static func cancelAll() {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { pending in
            center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(idPrefix) })
        }
    }
}
