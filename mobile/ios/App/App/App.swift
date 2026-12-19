import SwiftUI
import Capacitor
import LocalAuthentication
import WebKit
import SafariServices

@main
struct CapacitorApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var appLock = AppLock()
    @ObservedObject private var nav = WebNavigator.shared

    var body: some Scene {
        WindowGroup {
            ZStack {
                VStack(spacing: 0) {
                    CapacitorView()
                        // The page starts below the status bar (time, Wi-Fi, battery); the
                        // tab bar, when shown, takes the bottom edge.
                        .ignoresSafeArea(edges: nav.showsTabs ? [] : .bottom)
                        .onOpenURL { url in
                            SceneDelegateProxy.shared.handle(openURL: url)
                        }
                        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                            SceneDelegateProxy.shared.handle(userActivity: activity)
                        }
                    if nav.showsTabs {
                        MUFCTabBar(nav: nav)
                    }
                }
                .background(Color.mufcNavy.ignoresSafeArea())
                // Dark app chrome: white status bar text on the navy band.
                .preferredColorScheme(.dark)
                .sheet(isPresented: $nav.showMore) {
                    MoreView(nav: nav)
                }
                .sheet(item: $nav.external) { link in
                    SafariView(url: link.url).ignoresSafeArea()
                }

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

struct ExternalLink: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

/// Drives the single web view from native controls and tracks which page is open.
@MainActor
final class WebNavigator: ObservableObject {
    static let shared = WebNavigator()

    @Published private(set) var path = ""
    @Published var showMore = false
    @Published var external: ExternalLink?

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
                if Self.isLogin(previous), !self.path.isEmpty, !Self.isLogin(self.path) {
                    self.offerFaceIDLogin()
                }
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

    /// No tab bar before sign-in, on the offline page or on other sites.
    var showsTabs: Bool {
        !path.isEmpty && !["/", "/login.html", "/has-login.html"].contains(path)
    }

    func open(_ destination: AppDestination) {
        showMore = false
        switch destination.target {
        case .page(let page):
            guard let url = URL(string: AppScope.site + page) else { return }
            webView?.load(URLRequest(url: url))
        case .external(let url):
            // Let the More sheet close before showing another sheet.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.external = ExternalLink(url: url) }
        }
    }

    func isCurrent(_ destination: AppDestination) -> Bool {
        if case .page(let page) = destination.target { return path == page.lowercased() }
        return false
    }
}

struct AppDestination: Identifiable {
    enum Target { case page(String), external(URL) }
    let title: String
    let subtitle: String
    let icon: String
    let target: Target
    var id: String { title }

    static func page(_ title: String, _ subtitle: String, _ icon: String, _ path: String) -> AppDestination {
        AppDestination(title: title, subtitle: subtitle, icon: icon, target: .page(path))
    }
}

enum AppMenu {
    static let flights = AppDestination.page("Flights", "航班", "airplane", "/flights.html")
    static let briefing = AppDestination.page("Briefing", "简报", "doc.text", "/briefing.html")
    static let boarding = AppDestination.page("Boarding", "登机扫描", "qrcode.viewfinder", "/scan.html")
    static let baggage = AppDestination.page("Baggage", "行李", "suitcase", "/baggage.html")

    static let tabs = [flights, briefing, boarding, baggage]

    static let sections: [(String, [AppDestination])] = [
        ("Flight · 航班", [
            flights, briefing,
            .page("Schedule", "排班", "calendar", "/schedule.html"),
            .page("Checklist", "检查单", "checklist", "/has-checklist.html"),
            .page("Read & Sign", "阅读签字", "signature", "/read-sign.html")
        ]),
        ("Boarding · 登机", [
            boarding,
            .page("BAB", "人工登机", "list.bullet.rectangle", "/m-board.html"),
            .page("240 Form", "240 表格", "doc.badge.plus", "/240.html"),
            .page("Miss Flight Form", "误机表格", "airplane.departure", "/contact-form.html")
        ]),
        ("Baggage · 行李", [
            baggage,
            .page("LBS", "行李管理", "shippingbox", "/cbs.html"),
            .page("CBS Form", "行李服务表格", "doc.richtext", "/cbs-form.html")
        ]),
        ("Reports · 报告", [
            .page("Report", "查看报告", "chart.bar.doc.horizontal", "/report.html"),
            AppDestination(title: "DA", subtitle: "轮椅数字 · HAS Station", icon: "figure.roll",
                           target: .external(URL(string: "https://has-station.com/has-report")!))
        ]),
        ("Account · 账户", [
            .page("Admin", "管理", "person.badge.key", "/admin.html"),
            .page("Profile", "个人资料", "person.crop.circle", "/profile.html")
        ])
    ]
}

struct MUFCTabBar: View {
    @ObservedObject var nav: WebNavigator

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppMenu.tabs) { item in
                tabButton(title: item.title, icon: item.icon, selected: nav.isCurrent(item)) { nav.open(item) }
            }
            tabButton(title: "More", icon: "square.grid.2x2", selected: nav.showMore) { nav.showMore = true }
        }
        .padding(.top, 6)
        .padding(.bottom, 2)
        .background(Color.mufcNavy.ignoresSafeArea(edges: .bottom))
        .overlay(Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5), alignment: .top)
    }

    private func tabButton(title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 20, weight: .regular))
                Text(title).font(.system(size: 10, weight: .medium))
            }
            .frame(maxWidth: .infinity)
            .foregroundColor(selected ? .white : .white.opacity(0.55))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

struct MoreView: View {
    @ObservedObject var nav: WebNavigator

    var body: some View {
        NavigationView {
            List {
                ForEach(AppMenu.sections, id: \.0) { section in
                    Section(header: Text(section.0)) {
                        ForEach(section.1) { item in
                            Button { nav.open(item) } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: item.icon)
                                        .font(.system(size: 18))
                                        .foregroundColor(.mufcBlue)
                                        .frame(width: 28)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.title).foregroundColor(.primary)
                                        Text(item.subtitle).font(.caption).foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    if case .external = item.target {
                                        Image(systemName: "arrow.up.right.square").foregroundColor(.secondary)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                }
            }
            .navigationTitle("MUFC")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { nav.showMore = false }
                }
            }
        }
    }
}

struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
