//
//  ExpiryReminder.swift
//  Hangar
//
//  Native apps signed with a free Apple ID expire after 7 days. The installer's own warnings don't
//  reach the user (they fail to schedule from its background process), so Hangar does its own:
//  - notifications 2 days, 1 day and 6 hours before the soonest active app expires, and when it expires;
//  - a number on Hangar's icon for the last 3 days (3 → 2 → 1), like an unread count. It changes
//    by itself through silent badge-only notifications, and stays at 1 once something has expired;
//  - a banner in Library from 2 days before.
//  Everything is rescheduled every time Hangar opens or the app list changes (for example after a refresh).
//

import Foundation
import UserNotifications
import UIKit

enum ExpiryReminder {
    static let enabledKey = "HangarExpiryReminders"
    private static let idPrefix = "hangar-expiry-"
    private static let badgeDays = 3
    private static let alerts: [(id: String, seconds: TimeInterval, text: String)] = [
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

    /// Days left, rounded up (23 hours left counts as 1 day). 0 or less means expired.
    static func daysLeft(until date: Date, from now: Date = Date()) -> Int {
        Int((date.timeIntervalSince(now) / 86400).rounded(.up))
    }

    /// The number Hangar's icon should show right now: days left in the last 3 days, 1 once expired, else none.
    static func badgeNow(for app: NativeApp?, now: Date = Date()) -> Int {
        guard let app else { return 0 }
        let days = daysLeft(until: app.expirationDate, from: now)
        if days <= 0 { return 1 }
        return days <= badgeDays ? days : 0
    }

    /// Reads the current app list and (re)schedules reminders and the icon number. Safe to call often.
    static func update() {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { pending in
            let old = pending.map(\.identifier).filter { $0.hasPrefix(idPrefix) }
            center.removePendingNotificationRequests(withIdentifiers: old)

            let app = isEnabled ? soonest(in: NativeAppsReader.load().0) : nil
            guard let app else {
                setBadge(center, 0)
                return
            }

            center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
                guard granted else { return }
                let now = Date()
                setBadge(center, badgeNow(for: app, now: now))

                // Reminder banners
                for alert in alerts {
                    let fireDate = app.expirationDate.addingTimeInterval(-alert.seconds)
                    guard fireDate > now else { continue }
                    let content = UNMutableNotificationContent()
                    content.title = "\(app.name) expires \(alert.text)"
                    content.body = "Open Hangar with LocalDevVPN on and tap Refresh all now, or your native apps stop opening."
                    content.sound = .default
                    content.badge = NSNumber(value: badgeNow(for: app, now: fireDate.addingTimeInterval(1)))
                    schedule(center, id: alert.id, at: fireDate, content: content)
                }

                // Silent icon-number steps: 3, 2, 1 days before expiry
                for days in (1...badgeDays).reversed() {
                    let fireDate = app.expirationDate.addingTimeInterval(-Double(days) * 86400)
                    guard fireDate > now else { continue }
                    let content = UNMutableNotificationContent()
                    content.badge = NSNumber(value: days)
                    schedule(center, id: "badge-\(days)", at: fireDate, content: content)
                }

                // The moment it expires
                if app.expirationDate > now {
                    let content = UNMutableNotificationContent()
                    content.title = "\(app.name) has expired"
                    content.body = "Open Hangar with LocalDevVPN on and tap Refresh all now. If Hangar itself won't open, re-sign it with iLoader."
                    content.sound = .default
                    content.badge = 1
                    schedule(center, id: "expired", at: app.expirationDate, content: content)
                }
            }
        }
    }

    static func cancelAll() {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { pending in
            center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(idPrefix) })
        }
        setBadge(center, 0)
    }

    private static func setBadge(_ center: UNUserNotificationCenter, _ count: Int) {
        if #available(iOS 16.0, *) {
            center.setBadgeCount(count)
        } else {
            DispatchQueue.main.async { UIApplication.shared.applicationIconBadgeNumber = count }
        }
    }

    private static func schedule(_ center: UNUserNotificationCenter, id: String, at date: Date, content: UNNotificationContent) {
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        center.add(UNNotificationRequest(identifier: idPrefix + id, content: content, trigger: trigger))
    }
}
