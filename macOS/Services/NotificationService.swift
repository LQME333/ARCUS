import AppKit
import Foundation
import UserNotifications

@MainActor
final class NotificationService: NSObject, UNUserNotificationCenterDelegate {
    private static let offerCategory = "arcus.incoming"
    private static let acceptAction = "arcus.accept"
    private static let rejectAction = "arcus.reject"
    private let center = UNUserNotificationCenter.current()
    var decision: ((UUID, Bool) -> Void)?

    func configure() {
        center.delegate = self
        let category = UNNotificationCategory(
            identifier: Self.offerCategory,
            actions: [
                UNNotificationAction(identifier: Self.acceptAction, title: String(localized: "transfer_accept")),
                UNNotificationAction(identifier: Self.rejectAction, title: String(localized: "transfer_reject"))
            ],
            intentIdentifiers: []
        )
        center.setNotificationCategories([category])
        Task {
            let settings = await center.notificationSettings()
            if settings.authorizationStatus == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
            }
        }
    }

    func offer(_ offer: IncomingOffer) async {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "transfer_offer_title")
        let size = ByteCountFormatter.string(fromByteCount: offer.total, countStyle: .file)
        content.body = String(format: String(localized: "transfer_offer_body"), offer.device.alias, offer.displayName, size)
        content.categoryIdentifier = Self.offerCategory
        content.sound = .default
        try? await center.add(UNNotificationRequest(identifier: offer.id.uuidString, content: content, trigger: nil))
    }

    func remove(_ id: UUID) {
        center.removePendingNotificationRequests(withIdentifiers: [id.uuidString])
        center.removeDeliveredNotifications(withIdentifiers: [id.uuidString])
    }

    func completed(_ url: URL, count: Int) async {
        let content = UNMutableNotificationContent()
        content.title = count == 1 ?
            String(format: String(localized: "transfer_received"), url.lastPathComponent) :
            String(format: String(localized: "transfer_batch_received"), count.formatted())
        content.userInfo = ["file": url.path]
        try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let request = response.notification.request
        let action = response.actionIdentifier
        let id = UUID(uuidString: request.identifier)
        let path = request.content.userInfo["file"] as? String
        await MainActor.run {
            if let id, action == Self.acceptAction || action == Self.rejectAction {
                decision?(id, action == Self.acceptAction)
            } else if let path, action == UNNotificationDefaultActionIdentifier {
                NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)])
            }
        }
    }
}
