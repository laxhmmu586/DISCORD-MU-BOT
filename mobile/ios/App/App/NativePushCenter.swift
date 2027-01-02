import Capacitor
import FirebaseMessaging
import SwiftUI
import UIKit
import UserNotifications

/// Push notifications without a web page. Native pages leave the web view empty, so the web
/// script (`NativePush.script`) cannot ask for permission, register the phone or open a tapped
/// notification there; this does all three:
/// - asks for permission when the app is opened, also for people already signed in: first the
///   app's own page (`NotificationIntro`), then iOS's question, which it shows once per install;
///   after a refusal the page leads to iPhone Settings;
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

    /// Offers notifications if they are not allowed on this iPhone, then keeps the server's token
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
        // This is the question itself: the page need not follow it.
        markAsked()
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
        askAgain()
    }

    /// After signing out, the next sign-in asks again without waiting out the week.
    func askAgain() {
        UserDefaults.standard.removeObject(forKey: Self.askedKey)
    }

    private func run() async {
        await refresh()
        if isTurnedOff { await turnOff(); return }
        let center = UNUserNotificationCenter.current()
        var status = await center.notificationSettings().authorizationStatus
        if status == .notDetermined || status == .denied {
            if await offer(refused: status == .denied) {
                guard status == .notDetermined else { openSettings(); return }
                _ = try? await center.requestAuthorization(options: [.alert, .badge, .sound])
                await refresh()
            }
            status = await center.notificationSettings().authorizationStatus
        }
        guard Self.allows(status) else { return }
        await register()
    }

    private static let askedKey = "mufc.push.reminded"
    private static let askEvery: TimeInterval = 7 * 24 * 3600

    /// Shows the app's own page about notifications, at most once a week until the person signs
    /// out. True when they chose to go on. `refused`: iOS will not ask again, only Settings helps.
    private func offer(refused: Bool) async -> Bool {
        if let last = UserDefaults.standard.object(forKey: Self.askedKey) as? Date,
           Date().timeIntervalSince(last) < Self.askEvery { return false }
        guard await readyToAsk() else { return false }
        // They may have been allowed in iPhone Settings while this waited.
        await refresh()
        guard !isOn, let accepted = await WebNavigator.shared.askForNotifications(refused: refused) else { return false }
        markAsked()
        return accepted
    }

    private func markAsked() {
        UserDefaults.standard.set(Date(), forKey: Self.askedKey)
    }

    /// Waits until a page is on screen: not behind the Face ID lock, nor over another question
    /// (Enable Face ID login). If that takes over a minute, the next return to the app asks.
    /// What's New goes before the questions (`first`).
    func readyToAsk(first: Bool = false) async -> Bool {
        for _ in 0..<120 {
            guard !Task.isCancelled, NativeAuth.shared.hasSession else { return false }
            let nav = WebNavigator.shared
            if UIApplication.shared.applicationState == .active, nav.nativePath != nil,
               !AppLock.covers, !nav.showsDialog, first || !WhatsNew.shared.isWaiting { return true }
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
                markAsked()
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
        let type = data["eventType"] as? String ?? data["type"] as? String ?? ""
        let request = data["requestId"] as? String ?? ""
        // A submitted DENIED form.
        if url == "/app-refuse.html", type == "denied_review", request.range(of: "^[a-f0-9-]{36}$", options: .regularExpression) != nil {
            return url + "?review=" + request
        }
        // Flight Control's answer to a seat request.
        if url == "/app-seat.html", type == "seat_request", request.range(of: "^[a-f0-9-]{36}$", options: .regularExpression) != nil {
            return url + "?request=" + request
        }
        guard ["/schedule", "/read-sign", "/briefing"].contains(url) else { return "/flights.html" }
        if url == "/schedule", data["source"] as? String == "schedule",
           ["approval_required", "schedule_notification"].contains(type),
           request.range(of: "^[a-zA-Z0-9_-]{1,128}$", options: .regularExpression) != nil {
            return url + "?request=" + request
        }
        return url
    }
}

/// Says what notifications bring, before iOS's own question. App Review wants that question to
/// follow such a page always (guideline 5.1.1(iv)), so then Continue is the only way on. After a
/// refusal iOS does not ask again: the page offers iPhone Settings, or Not Now.
struct NotificationIntro: View {
    let refused: Bool
    /// True: go on to iOS's question or Settings. False: not now.
    let choose: (Bool) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 14) {
                    Image(systemName: "bell.badge.fill")
                        .font(.system(size: 44, weight: .semibold))
                        .foregroundColor(.css(0x214fac))
                        .frame(width: 92, height: 92)
                        .background(Circle().fill(Color.css(0xdfe8f8)))
                        .accessibilityHidden(true)
                    Text(refused ? "Turn on notifications?" : "MUFC notifications")
                        .font(.system(size: 25, weight: .bold)).foregroundColor(.css(0x172645))
                        .accessibilityAddTraits(.isHeader)
                    Text(refused
                         ? "MUFC 的通知是关闭的。在 iPhone 设置里打开「允许通知」，才能收到：\nNotifications are off. Turn on Allow Notifications in iPhone Settings to hear about:"
                         : "MUFC 会通知你：\nMUFC can let you know about:")
                        .font(.system(size: 15)).foregroundColor(.css(0x4f6083))
                    VStack(alignment: .leading, spacing: 18) {
                        row("calendar", "Schedule announcements", "排班公告")
                        row("checkmark.circle", "Requests and approvals", "申请和审批")
                        row("signature", "Memo", "需要阅读签字的文件")
                        row("alarm", "Reminders", "提醒")
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.css(0xd3d9e6)))
                    .padding(.top, 8)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                .padding(.top, 44)
                .padding(.bottom, 20)
            }
            VStack(spacing: 6) {
                Button { choose(true) } label: {
                    Text(refused ? "Open Settings / 去设置" : "Continue / 继续")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.css(0x214fac)))
                }
                if refused {
                    Button { choose(false) } label: {
                        Text("Not Now / 以后再说")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.css(0x3a4f7a))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
        }
        .background(Color.css(0xf3f6fc).ignoresSafeArea())
        .environment(\.colorScheme, .light)
    }

    private func row(_ icon: String, _ title: String, _ chinese: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundColor(.css(0x214fac))
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 16, weight: .semibold)).foregroundColor(.css(0x1e2c48))
                Text(chinese).font(.system(size: 13)).foregroundColor(.css(0x4f6083))
            }
            .multilineTextAlignment(.leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Shows `NotificationIntro` and reports the choice once the page is gone, so iOS's question
/// does not come up while it is still closing. After a refusal, swiping it away counts as Not Now.
final class NotificationIntroController: UIHostingController<NotificationIntro> {
    private var accepted = false
    private var finish: ((Bool) -> Void)?

    init(refused: Bool, finish: @escaping (Bool) -> Void) {
        self.finish = finish
        super.init(rootView: NotificationIntro(refused: refused) { _ in })
        rootView = NotificationIntro(refused: refused) { [weak self] accepted in
            self?.accepted = accepted
            self?.dismiss(animated: true)
        }
        overrideUserInterfaceStyle = .light
        isModalInPresentation = !refused
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard isBeingDismissed || presentingViewController == nil else { return }
        finish?(accepted)
        finish = nil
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
