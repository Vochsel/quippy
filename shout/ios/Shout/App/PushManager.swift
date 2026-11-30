import Foundation
import Observation
import UIKit
import UserNotifications

/// Asks for notification permission (after onboarding), registers with APNs, and sends
/// the hex device token to `POST /api/me/devices` (`env: "sandbox"` in Debug builds).
@Observable
@MainActor
final class PushManager {
    @ObservationIgnored weak var app: AppModel?

    /// The user's in-app switch (Profile → Notifications).
    private(set) var enabled: Bool
    /// iOS-level permission was refused; only Settings can fix it.
    private(set) var deniedBySystem = false
    private(set) var deviceToken: String?

    private static let enabledKey = "shout.push.enabled"
    private static let tokenKey = "shout.push.token"

    #if DEBUG
    static let isSandbox = true
    #else
    static let isSandbox = false
    #endif

    init() {
        enabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
        deviceToken = UserDefaults.standard.string(forKey: Self.tokenKey)
    }

    func requestAuthorization() {
        guard enabled else { return }
        Task {
            let center = UNUserNotificationCenter.current()
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            await refreshStatus()
            if granted { UIApplication.shared.registerForRemoteNotifications() }
        }
    }

    /// On launch: refresh the token if permission was already given.
    func registerIfAuthorized() {
        guard enabled else { return }
        Task {
            await refreshStatus()
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                UIApplication.shared.registerForRemoteNotifications()
            default:
                break
            }
        }
    }

    func refreshStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        deniedBySystem = settings.authorizationStatus == .denied
    }

    func didRegister(deviceToken data: Data) {
        let hex = data.map { String(format: "%02x", $0) }.joined()
        deviceToken = hex
        UserDefaults.standard.set(hex, forKey: Self.tokenKey)
        upload()
    }

    /// Sends the current device token to the server (no-op until signed in).
    func upload() {
        guard enabled, let deviceToken, let app, app.isSignedIn else { return }
        let api = app.api
        Task {
            try? await api.registerDevice(token: deviceToken, sandbox: Self.isSandbox)
        }
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        if on {
            requestAuthorization()
        } else {
            if let app { forgetDevice(using: app.api) }
            UIApplication.shared.unregisterForRemoteNotifications()
        }
    }

    /// Tells the server to stop pushing to this device (on sign-out / notifications off).
    func forgetDevice(using api: APIClient) {
        guard let deviceToken, api.token != nil else { return }
        Task { try? await api.removeDevice(token: deviceToken) }
    }
}
