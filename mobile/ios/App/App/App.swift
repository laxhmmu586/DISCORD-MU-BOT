import SwiftUI
import Capacitor
import LocalAuthentication
import WebKit

@main
struct CapacitorApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var appLock = AppLock()
    @ObservedObject private var nav = WebNavigator.shared

    var body: some Scene {
        WindowGroup {
            ZStack {
                ZStack(alignment: .bottom) {
                    CapacitorView()
                        // The page starts below the status bar (time, Wi-Fi, battery) and
                        // runs to the bottom edge, under the floating tab bar.
                        .ignoresSafeArea(edges: .bottom)
                        .onOpenURL { url in
                            SceneDelegateProxy.shared.handle(openURL: url)
                        }
                        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                            SceneDelegateProxy.shared.handle(userActivity: activity)
                        }
                    if nav.showsTabs {
                        MUFCTabBar(nav: nav)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 6)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.easeOut(duration: 0.2), value: nav.showsTabs)
                // The band behind the time and battery takes the colour of the top of the page,
                // with dark status bar text on light pages.
                .background(
                    VStack(spacing: 0) { nav.topColor; nav.bottomColor }.ignoresSafeArea()
                )
                .preferredColorScheme(nav.topIsLight ? .light : .dark)

                if appLock.isCovered {
                    AppLockView(lock: appLock)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: appLock.isCovered)
            .onChange(of: scenePhase) { phase in
                appLock.handle(phase)
            }
        }
    }
}

/// Face ID app lock. The app content is covered whenever MUFC leaves the
/// foreground (so the app switcher never shows staff data) and Face ID,
/// or the iPhone passcode as fallback, is required on launch and after the
/// app has been away for more than `graceSeconds`.
@MainActor
final class AppLock: ObservableObject {
    @Published var isCovered: Bool
    @Published var isLocked: Bool
    @Published var message: String?

    private let graceSeconds: TimeInterval = 30
    private var backgroundedAt: Date?
    private var authenticating = false
    private static let armedKey = "mufc.applock.armed"

    init() {
        // The very first launch has nothing to protect yet (no one has signed in),
        // so the lock arms itself from the second launch on.
        let armed = UserDefaults.standard.bool(forKey: AppLock.armedKey)
        UserDefaults.standard.set(true, forKey: AppLock.armedKey)
        isLocked = armed
        isCovered = armed
    }

    var biometryName: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .touchID: return "Touch ID"
        case .faceID: return "Face ID"
        default: return "密码 / Passcode"
        }
    }

    func handle(_ phase: ScenePhase) {
        switch phase {
        case .background:
            backgroundedAt = Date()
            isCovered = true
        case .inactive:
            if backgroundedAt == nil && !isLocked { isCovered = true }
        case .active:
            if let since = backgroundedAt, Date().timeIntervalSince(since) > graceSeconds {
                isLocked = true
            }
            backgroundedAt = nil
            if isLocked {
                isCovered = true
                unlock()
            } else {
                isCovered = false
            }
        @unknown default:
            break
        }
    }

    func unlock() {
        guard isLocked, !authenticating else { return }
        let context = LAContext()
        context.localizedFallbackTitle = "使用密码 / Use Passcode"
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // No Face ID and no passcode set on this iPhone: nothing to check against.
            finishUnlock()
            return
        }
        authenticating = true
        message = nil
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "解锁 MUFC / Unlock MUFC") { success, authError in
            let code = (authError as? LAError)?.code
            let quiet = code == .appCancel || code == .systemCancel || code == .notInteractive
            Task { @MainActor in
                self.authenticating = false
                if success {
                    self.finishUnlock()
                } else {
                    self.message = quiet ? nil : "未能验证，请重试 / Not verified, try again"
                }
            }
        }
    }

    private func finishUnlock() {
        isLocked = false
        isCovered = false
        message = nil
    }
}

struct AppLockView: View {
    @ObservedObject var lock: AppLock

    var body: some View {
        ZStack {
            Color(red: 0.043, green: 0.102, blue: 0.180).ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 54, weight: .regular))
                    .foregroundColor(.white.opacity(0.9))
                Text("MUFC")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundColor(.white)
                Text("Internal Access Only")
                    .font(.subheadline)
                    .foregroundColor(.white.opacity(0.6))
                if lock.isLocked {
                    Button(action: { lock.unlock() }) {
                        Label("使用 \(lock.biometryName) 解锁", systemImage: "faceid")
                            .font(.headline)
                            .padding(.horizontal, 26)
                            .padding(.vertical, 14)
                            .background(Color(red: 0.184, green: 0.486, blue: 0.965))
                            .foregroundColor(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .padding(.top, 12)
                    if let message = lock.message {
                        Text(message)
                            .font(.footnote)
                            .foregroundColor(.white.opacity(0.75))
                    }
                }
            }
            .padding(32)
        }
        .onAppear {
            // Cold launch: scenePhase does not change, so ask for Face ID here.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                if UIApplication.shared.applicationState == .active { lock.unlock() }
            }
        }
    }
}

// MARK: - Native navigation

extension Color {
    static let mufcNavy = Color(red: 0.043, green: 0.102, blue: 0.180)
    static let mufcBlue = Color(red: 0.184, green: 0.486, blue: 0.965)
}

/// Drives the single web view from native controls and tracks which page is open.
@MainActor
final class WebNavigator: ObservableObject {
    static let shared = WebNavigator()

    @Published private(set) var path = ""
    /// A page pop-up (date picker, request form) asked for the tab bar to step aside.
    @Published var pageHidesTabs = false
    /// Colour of the top of the current page, painted behind the status bar.
    @Published private(set) var topColor = Color.mufcNavy
    @Published private(set) var topIsLight = false
    /// Colour of the bottom of the current page, painted under the tab bar and home indicator.
    @Published private(set) var bottomColor = Color.mufcNavy

    func setBottomColor(_ rgb: String) {
        let parts = rgb.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 3 else { return }
        bottomColor = Color(red: parts[0] / 255, green: parts[1] / 255, blue: parts[2] / 255)
    }

    func setTopColor(_ rgb: String) {
        let parts = rgb.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 3 else { return }
        let (r, g, b) = (parts[0] / 255, parts[1] / 255, parts[2] / 255)
        topColor = Color(red: r, green: g, blue: b)
        topIsLight = (0.299 * r + 0.587 * g + 0.114 * b) > 0.6
    }
    /// False once the schedule service says this person is not on the LAX / MU schedule.
    @Published var showsSchedule = UserDefaults.standard.object(forKey: "mufc.showsSchedule") as? Bool ?? true

    func setShowsSchedule(_ value: Bool) {
        guard value != showsSchedule else { return }
        showsSchedule = value
        UserDefaults.standard.set(value, forKey: "mufc.showsSchedule")
    }

    var visibleTabs: [AppTab] {
        AppTab.all.filter { showsSchedule || $0.title != "Schedule" }
    }

    private weak var webView: WKWebView?
    private var observation: NSKeyValueObservation?

    func attach(_ webView: WKWebView) {
        self.webView = webView
        observation = webView.observe(\.url, options: [.initial, .new]) { [weak self] view, _ in
            let current = view.url
            Task { @MainActor in
                guard let self = self else { return }
                let previous = self.path
                self.path = AppScope.isSite(current) ? (current?.path.lowercased() ?? "") : ""
                if self.path != previous { self.pageHidesTabs = false }
                if Self.isLogin(previous), !self.path.isEmpty, !Self.isLogin(self.path) {
                    self.offerFaceIDLogin()
                }
                self.updateInset()
            }
        }
    }

    static func isLogin(_ path: String) -> Bool {
        ["/login.html", "/login", "/has-login.html", "/has-login"].contains(path)
    }

    /// After a successful password login: keep Face ID login up to date, or offer it once.
    private func offerFaceIDLogin() {
        guard let pending = FaceIDLogin.takePending(), let name = FaceIDLogin.biometryName else { return }
        let (email, password) = pending
        if FaceIDLogin.savedEmail?.lowercased() == email.lowercased() {
            FaceIDLogin.save(email: email, password: password)
            return
        }
        guard !FaceIDLogin.declined(email) else { return }
        let alert = UIAlertController(title: "启用 \(name) 登录？",
                                      message: "下次打开 MUFC 可直接用 \(name) 登录。\nEnable \(name) login for next time?",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "以后再说 / Not now", style: .cancel) { _ in FaceIDLogin.decline(email) })
        alert.addAction(UIAlertAction(title: "启用 / Enable", style: .default) { _ in
            FaceIDLogin.save(email: email, password: password)
        })
        Self.topViewController()?.present(alert, animated: true)
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        var top = scenes.flatMap { $0.windows }.first { $0.isKeyWindow }?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }

    /// No tab bar before sign-in, on the offline page, on other sites, or while a page pop-up is open.
    var showsTabs: Bool {
        !path.isEmpty && !["/", "/login.html", "/has-login.html"].contains(path) && !pageHidesTabs
    }

    func setPageHidesTabs(_ value: Bool) {
        guard value != pageHidesTabs else { return }
        pageHidesTabs = value
        updateInset()
    }

    /// Room under the page so its end can scroll above the floating tab bar.
    private func updateInset() {
        guard let scroll = webView?.scrollView else { return }
        let inset: CGFloat = showsTabs ? 84 : 0
        if scroll.contentInset.bottom != inset {
            scroll.contentInset.bottom = inset
            scroll.verticalScrollIndicatorInsets.bottom = inset
        }
    }

    func open(_ tab: AppTab) {
        guard let url = URL(string: AppScope.site + tab.path) else { return }
        webView?.load(URLRequest(url: url))
    }

    func isCurrent(_ tab: AppTab) -> Bool {
        tab.matches.contains(path)
    }
}

struct AppTab: Identifiable {
    let title: String
    let icon: String
    let path: String
    let matches: [String]
    var id: String { path }

    static let all = [
        AppTab(title: "Flights", icon: "airplane", path: "/flights.html", matches: ["/flights.html", "/flights"]),
        AppTab(title: "Briefing", icon: "list.clipboard", path: "/briefing", matches: ["/briefing", "/briefing.html"]),
        AppTab(title: "Schedule", icon: "calendar.day.timeline.left", path: "/schedule.html", matches: ["/schedule.html", "/schedule"]),
        AppTab(title: "Read & Sign", icon: "signature", path: "/read-sign", matches: ["/read-sign", "/read-sign.html"]),
        AppTab(title: "LBS", icon: "suitcase.fill", path: "/cbs.html", matches: ["/cbs.html", "/cbs", "/lbs", "/lbs.html"])
    ]
}

/// Floating glass tab bar.
struct MUFCTabBar: View {
    @ObservedObject var nav: WebNavigator

    private let selectedBlue = Color(red: 0.18, green: 0.45, blue: 0.78)
    private let idleGray = Color(red: 0.36, green: 0.40, blue: 0.46)

    var body: some View {
        HStack(spacing: 2) {
            ForEach(nav.visibleTabs) { tab in
                let selected = nav.isCurrent(tab)
                Button { nav.open(tab) } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 21, weight: .semibold))
                            .symbolRenderingMode(.hierarchical)
                            .frame(width: 30, height: 26)
                        Text(tab.title)
                            .font(.system(size: 11, weight: selected ? .semibold : .medium))
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .foregroundColor(selected ? selectedBlue : idleGray)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(LinearGradient(colors: [Color(red: 0.89, green: 0.94, blue: 1.0),
                                                          Color(red: 0.84, green: 0.91, blue: 0.99)],
                                                 startPoint: .top, endPoint: .bottom))
                            .shadow(color: Color.white.opacity(0.9), radius: 0, x: 0, y: 1)
                            .opacity(selected ? 1 : 0)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(8)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 28, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Color.white.opacity(0.72))
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [Color.white, Color.white.opacity(0.35)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
        )
        .shadow(color: Color(red: 0.10, green: 0.20, blue: 0.40).opacity(0.22), radius: 18, x: 0, y: 8)
        .environment(\.colorScheme, .light)
        .animation(.easeOut(duration: 0.18), value: nav.path)
    }
}
