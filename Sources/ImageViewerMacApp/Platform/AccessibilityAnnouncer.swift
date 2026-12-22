import AppKit
import Foundation

/// Posts VoiceOver announcements for boundary hints and container notices (`017`, R10).
/// Uses AppKit's `NSAccessibility.Notification.announcementRequested` (macOS 10.7+).
@MainActor
public enum AccessibilityAnnouncer {
    public static func announce(_ text: String) {
        guard !text.isEmpty, let app = NSApp as NSApplication? else { return }
        let userInfo: [NSAccessibility.NotificationUserInfoKey: Any] = [
            .announcement: text,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ]
        NSAccessibility.post(element: app, notification: .announcementRequested, userInfo: userInfo)
    }
}
