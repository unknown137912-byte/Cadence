import Foundation
import UserNotifications

@MainActor
final class NotificationService {
    func requestAuthorization() async -> Bool {
        do {
            return try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        } catch {
            return false
        }
    }

    func notifyDownloadCompleted(_ item: MediaItem) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized else { return }
        let content = UNMutableNotificationContent()
        content.title = "Download complete"
        content.body = "\(item.title) is ready in Cadence."
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "download-\(item.stableID)",
            content: content,
            trigger: nil
        )
        try? await center.add(request)
    }

    func notifyNewRelease(_ item: MediaItem, artistName: String) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized else { return }
        let content = UNMutableNotificationContent()
        content.title = "New release from \(artistName)"
        content.body = item.title
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "release-\(item.stableID)",
            content: content,
            trigger: nil
        )
        try? await center.add(request)
    }
}
