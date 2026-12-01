import AppKit
import Foundation
import UserNotifications
import VeloCore

/// Posts "download finished" and "download failed" notifications with actions
/// to open the file or show it in Finder.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    var onOpen: ((UUID) -> Void)?
    var onReveal: ((UUID) -> Void)?
    var onShow: ((UUID) -> Void)?

    private static let finishedCategory = "velodrop.finished"
    private static let failedCategory = "velodrop.failed"
    private static let openAction = "velodrop.open"
    private static let revealAction = "velodrop.reveal"

    // UNUserNotificationCenter requires a real app bundle. `swift run` and
    // test harnesses start the executable directly and must not crash.
    private var available: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
    }

    func configure() {
        guard available else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let open = UNNotificationAction(identifier: Self.openAction, title: String(localized: "Open File"),
                                        options: [])
        let reveal = UNNotificationAction(identifier: Self.revealAction, title: String(localized: "Show in Finder"),
                                          options: [])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.finishedCategory, actions: [open, reveal],
                                   intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: Self.failedCategory, actions: [],
                                   intentIdentifiers: [], options: []),
        ])
    }

    func requestAuthorization() {
        guard available else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func finished(_ transfer: Transfer) {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Download Finished")
        content.body = transfer.displayName
        if let host = transfer.sourceURL?.host { content.subtitle = host }
        content.categoryIdentifier = Self.finishedCategory
        content.userInfo = ["id": transfer.id.uuidString]
        post(content, id: transfer.id)
    }

    func failed(_ transfer: Transfer, reason: String) {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Download Failed")
        content.subtitle = transfer.displayName
        content.body = reason
        content.categoryIdentifier = Self.failedCategory
        content.userInfo = ["id": transfer.id.uuidString]
        post(content, id: transfer.id)
    }

    private func post(_ content: UNMutableNotificationContent, id: UUID) {
        guard available else { return }
        let request = UNNotificationRequest(identifier: id.uuidString, content: content, trigger: nil)
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    if granted { center.add(request) }
                }
            case .denied:
                break
            default:
                center.add(request)
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler:
                                            @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let action = response.actionIdentifier
        let value = response.notification.request.content.userInfo["id"] as? String
        DispatchQueue.main.async {
            if let value, let id = UUID(uuidString: value) {
                MainActor.assumeIsolated {
                    switch action {
                    case Self.openAction: Notifier.shared.onOpen?(id)
                    case Self.revealAction: Notifier.shared.onReveal?(id)
                    default: Notifier.shared.onShow?(id)
                    }
                }
            }
            completionHandler()
        }
    }
}
