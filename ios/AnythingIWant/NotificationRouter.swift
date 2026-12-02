import UIKit
import UserNotifications

/// Handles taps on expiry reminders. Installed as the notification center's
/// delegate at launch (see AppDelegate) so a tap that launches the app is
/// caught too; the route is held until the UI connects `onRoute`.
@MainActor
final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationRouter()

    private var buffered: DeepLinkRoute?

    /// Set by AnythingIWantApp once its stores exist. Any route that arrived
    /// before that (a tap that launched the app) is delivered right away.
    var onRoute: (@MainActor (DeepLinkRoute) -> Void)? {
        didSet {
            if let route = buffered, let onRoute {
                buffered = nil
                onRoute(route)
            }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let link = CupboardItemLink(userInfo: response.notification.request.content.userInfo)
        completionHandler()
        guard let link else { return }
        Task { @MainActor in
            NotificationRouter.shared.deliver(.cupboardItem(link))
        }
    }

    /// Show reminders as a banner even while the app is open.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    private func deliver(_ route: DeepLinkRoute) {
        if let onRoute {
            onRoute(route)
        } else {
            buffered = route
        }
    }
}

@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = NotificationRouter.shared
        return true
    }
}
