import UIKit
import UserNotifications

/// Push plumbing: device token registration and notification taps.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { @MainActor in AppModel.shared.push.didRegister(deviceToken: deviceToken) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        #if DEBUG
        print("Push registration failed: \(error.localizedDescription)")
        #endif
    }

    // Foreground: show a banner unless it's for the space on screen (or a muted one).
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let info = notification.request.content.userInfo
        let groupId = info["gid"] as? String
        let spaceId = info["sid"] as? String
        Task { @MainActor in
            NotificationCenter.default.post(name: .shoutPushReceived, object: nil)
            let show = AppModel.shared.shouldPresentBanner(groupId: groupId, spaceId: spaceId)
            completionHandler(show ? [.banner, .sound, .list] : [.list])
        }
    }

    // Tap: open that space.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let groupId = info["gid"] as? String
        let spaceId = info["sid"] as? String
        Task { @MainActor in
            AppModel.shared.openFromPush(groupId: groupId, spaceId: spaceId)
            completionHandler()
        }
    }
}

extension Notification.Name {
    static let shoutPushReceived = Notification.Name("shout.pushReceived")
}
