import AppKit
import Foundation

/// Posts VoiceOver announcements for boundary hints and container notices (`017`, R10).
/// Uses AppKit's `NSAccessibility.Notification.announcementRequested` (macOS 10.7+).
@MainActor
public enum AccessibilityAnnouncer {
    public enum Priority: Sendable {
        /// For work that is still running, so that it never holds back the result (`019` research R18).
        case low
        case high

        var level: NSAccessibilityPriorityLevel { self == .low ? .low : .high }
    }

    public static func announce(_ text: String, priority: Priority) {
        guard !text.isEmpty, let app = NSApp as NSApplication? else { return }
        let userInfo: [NSAccessibility.NotificationUserInfoKey: Any] = [
            .announcement: text,
            .priority: priority.level.rawValue,
        ]
        NSAccessibility.post(element: app, notification: .announcementRequested, userInfo: userInfo)
    }
}
