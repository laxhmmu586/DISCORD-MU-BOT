import Capacitor
import FirebaseMessaging
import SwiftUI
import UIKit
import UserNotifications

/// Push notifications without a web page. Native pages leave the web view empty, so the web
/// script (`NativePush.script`) cannot ask for permission, register the phone or open a tapped
/// notification there; this does all three:
/// - asks for permission when the app is opened, also for people already signed in. iOS shows
///   its own question once per install; after a refusal the app's own one leads to Settings;
/// - registers this iPhone's FCM token with the server (POST /notification-api/device);
/// - opens the page a tapped notification points to.
@MainActor
final class NativePushCenter: NSObject, ObservableObject {
    static let shared = NativePushCenter()

    /// The Notifications switch: iOS allows them and this account did not turn them off here.
    @Published private(set) var isOn = false

    /// This iPhone in the server's device list. The web script uses the same id, so signing out
    /// (`AppScope.signOutPage`) turns off the device registered here.
    nonisolated static let deviceID: String = {
        let key = "mufc.push.device"
        if let saved = UserDefaults.standard.string(forKey: key) { return saved }
        let created = UUID().uuidString.lowercased()
        UserDefaults.standard.set(created, forKey: key)
        return created
    }()

    /// Gives the web pages this iPhone's device id before their own scripts run.
    nonisolated static var deviceScript: String {
        "try{if(/^(www\\.)?mufcapp\\.net$/i.test(location.hostname))localStorage.setItem('mufc-push-device','\(deviceID)');}catch(e){}"
    }

    private var syncing: Task<Void, Never>?
    /// Tells a sync that was replaced by a newer one not to clear it.
    private var syncID = 0
    /// The server has turned this iPhone off since the switch was turned off.
    private var turnedOff = false
    /// The account and token the server last accepted, and when.
    private var registered: (uid: String, token: String, at: Date)?
    /// A tapped notification's page, kept until the app is signed in and shows its first page.
    private var pendingPath: String?
    private var openedIDs: Set<String> = []
    private var handler: PushHandler?

    /// Called once the web bridge has loaded its plugins: notification taps come here first.
    func attach(_ router: NotificationRouter) {
        guard handler == nil else { return }
        let created = PushHandler(plugin: router.pushNotificationHandler)
        handler = created
        router.pushNotificationHandler = created
        // Firebase replaces the token now and then: send the new one to the server.
        NotificationCenter.default.addObserver(forName: .MessagingRegistrationTokenRefreshed, object: nil, queue: .main) { _ in
            Task { @MainActor in NativePushCenter.shared.sync() }
        }
    }

    // MARK: Permission and registration

    /// Asks for permission if iOS never asked on this iPhone, then keeps the server's token
    /// current. Safe to call often: after sign-in and each time the app comes to the front.
    func sync() {
        guard syncing == nil else { return }
        startSync(after: nil)
    }

    private func startSync(after previous: Task<Void, Never>?) {
        guard NativeAuth.shared.hasSession else { return }
        syncID += 1
        let id = syncID
        syncing = Task {
            await previous?.value
            if !Task.isCancelled { await run() }
            if syncID == id { syncing = nil }
        }
    }

    /// The account menu's switch. Off stays off on this iPhone for this account, until it is
    /// turned on again; on asks iOS, or opens iPhone Settings when iOS has them turned off.
    func setOn(_ on: Bool) {
        guard let uid = NativeAuth.shared.uid else { return }
        UserDefaults.standard.set(!on, forKey: Self.offKey + uid)
        isOn = on
        registered = nil
        turnedOff = false
        // What was being sent finishes first, so the last choice is the one the server keeps.
        let previous = syncing
        previous?.cancel()
        syncing = nil
        guard on else { startSync(after: previous); return }
        Task {
            let center = UNUserNotificationCenter.current()
            switch await center.notificationSettings().authorizationStatus {
            case .notDetermined: _ = try? await center.requestAuthorization(options: [.alert, .badge, .sound])
            case .denied: openSettings()
            default: break
            }
            await refresh()
            if syncing == nil { startSync(after: previous) }
        }
    }

    /// Reads the switch's state again (it can change in iPhone Settings).
    func refresh() async {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        isOn = Self.allows(status) && !isTurnedOff
    }

    private static let offKey = "mufc.push.off."

    private var isTurnedOff: Bool {
        NativeAuth.shared.uid.map { UserDefaults.standard.bool(forKey: Self.offKey + $0) } ?? false
    }

    private static func allows(_ status: UNAuthorizationStatus) -> Bool {
        [.authorized, .provisional, .ephemeral].contains(status)
    }

    func signedOut() {
        syncing?.cancel()
        syncing = nil
        syncID += 1
        registered = nil
        turnedOff = false
        pendingPath = nil
    }

    private func run() async {
        await refresh()
        if isTurnedOff { await turnOff(); return }
        let center = UNUserNotificationCenter.current()
        var status = await center.notificationSettings().authorizationStatus
        if status == .notDetermined {
            guard await readyToAsk() else { return }
            _ = try? await center.requestAuthorization(options: [.alert, .badge, .sound])
            status = await center.notificationSettings().authorizationStatus
            // Refused just now: leave it for a while.
            if status == .denied { UserDefaults.standard.set(Date(), forKey: Self.remindedKey) }
            await refresh()
        } else if status == .denied {
            await remind()
            return
        }
        guard Self.allows(status) else { return }
        await register()
    }

    private static let remindedKey = "mufc.push.reminded"
    private static let remindEvery: TimeInterval = 7 * 24 * 3600

    /// Notifications were refused earlier: iOS will not ask again, so on opening the app, at most
    /// once a week, offer the way to iPhone Settings.
    private func remind() async {
        if let last = UserDefaults.standard.object(forKey: Self.remindedKey) as? Date,
           Date().timeIntervalSince(last) < Self.remindEvery { return }
        guard await readyToAsk() else { return }
        UserDefaults.standard.set(Date(), forKey: Self.remindedKey)
        WebNavigator.shared.offerNotificationSettings()
    }

    /// Waits until a page is on screen: not behind the Face ID lock, nor over another question
    /// (Enable Face ID login). If that takes over a minute, the next return to the app asks.
    private func readyToAsk() async -> Bool {
        for _ in 0..<120 {
            guard !Task.isCancelled, NativeAuth.shared.hasSession else { return false }
            let nav = WebNavigator.shared
            if UIApplication.shared.applicationState == .active, nav.nativePath != nil,
               !AppLock.covers, !nav.showsDialog { return true }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return false
    }

    /// Tells the server to stop sending to this iPhone; tried again on the next opening if it fails.
    private func turnOff() async {
        guard !turnedOff else { return }
        let body: [String: Any] = ["deviceId": Self.deviceID, "enabled": false]
        guard let response = try? await NativeAPI.request("/notification-api/device", method: "POST", json: body), response.ok,
              !Task.isCancelled else { return }
        turnedOff = true
    }

    private func register() async {
        guard let uid = NativeAuth.shared.uid, let token = await fcmToken(), !Task.isCancelled else { return }
        if let last = registered, last.uid == uid, last.token == token, Date().timeIntervalSince(last.at) < 6 * 3600 { return }
        let body: [String: Any] = ["deviceId": Self.deviceID, "token": token, "platform": "ios-app",
                                   "userAgent": "MUFC iPhone app (iOS \(UIDevice.current.systemVersion))"]
        guard let response = try? await NativeAPI.request("/notification-api/device", method: "POST", json: body), response.ok,
              !Task.isCancelled, NativeAuth.shared.uid == uid else { return }
        registered = (uid, token, Date())
    }

    /// Firebase gives no token until Apple's device token has arrived, a few seconds after launch.
    private func fcmToken() async -> String? {
        for attempt in 0..<6 {
            if Task.isCancelled { return nil }
            if let token = try? await Messaging.messaging().token(), !token.isEmpty { return token }
            UIApplication.shared.registerForRemoteNotifications()
            try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 1_000_000_000)
        }
        return nil
    }

    /// The account menu's Notifications: iOS's question if it was never asked (iPhone Settings
    /// has no Notifications row before that), else this app's page in iPhone Settings.
    func openSettings() {
        Task {
            let center = UNUserNotificationCenter.current()
            if await center.notificationSettings().authorizationStatus == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .badge, .sound])
                await refresh()
                sync()
                return
            }
            guard let url = URL(string: UIApplication.openNotificationSettingsURLString) else { return }
            _ = await UIApplication.shared.open(url)
        }
    }

    // MARK: Tapped notifications

    /// Opens a tapped notification's page. iOS can report the tap that launched the app twice
    /// (scene options and the notification delegate), so each one is opened once.
    func open(_ response: UNNotificationResponse) {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let request = response.notification.request
        guard openedIDs.insert(request.identifier).inserted else { return }
        let target = Self.path(for: request.content.userInfo)
        if WebNavigator.shared.nativePath != nil {
            WebNavigator.shared.openFromNotification(target)
        } else {
            pendingPath = target
        }
    }

    /// The page to open instead of the first native page after launch or sign-in, once.
    func takePendingPath() -> String? {
        defer { pendingPath = nil }
        return pendingPath
    }

    /// Same targets as the web app's service worker. Home and HAS Form are not in the app:
    /// their notifications open Flights.
    private static func path(for data: [AnyHashable: Any]) -> String {
        let url = data["url"] as? String ?? ""
        guard ["/schedule", "/read-sign"].contains(url) else { return "/flights.html" }
        let type = data["eventType"] as? String ?? data["type"] as? String ?? ""
        let request = data["requestId"] as? String ?? ""
        if url == "/schedule", data["source"] as? String == "schedule",
           ["approval_required", "schedule_notification"].contains(type),
           request.range(of: "^[a-zA-Z0-9_-]{1,128}$", options: .regularExpression) != nil {
            return url + "?request=" + request
        }
        return url
    }
}

/// The switch on the account menus' Notifications row.
struct NotificationSwitch: View {
    @ObservedObject private var push = NativePushCenter.shared

    var body: some View {
        Toggle("Notifications", isOn: Binding(get: { push.isOn }, set: { push.setOn($0) }))
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(.css(0x34c759))
            .task { await push.refresh() }
    }
}

/// Stands in front of the Firebase plugin's handler. Taps are opened natively: the plugin would
/// keep them for a web page and replay them whenever one loads later.
private final class PushHandler: NSObject, NotificationHandlerProtocol {
    private let plugin: NotificationHandlerProtocol?

    init(plugin: NotificationHandlerProtocol?) {
        self.plugin = plugin
    }

    func willPresent(notification: UNNotification) -> UNNotificationPresentationOptions {
        plugin?.willPresent(notification: notification) ?? [.banner, .list, .badge, .sound]
    }

    func didReceive(response: UNNotificationResponse) {
        Messaging.messaging().appDidReceiveMessage(response.notification.request.content.userInfo)
        Task { @MainActor in NativePushCenter.shared.open(response) }
    }
}
