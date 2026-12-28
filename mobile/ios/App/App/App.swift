import SwiftUI
import Capacitor
import LocalAuthentication
import SafariServices
import WebKit

@main
struct CapacitorApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var appLock = AppLock()
    @ObservedObject private var nav = WebNavigator.shared

    var body: some Scene {
        WindowGroup {
            if let shot = ProcessInfo.processInfo.environment["MUFC_SHOT"] {
                ZStack(alignment: .bottom) {
                    if shot.hasPrefix("baggage") { NativeBaggageView(nav: nav) } else if shot.hasPrefix("report") { NativeReportView(nav: nav) } else if shot.hasPrefix("notes") { NativeNotesView(nav: nav) } else if shot.hasPrefix("broadcast") { NativeNotesView(nav: nav, book: .broadcast) } else if shot == "lbs" { NativeLBSView(nav: nav) } else if shot == "briefing" { NativeBriefingView(nav: nav) } else if shot.hasPrefix("fc") { NativeDashboardView(nav: nav) } else if shot.hasPrefix("login") { NativeLoginView(kind: .mufc, nav: nav) } else if shot == "lock" { AppLockView(lock: appLock).onAppear { appLock.isLocked = true } } else if shot == "forms" { NativeFormsView(nav: nav) } else if shot == "schedule" { NativeScheduleView(nav: nav) } else { NativeFlightsView(nav: nav) }
                    if shot != "lock", !shot.hasPrefix("login") { MUFCTabBar(nav: nav).padding(.horizontal, 12).padding(.bottom, 6) }
                }
                .onAppear { nav.previewPath(shot == "schedule" ? "/schedule.html" : shot == "lbs" ? "/cbs.html" : shot == "briefing" ? "/briefing.html" : shot.hasPrefix("baggage") ? "/baggage.html" : shot.hasPrefix("report") ? "/report.html" : shot.hasPrefix("notes") ? "/app-notes.html" : shot.hasPrefix("broadcast") ? "/app-broadcast.html" : "/flights.html") }
                .preferredColorScheme(["schedule", "lbs", "briefing"].contains(shot) ? .light : .dark)
            } else {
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
                    if let page = nav.nativePage {
                        NativePageView(page: page, nav: nav)
                            .id("\(page)#\(nav.nativeVisit)")
                            .transition(.opacity)
                    } else if let login = nav.loginKind {
                        NativeLoginView(kind: login, nav: nav)
                            .id(login == .mufc ? "login" : "has-login")
                            .transition(.opacity)
                    }
                    if nav.showsTabs {
                        MUFCTabBar(nav: nav)
                            .padding(.horizontal, 12)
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
                // The lock page and the MUFC login are dark, whatever page is under them.
                .preferredColorScheme(appLock.isCovered || (nav.nativePage == nil && nav.loginKind == .mufc) ? .dark : nav.nativePage.map { $0.isLight ? .light : .dark } ?? (nav.topIsLight ? .light : .dark))

                if appLock.isCovered {
                    AppLockView(lock: appLock)
                        // Appears at once (no fade over the content), fades away after unlocking.
                        .transition(.asymmetric(insertion: .identity, removal: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.2), value: appLock.isCovered)
            .modifier(AccountActionsHost(nav: nav))
            .onChange(of: scenePhase) { phase in
                appLock.handle(phase)
                if phase == .active {
                    WhatsNew.shared.check()
                    AppUpdate.shared.check()
                    NativePushCenter.shared.sync()
                }
            }
            }
        }
    }
}

/// Face ID app lock. Away for `graceSeconds` or less: nothing is shown on return.
/// Longer, or on launch: the lock page covers the app and Face ID (or the iPhone
/// passcode as fallback) is required.
@MainActor
final class AppLock: ObservableObject {
    @Published var isCovered: Bool { didSet { Self.covers = isCovered } }
    /// Whether the lock page is over the app now (for code outside the views).
    private(set) static var covers = false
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
        Self.covers = armed
    }

    var biometryName: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .touchID: return "Touch ID"
        case .faceID: return "Face ID"
        default: return "Passcode"
        }
    }

    func handle(_ phase: ScenePhase) {
        switch phase {
        case .background:
            // Short trips away show no lock page; only the time is noted.
            if backgroundedAt == nil { backgroundedAt = Date() }
        case .inactive:
            break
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
        if ProcessInfo.processInfo.environment["MUFC_SHOT"] != nil { return }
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
        // The "Sapphire Security" design (899 × 1750): sizes follow the width of the screen, heights
        // on the page follow its height, so the parts keep their places on every iPhone.
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let scale = w / 899
            let y = { (design: CGFloat) -> CGFloat in design / 1750 * h }
            ZStack(alignment: .top) {
                Image("LockBackground")
                    .resizable()
                    .scaledToFill()
                    .frame(width: w, height: h)
                    .clipped()
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 12 * scale) {
                    Text("MUFC")
                        .font(.system(size: 104 * scale, weight: .bold).width(.expanded))
                    Text("Internal Access Only")
                        .font(.system(size: 47 * scale))
                        .opacity(0.92)
                }
                .foregroundColor(.css(0xf7fbff))
                .shadow(color: .css(0x001023, 0.5), radius: 5)
                .lineLimit(1)
                .frame(width: w - 138 * scale, alignment: .leading)
                .position(x: w / 2, y: y(293))
                Image("LockShield")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 460 * scale)
                    .position(x: w / 2, y: y(762))
                    .accessibilityHidden(true)
                if lock.isLocked {
                    unlockButton(scale)
                        .position(x: w / 2, y: y(1443))
                    if let message = lock.message {
                        Text(message)
                            .font(.footnote)
                            .foregroundColor(.css(0xd3e2ee))
                            .position(x: w / 2, y: y(1443) + 88 * scale)
                    }
                }
            }
            .frame(width: w, height: h)
        }
        .ignoresSafeArea()
        .onAppear {
            // Cold launch: scenePhase does not change, so ask for Face ID here.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                if UIApplication.shared.applicationState == .active { lock.unlock() }
            }
        }
    }

    private func unlockButton(_ scale: CGFloat) -> some View {
        Button(action: { lock.unlock() }) {
            HStack(spacing: 48 * scale) {
                Image(systemName: lock.biometryName == "Touch ID" ? "touchid" : lock.biometryName == "Face ID" ? "faceid" : "lock")
                    .font(.system(size: 60 * scale, weight: .regular))
                Text("Unlock with \(lock.biometryName)")
                    .font(.system(size: 41 * scale, weight: .medium))
            }
            .foregroundColor(.css(0xf7fbff))
            .frame(width: 676 * scale, height: 120 * scale)
            .background(
                Capsule().fill(LinearGradient(stops: [
                    .init(color: .css(0x547c9d, 0.9), location: 0), .init(color: .css(0x335f80, 0.91), location: 0.1),
                    .init(color: .css(0x143750, 0.95), location: 0.32), .init(color: .css(0x07283e, 0.95), location: 0.61),
                    .init(color: .css(0x19405b, 0.93), location: 0.85), .init(color: .css(0x416e90, 0.83), location: 1)
                ], startPoint: .top, endPoint: .bottom))
            )
            .overlay(Capsule().strokeBorder(LinearGradient(stops: [
                .init(color: .css(0xf8fdff), location: 0), .init(color: .css(0xc3deed), location: 0.18), .init(color: .css(0x678da9), location: 0.46),
                .init(color: .css(0xa2c2d8), location: 0.68), .init(color: .css(0x577c99), location: 1)
            ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.2))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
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

    func previewPath(_ p: String) { nativePath = p }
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
                if self.webVersionPath != nil, !NativeRoute.isWebVersion(self.path) { self.webVersionPath = nil }
                if Self.isLogin(self.path), self.nativePath != nil { self.nativePath = nil }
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

    /// Shows the page that offers notifications and waits for the choice; nil if it could not be shown.
    func askForNotifications(refused: Bool) async -> Bool? {
        // Another question (a new version) can have come up meanwhile: ask on the next opening.
        guard !showsDialog, let top = Self.topViewController() else { return nil }
        return await withCheckedContinuation { continuation in
            let page = NotificationIntroController(refused: refused) { continuation.resume(returning: $0) }
            top.present(page, animated: true)
            // UIKit refuses quietly when another screen is just opening or closing.
            if page.presentingViewController == nil { continuation.resume(returning: nil) }
        }
    }

    static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        var top = scenes.flatMap { $0.windows }.first { $0.isKeyWindow }?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }

    /// An alert or sheet is on screen.
    var showsDialog: Bool { Self.topViewController()?.presentingViewController != nil }

    /// No tab bar before sign-in, on the offline page, on other sites, or while a page pop-up is open.
    var showsTabs: Bool {
        if nativePath != nil { return !pageHidesTabs }
        return !path.isEmpty && !["/", "/login.html", "/has-login.html"].contains(path) && !pageHidesTabs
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
        webVersionPath = nil
        load(path: tab.path)
    }

    /// Today's flights to choose from when SCAN is tapped before a flight was picked.
    @Published var scanFlights: [[String: Any]] = []
    private var openingScan = false

    /// The SCAN button: Boarding for the picked flight. With none picked yet, today's only
    /// flight is taken; with several the person chooses; with none Flights opens.
    func openScan() {
        webVersionPath = nil
        if NativeSession.flight != nil || !NativeAuth.shared.hasSession {
            load(path: "/scan.html")
            return
        }
        guard !openingScan else { return }
        openingScan = true
        Task { @MainActor in
            let response = try? await NativeAPI.request("/flights")
            openingScan = false
            let flights = (response?.object["flights"] as? [[String: Any]] ?? []).filter {
                NativeSession.flightNumbers.contains($0["flightNo"] as? String ?? "") && $0["flightDate"] as? String == NativeSession.today
            }
            if flights.count > 1 { scanFlights = flights } else if let only = flights.first { scan(only) } else { load(path: "/flights.html") }
        }
    }

    func scan(_ flight: [String: Any]) {
        scanFlights = []
        NativeSession.select(flight)
        load(path: "/scan.html")
    }

    // MARK: Native pages

    /// The native page being shown (its site path, e.g. /flights.html). The web view is not
    /// loaded for it: native pages fetch their own data (NativeAPI).
    @Published private(set) var nativePath: String?

    /// The query of the address the native page was opened with (e.g. quick=… on Briefing).
    @Published private(set) var nativeQuery: [String: String] = [:]

    /// Goes up when a notification opens a page, so a page already on screen starts again with its query.
    @Published private(set) var nativeVisit = 0

    func openFromNotification(_ target: String) {
        webVersionPath = nil
        nativeVisit += 1
        load(path: target)
    }

    /// A native page came on screen: open the page of the notification that launched the app
    /// instead, if any, and see to the notification permission.
    private func nativePageShown() {
        if let target = NativePushCenter.shared.takePendingPath() { openFromNotification(target) }
        WhatsNew.shared.check()
        AppUpdate.shared.check()
        NativePushCenter.shared.sync()
    }

    /// The page the person switched to its web version (only for what the native page cannot do yet);
    /// cleared when they leave it, so the next visit is native again.
    @Published var webVersionPath: String? {
        didSet { NativeRoute.webVersionPath = webVersionPath }
    }

    /// The page on screen: the native page, or the web page.
    var currentPath: String { nativePath ?? path }

    /// The sign-in page on screen, drawn natively over the web login page.
    var loginKind: LoginKind? { nativePath == nil ? LoginKind(path: path) : nil }

    /// Runs a script in the web page (mufcapp.net only) and returns its result.
    func evaluateOnPage(_ source: String) async -> Any? {
        guard let webView = webView, AppScope.isSite(webView.url) else { return nil }
        return try? await webView.evaluateJavaScript(source)
    }

    var nativePage: NativePage? {
        guard let native = nativePath else { return nil }
        return NativePage(path: native)
    }

    /// Asked for every main-frame load: a page with a native version is shown natively instead,
    /// once the app holds a sign-in (else the web page loads, signs in and reports it).
    func interceptsLoad(_ url: URL) -> Bool {
        guard NativeRoute.intercepts(url) else {
            if nativePath != nil { nativePath = nil; updateInset() }
            return false
        }
        showNative(url)
        return true
    }

    /// Shows the native version of a site page.
    func showNative(_ url: URL) {
        nativePath = url.path.lowercased()
        nativeQuery = Dictionary((URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        pageHidesTabs = false
        updateInset()
        nativePageShown()
    }

    /// Opens a page of the site: natively when it has a native version, else in the web view.
    func load(path target: String) {
        guard let url = URL(string: AppScope.site + target) else { return }
        if interceptsLoad(url) { return }
        webView?.load(URLRequest(url: url))
    }

    /// Shows the current native page's web version.
    func showWebVersion() {
        guard let native = nativePath, let url = URL(string: AppScope.site + native) else { return }
        webVersionPath = native
        nativePath = nil
        webView?.load(URLRequest(url: url))
    }

    /// The site reported a signed-in user. If the web page on screen has a native version,
    /// switch to it now and leave the web view empty.
    func nativeSessionReady() {
        guard nativePath == nil, NativePage(path: path) != nil, !NativeRoute.isWebVersion(path) else { return }
        if let url = webView?.url, url.path.lowercased() == path {
            nativeQuery = Dictionary((URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        }
        nativePath = path
        pageHidesTabs = false
        updateInset()
        webView?.loadHTMLString("<html><body style=\"background:#08172a\"></body></html>", baseURL: nil)
        nativePageShown()
    }

    /// The app's sign-in was refused (expired or revoked): sign in again on the website.
    func nativeSignedOutLocally() {
        if ProcessInfo.processInfo.environment["MUFC_SHOT"] != nil { return }
        nativePath = nil
        load(path: "/login.html?next=%2Fflights.html")
    }

    /// The site reported a sign-out: leave native pages for the login page.
    func nativeSignedOut() {
        NativePushCenter.shared.askAgain()
        guard nativePath != nil else { return }
        nativePath = nil
        load(path: "/login.html")
    }

    /// The account menu's Log Out: what the website's logout() does (turn off this iPhone's
    /// notifications for the account, forget the session keys, Firebase signOut, then the login
    /// page), run on a small page at the site's address because native pages have no web page.
    func signOut() {
        NativePushCenter.shared.signedOut()
        NativeAuth.shared.clear()
        NativeSession.select(nil)
        nativePath = nil
        webVersionPath = nil
        pageHidesTabs = false
        updateInset()
        webView?.loadHTMLString(AppScope.signOutPage, baseURL: URL(string: AppScope.site + "/app-sign-out"))
    }

    /// The selected flight in the web session too (sessionStorage 'mufc-online-flight'), set
    /// before page scripts run, so web pages opened later know it.
    func setWebFlight(_ json: String?) {
        guard let controller = webView?.configuration.userContentController else { return }
        let value = json.map { "sessionStorage.setItem('mufc-online-flight', \(Self.jsString($0)));" }
            ?? "sessionStorage.removeItem('mufc-online-flight');"
        let source = "try{if(/^(www\\.)?mufcapp\\.net$/i.test(location.hostname)){\(value)}}catch(e){}"
        controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if AppScope.isSite(webView?.url) { webView?.evaluateJavaScript(source, completionHandler: nil) }
    }

    private static func jsString(_ text: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [text])) ?? Data("[\"\"]".utf8)
        let array = String(data: data, encoding: .utf8) ?? "[\"\"]"
        return String(array.dropFirst().dropLast())
    }

    func isCurrent(_ tab: AppTab) -> Bool {
        tab.matches.contains(currentPath)
    }
}

struct AppTab: Identifiable {
    let title: String
    let icon: String
    let path: String
    let matches: [String]
    var id: String { path }

    static let all = [
        AppTab(title: "Flights", icon: "airplane", path: "/flights.html", matches: ["/flights.html", "/flights", "/index.html", "/index", "/baggage.html", "/baggage", "/forms.html", "/app-notes.html", "/app-broadcast.html"]),
        AppTab(title: "Briefing", icon: "list.clipboard", path: "/briefing", matches: ["/briefing", "/briefing.html"]),
        AppTab(title: "Schedule", icon: "calendar.day.timeline.left", path: "/schedule.html", matches: ["/schedule.html", "/schedule"]),
        AppTab(title: "LBS", icon: "suitcase.fill", path: "/cbs.html", matches: ["/cbs.html", "/cbs", "/lbs", "/lbs.html"])
    ]
    static let scanPaths = ["/scan.html", "/scan", "/m-board.html", "/m-board"]
}

/// The bar's outline: a rounded bar whose top edge curves up and around the SCAN button
/// (the owner's picture, 2026-12-22). The rectangle includes the raised part on top.
struct TabBarOutline: Shape {
    /// How far the raised part stands above the bar's top edge.
    let lift: CGFloat
    /// The radius of the raised part, and of the soft curve that leads into it.
    let radius: CGFloat
    let curve: CGFloat
    let corner: CGFloat

    func path(in rect: CGRect) -> Path {
        let top = rect.minY + lift
        let center = CGPoint(x: rect.midX, y: rect.minY + radius)
        // The curve's circle touches the top edge and the raised circle.
        let dy = center.y - top + curve
        let dx = sqrt(max(0, (radius + curve) * (radius + curve) - dy * dy))
        let angle = Angle(radians: Double(atan2(dy, dx)))
        let quarter = Angle.degrees(90)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + corner, y: top))
        path.addLine(to: CGPoint(x: center.x - dx, y: top))
        path.addRelativeArc(center: CGPoint(x: center.x - dx, y: top - curve), radius: curve, startAngle: quarter, delta: angle - quarter)
        path.addRelativeArc(center: center, radius: radius, startAngle: .degrees(180) + angle, delta: .degrees(180) - angle - angle)
        path.addRelativeArc(center: CGPoint(x: center.x + dx, y: top - curve), radius: curve, startAngle: .degrees(180) - angle, delta: angle - quarter)
        path.addLine(to: CGPoint(x: rect.maxX - corner, y: top))
        path.addRelativeArc(center: CGPoint(x: rect.maxX - corner, y: top + corner), radius: corner, startAngle: .degrees(-90), delta: quarter)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - corner))
        path.addRelativeArc(center: CGPoint(x: rect.maxX - corner, y: rect.maxY - corner), radius: corner, startAngle: .degrees(0), delta: quarter)
        path.addLine(to: CGPoint(x: rect.minX + corner, y: rect.maxY))
        path.addRelativeArc(center: CGPoint(x: rect.minX + corner, y: rect.maxY - corner), radius: corner, startAngle: quarter, delta: quarter)
        path.addLine(to: CGPoint(x: rect.minX, y: top + corner))
        path.addRelativeArc(center: CGPoint(x: rect.minX + corner, y: top + corner), radius: corner, startAngle: .degrees(180), delta: quarter)
        path.closeSubpath()
        return path
    }
}

/// Floating glass tab bar with the raised SCAN button in the middle, in the indigo glass of the
/// home page, or in white glass on the light pages. The icons are the app's own (the owner did not like the line icons of the SVG
/// design, 2026-12-22). Without Schedule, LBS has the right half to itself, so SCAN stays in the middle.
struct MUFCTabBar: View {
    @ObservedObject var nav: WebNavigator

    /// White glass on light pages (Briefing, Schedule, LBS …), indigo glass on dark ones.
    private var light: Bool { nav.nativePage?.isLight ?? nav.topIsLight }
    private var selectedBlue: Color { light ? Color(red: 0.18, green: 0.45, blue: 0.78) : .css(0xbcddff) }
    private var idle: Color { light ? Color(red: 0.36, green: 0.40, blue: 0.46) : .css(0xf4f8ff) }
    private let orb: CGFloat = 76
    /// The glass rim around the button, and how far the rim stands above the bar.
    private let rim: CGFloat = 3
    private let lift: CGFloat = 18

    var body: some View {
        let tabs = nav.visibleTabs
        HStack(spacing: 2) {
            half(Array(tabs.prefix(2)))
            Color.clear.frame(width: orb + 4, height: 1)
            half(Array(tabs.dropFirst(2)))
        }
        .padding(8)
        .background(
            glass.padding(.top, -lift)
        )
        .overlay(alignment: .top) { scanButton.offset(y: rim - lift) }
        .environment(\.colorScheme, light ? .light : .dark)
        .animation(.easeOut(duration: 0.18), value: nav.currentPath)
        .confirmationDialog("Scan which flight?", isPresented: Binding(get: { !nav.scanFlights.isEmpty }, set: { if !$0 { nav.scanFlights = [] } }),
                            titleVisibility: .visible) {
            ForEach(nav.scanFlights.indices, id: \.self) { index in
                let flight = nav.scanFlights[index]
                Button("\(flight["flightNo"] as? String ?? "") · \(flight["flightDate"] as? String ?? "")") { nav.scan(flight) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    @ViewBuilder private var glass: some View {
        if light {
            ZStack {
                outline.fill(.ultraThinMaterial)
                outline.fill(Color.white.opacity(0.72))
                outline.stroke(LinearGradient(colors: [Color.white, Color.white.opacity(0.35)],
                                              startPoint: .top, endPoint: .bottom), lineWidth: 1.2)
            }
            .shadow(color: Color(red: 0.10, green: 0.20, blue: 0.40).opacity(0.22), radius: 18, x: 0, y: 8)
        } else {
            ZStack {
                outline.fill(LinearGradient(stops: [
                    .init(color: .css(0x43569c), location: 0), .init(color: .css(0x1d2b6a), location: 0.35),
                    .init(color: .css(0x0c1545), location: 0.72), .init(color: .css(0x080f36), location: 1)
                ], startPoint: .top, endPoint: .bottom))
                RadialGradient(colors: [.css(0x5597fb, 0.38), .css(0x5597fb, 0)], center: UnitPoint(x: 0.5, y: 0.6),
                               startRadius: 0, endRadius: 90)
                    .clipShape(outline)
                outline.stroke(LinearGradient(stops: [
                    .init(color: .css(0xf3f9ff), location: 0), .init(color: .css(0x87b3ed), location: 0.37),
                    .init(color: .css(0x46579f), location: 0.78), .init(color: .css(0x73a5e9), location: 1)
                ], startPoint: .top, endPoint: .bottom), lineWidth: 1.2)
            }
            .shadow(color: Color.css(0x00031f, 0.4), radius: 14, x: 0, y: 8)
        }
    }

    private var outline: TabBarOutline {
        TabBarOutline(lift: lift, radius: orb / 2 + rim, curve: 18, corner: 28)
    }

    private func half(_ tabs: [AppTab]) -> some View {
        HStack(spacing: 2) {
            ForEach(tabs) { tab in
                let selected = nav.isCurrent(tab)
                Button { nav.open(tab) } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 21, weight: .semibold))
                            .symbolRenderingMode(light ? .hierarchical : .monochrome)
                            .frame(width: 30, height: 26)
                        Text(tab.title)
                            .font(.system(size: 11, weight: selected ? .semibold : .medium))
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .foregroundColor(selected ? selectedBlue : idle)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(light
                                  ? AnyShapeStyle(LinearGradient(colors: [Color(red: 0.89, green: 0.94, blue: 1.0), Color(red: 0.84, green: 0.91, blue: 0.99)],
                                                                 startPoint: .top, endPoint: .bottom))
                                  : AnyShapeStyle(RadialGradient(colors: [.css(0x4a68e0, 0.7), .css(0x2f46b5, 0)], center: .center,
                                                                 startRadius: 0, endRadius: 44)))
                            .frame(maxWidth: 84)
                            .opacity(selected ? 1 : 0)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// A glowing blue lens on the indigo bar, light blue glass on the white one.
    private var scanButton: some View {
        let selected = AppTab.scanPaths.contains(nav.currentPath)
        let lens: [Gradient.Stop] = light
            ? [.init(color: .css(0xf3faff), location: 0), .init(color: .css(0xd7edff), location: 0.43), .init(color: .css(0xa7d8ff), location: 0.77),
               .init(color: .css(0xbcefff), location: 0.94), .init(color: .css(0xecffff), location: 1)]
            : [.init(color: .css(0xdcebff), location: 0), .init(color: .css(0xa9cbff), location: 0.42),
               .init(color: .css(0x5c88ee), location: 0.72), .init(color: .css(0x2440b9), location: 1)]
        let glow: Color = light ? .css(0x9fdcff) : .css(0x6ea4ff)
        let edge: [Color] = light ? [.white, .css(0xa8e7ff, 0.93), .css(0xe5ffff)] : [.white, .css(0xb8e3ff), .css(0x68a4f6)]
        return Button { nav.openScan() } label: {
            VStack(spacing: 3) {
                Image(systemName: "barcode.viewfinder")
                    .font(.system(size: 27, weight: .semibold))
                    .frame(height: 30)
                    .foregroundColor(light ? selectedBlue : .css(0x0829a3))
                Text("Scan")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(light ? selectedBlue : .white)
            }
            .frame(width: orb, height: orb)
            .background(
                Circle().fill(RadialGradient(stops: lens, center: UnitPoint(x: 0.4, y: 0.21), startRadius: 0, endRadius: orb * 0.84))
                .shadow(color: glow.opacity(selected ? 0.95 : 0.55), radius: selected ? 9 : 6)
            )
            .overlay(Circle().strokeBorder(LinearGradient(colors: edge,
                                                          startPoint: .top, endPoint: .bottom), lineWidth: selected ? 2.4 : 1.6))
            .overlay(Circle().strokeBorder(selectedBlue.opacity(light && selected ? 0.55 : 0), lineWidth: 1.6))
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Scan boarding passes")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Native Flights page

/// Today's flights and briefing quick tasks, read from the API directly (NativeAPI), the same
/// calls as flights.js and flight-briefing.js on the website.
@MainActor
final class NativeFlightsModel: ObservableObject {
    struct Flight: Identifiable {
        let raw: [String: Any]
        var flightNo: String { raw["flightNo"] as? String ?? "" }
        var flightDate: String { raw["flightDate"] as? String ?? "" }
        var id: String { flightNo + "|" + flightDate }
    }
    struct QuickTask: Identifiable {
        let id: String
        let label: String
    }

    @Published var flights: [Flight] = []
    @Published var tasks: [QuickTask] = []
    @Published var message: String?
    @Published var loaded = false
    @Published var refreshing = false

    private var running = false
    private var timer: Timer?
    /// Failed reads in a row; the error card only shows after a few, the cards stay on screen meanwhile.
    private var failures = 0
    private var tasksTick = 0

    private static var cacheKey: String { "mufc.flight-list.v1:\(NativeAuth.shared.uid ?? ""):\(NativeSession.today)" }

    init() {
        // Today's list from last time, so the page is never empty while it refreshes (like flights.js).
        if let data = UserDefaults.standard.data(forKey: Self.cacheKey),
           let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            flights = list.map { Flight(raw: $0) }
            loaded = true
        }
    }

    func start() {
        Task { await refresh(force: false) }
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh(force: false) }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func retry(after seconds: Double) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            await self.refresh(force: false)
        }
    }

    func refresh(force: Bool) async {
        if let shot = ProcessInfo.processInfo.environment["MUFC_SHOT"] {
            let all = ["MU586", "MU578"].map { Flight(raw: ["flightNo": $0, "flightDate": NativeSession.today]) }
            flights = shot == "none" ? [] : shot == "one" ? [all[0]] : all
            tasks = shot == "tasks" ? [QuickTask(id: "arrival", label: "Arrival"), QuickTask(id: "gate", label: "Gate")] : []
            loaded = true
            return
        }
        if running { return }
        running = true
        if force { refreshing = true }
        defer { running = false; refreshing = false }
        do {
            let response = try await NativeAPI.request("/flights" + (force ? "?refresh=1" : ""), timeout: 20)
            if !response.ok || response.object["error"] != nil {
                throw NativeAPI.Failure.message(response.errorMessage ?? "Unable to read flight logs.")
            }
            guard let list = response.object["flights"] as? [[String: Any]] else {
                throw NativeAPI.Failure.message("Unable to read flight list.")
            }
            // Today's flights never go back to none; an empty answer after a full one is a server gap.
            let gap = list.isEmpty && flights.contains { $0.flightDate == NativeSession.today }
            if !gap { flights = list.map { Flight(raw: $0) } }
            message = nil
            failures = 0
            if !gap, let data = try? JSONSerialization.data(withJSONObject: list) {
                UserDefaults.standard.set(data, forKey: Self.cacheKey)
            }
            // Briefing tasks every 20 s, like flight-briefing.js.
            if force || tasksTick % 2 == 0 { await refreshTasks() }
            tasksTick += 1
        } catch NativeAPI.Failure.signedOut {
            loaded = true
            WebNavigator.shared.nativeSignedOutLocally()
            return
        } catch {
            failures += 1
            if failures < 4 {
                retry(after: [1.0, 2.0, 4.0][failures - 1])
                if !loaded || !flights.isEmpty { return }
            }
            message = error.localizedDescription
        }
        loaded = true
    }

    private func refreshTasks() async {
        guard let response = try? await NativeAPI.request("/briefing-api/quick-tasks"), response.ok,
              let list = response.object["tasks"] as? [[String: Any]] else {
            tasks = []
            return
        }
        tasks = list.compactMap { item in
            guard let id = item["id"] as? String, let label = item["label"] as? String else { return nil }
            return QuickTask(id: id, label: label)
        }
    }

    /// Remembers the flight (SCAN uses it too), then opens its Flight Control page.
    func openDashboard(_ flight: Flight) {
        NativeSession.select(flight.raw)
        WebNavigator.shared.load(path: "/index.html")
    }
}

/// The home page, after the owner's "A Indigo Sapphire Glass" picture: the picked flight over the
/// clouds, then the cards. Two or more flights are chosen with the names on top or by swiping.
struct NativeFlightsView: View {
    @ObservedObject var nav: WebNavigator
    @StateObject private var model = NativeFlightsModel()
    @State private var syFlight: NativeFlightsModel.Flight?
    /// The flight picked here; until then the one SCAN uses, or the first.
    @State private var picked: String?

    /// The Jet Bridge checklist of HAS Station.
    private static let jetBridge = URL(string: "https://has-station.com/has-pbb.html")!
    @State private var showJetBridge = false

    private let gap: CGFloat = 12

    /// How much taller than their smallest size (288 points in all) the cards are drawn. They take
    /// the room a tall phone has left once two flights and their tasks (340 points) are on the page.
    private func cardScale(_ page: CGFloat) -> CGFloat {
        let height = min(max(page - 340, 288), 410)
        return (height - gap) / (288 - gap)
    }

    private var current: NativeFlightsModel.Flight? {
        model.flights.first { $0.id == picked }
            ?? model.flights.first { $0.flightNo == NativeSession.flightNo && $0.flightDate == NativeSession.flightDate }
            ?? model.flights.first
    }

    var body: some View {
        GeometryReader { proxy in
            // The cards end just above the tab bar; the flight has the room over them.
            let bottom: CGFloat = 110
            ZStack {
                backdrop
                ScrollView {
                    VStack(spacing: 0) {
                        header
                        flightArea.padding(.top, 14)
                        Spacer(minLength: 18)
                        pageDots
                        cards(cardScale(proxy.size.height - bottom))
                    }
                    .frame(maxWidth: 520)
                    .frame(minHeight: max(0, proxy.size.height - bottom))
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, bottom)
                }
                .pullToRefresh { await model.refresh(force: true) }
            }
        }
        .environment(\.colorScheme, .dark)
        .onAppear { model.start() }
        .onDisappear { model.stop() }
        .sheet(item: $syFlight) { flight in FlightSYView(flight: flight) }
        .fullScreenCover(isPresented: $showJetBridge) { SafariPage(url: Self.jetBridge).ignoresSafeArea() }
    }

    private var backdrop: some View {
        GeometryReader { proxy in
            Image("HomeBackground")
                .resizable()
                .scaledToFill()
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                .clipped()
        }
        .background(Color.css(0x01062a))
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private var header: some View {
        HStack {
            Text("MUFC")
                .font(.system(size: 19, weight: .semibold))
                .tracking(5.5)
                .foregroundColor(.css(0xf6f8ff))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            // The account photo, where Schedule, Briefing and Memo have it.
            AccountAvatarButton(nav: nav)
        }
        .frame(height: 60)
        .padding(.leading, 24)
        .padding(.trailing, 14)
        .padding(.top, 4)
    }

    // MARK: The flight

    @ViewBuilder private var flightArea: some View {
        if !model.loaded {
            ThinkingLabel().padding(.vertical, 40)
        } else if let current = current {
            VStack(alignment: .leading, spacing: 0) {
                if model.flights.count > 1 {
                    flightTabs(current).padding(.bottom, 14)
                }
                TabView(selection: Binding(get: { current.id }, set: { pick($0) })) {
                    ForEach(model.flights) { flight in
                        flightTitle(flight).tag(flight.id)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(height: 96)
                if !model.tasks.isEmpty {
                    HStack(spacing: 12) {
                        ForEach(model.tasks) { task in briefingTask(task) }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 14)
                }
                if let message = model.message {
                    Text(message)
                        .font(.system(size: 13))
                        .foregroundColor(.css(0xc8d0e1))
                        .padding(.horizontal, 24)
                        .padding(.top, 12)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text(model.message == nil ? "No flights detected" : "Flights unavailable")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundColor(.white)
                Text(model.message ?? "MU586 · MU9586\nMU578 · MU9578\nOnly today's LAX departures found in today’s SY logs appear here.")
                    .font(.system(size: 14))
                    .foregroundColor(.css(0xd5def2))
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    // Left of the bright part of the clouds.
                    .frame(maxWidth: 236, alignment: .leading)
            }
            .shadow(color: .css(0x01062a, 0.9), radius: 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 20)
        }
    }

    @ViewBuilder private var pageDots: some View {
        if model.flights.count > 1 {
            HStack(spacing: 9) {
                ForEach(model.flights) { flight in
                    Circle().fill(flight.id == current?.id ? Color.css(0xf8faff) : .css(0x8ea6da, 0.75))
                        .frame(width: 8, height: 8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 26)
            .padding(.bottom, 20)
            .accessibilityHidden(true)
        }
    }

    /// Picking a flight here is also the flight SCAN uses, so both always show the same one.
    private func pick(_ id: String) {
        guard id != current?.id, let flight = model.flights.first(where: { $0.id == id }) else { return }
        picked = id
        NativeSession.select(flight.raw)
    }

    private func flightTabs(_ current: NativeFlightsModel.Flight) -> some View {
        HStack(spacing: 0) {
            ForEach(model.flights) { flight in
                let selected = flight.id == current.id
                Button { withAnimation(.easeOut(duration: 0.2)) { pick(flight.id) } } label: {
                    Text(flight.flightNo)
                        .font(.system(size: 16, weight: selected ? .semibold : .regular))
                        .foregroundColor(selected ? .white : .css(0xe3eafa, 0.9))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: 108, minHeight: 44)
                        .overlay(alignment: .bottom) {
                            ZStack {
                                Rectangle().fill(Color.css(0xbad0f0, 0.2)).frame(height: 1)
                                Capsule().fill(Color.css(0xf3f8ff)).frame(height: 2).opacity(selected ? 1 : 0)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .shadow(color: .css(0x01062a, 0.7), radius: 4)
        .padding(.horizontal, 24)
    }

    private func flightTitle(_ flight: NativeFlightsModel.Flight) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 14) {
                Text(flight.flightNo)
                    .font(.system(size: 50, weight: .semibold))
                    .foregroundColor(.css(0xf6f8ff))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                syButton(flight)
            }
            Text(flight.flightDate)
                .font(.system(size: 15))
                .tracking(6)
                .foregroundColor(.css(0xe6edfb))
        }
        .shadow(color: .css(0x01062a, 0.7), radius: 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 24)
    }

    /// Opens today's newest SY of this flight.
    private func syButton(_ flight: NativeFlightsModel.Flight) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button { syFlight = flight } label: {
            Text("SY")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 44, height: 40)
                .background(shape.fill(LinearGradient(stops: [
                    .init(color: .css(0x3d5fb0), location: 0), .init(color: .css(0x23338a), location: 0.2),
                    .init(color: .css(0x121e63), location: 0.62), .init(color: .css(0x111a4c), location: 1)
                ], startPoint: .top, endPoint: .bottom)))
                .overlay(shape.strokeBorder(LinearGradient(colors: [.css(0xd5edff), .css(0x7eb2f7), .css(0x4c81d0)],
                                                           startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.2))
                .padding(4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(flight.flightNo) latest SY")
    }

    private func briefingTask(_ task: NativeFlightsModel.QuickTask) -> some View {
        let arrival = task.id == "arrival"
        // Short names for the server's task labels.
        let label = arrival ? "Arrival Time" : task.id == "gate" ? "Gate Time" : task.label
        return Button { nav.load(path: "/briefing?quick=" + (task.id.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? task.id)) } label: {
            HStack(spacing: 8) {
                Image(systemName: arrival ? "airplane.arrival" : "list.clipboard")
                    .font(.system(size: 16, weight: .semibold))
                Text(label)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
            }
            .foregroundColor(.css(0xf5f8ff))
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(HomeGlass(radius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: The cards

    private func cards(_ scale: CGFloat) -> some View {
        VStack(spacing: gap) {
            GeometryReader { proxy in
                let right = (proxy.size.width - gap) * 0.57
                HStack(spacing: gap) {
                    jetBridgeCard
                    VStack(spacing: gap) {
                        dashboardCard
                        HStack(spacing: gap) {
                            card("Baggage", picture: "HomeBaggage", scale: scale) { nav.load(path: "/baggage.html") }
                            card("Broadcast", picture: "HomeBroadcast", scale: scale) { nav.load(path: "/app-broadcast.html") }
                        }
                        .frame(height: 84 * scale)
                    }
                    .frame(width: right)
                }
            }
            .frame(height: 192 * scale)
            HStack(spacing: gap) {
                card("Notes", picture: "HomeNotes", scale: scale) { nav.load(path: "/app-notes.html") }
                card("Report", picture: "HomeReport", scale: scale) { nav.load(path: "/report.html") }
                // 240, CBS Form and Miss FLT are chosen there.
                card("Form", picture: "HomeForm", scale: scale) { nav.load(path: "/forms.html") }
            }
            .frame(height: 84 * scale)
        }
        .padding(.horizontal, 16)
    }

    private var jetBridgeCard: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return Button { showJetBridge = true } label: {
            // The picture fills whatever room the card has, without widening it.
            Color.clear
                .overlay { Image("HomeJetBridge").resizable().scaledToFill() }
                .overlay {
                    LinearGradient(stops: [.init(color: .css(0x030729, 0), location: 0.55), .init(color: .css(0x030729, 0.87), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .overlay(alignment: .bottomLeading) {
                    Text("Jet Bridge")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(.css(0xf5f8ff))
                        .padding(14)
                }
                .clipShape(shape)
                .overlay(shape.strokeBorder(LinearGradient(colors: [.css(0x83a7e1), .css(0x2a3a7a)],
                                                           startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.2))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Jet Bridge")
    }

    /// The Flight Control page of the flight on top.
    private var dashboardCard: some View {
        Button { if let current = current { model.openDashboard(current) } } label: {
            HStack(spacing: 8) {
                Text("FC Dashboard")
                    .font(.system(size: 19, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold))
            }
            .foregroundColor(.css(0xf5f8ff))
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(HomeGlass(radius: 18, arc: true))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(current == nil)
        .accessibilityLabel(current.map { "\($0.flightNo) Flight Control Dashboard" } ?? "Flight Control Dashboard")
    }

    private func card(_ title: String, picture: String, scale: CGFloat, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            VStack(spacing: 2 + 6 * (scale - 1)) {
                Image(picture)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 46 * scale, height: 46 * scale)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: scale > 1.2 ? 15 : 14, weight: .medium))
                    .foregroundColor(.css(0xf5f8ff))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(HomeGlass(radius: 16))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// The sky of the home page behind Baggage, Report, Notes and Broadcast. It is dimmed below the header, where
/// their text and forms are, and stays in place on the screen whatever part of it a view covers.
struct IndigoBackdrop: View {
    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                Color.css(0x01062a)
                Image("HomeBackground")
                    .resizable()
                    .scaledToFill()
                    .frame(width: proxy.size.width, height: UIScreen.main.bounds.height, alignment: .top)
                    .clipped()
                    .overlay(LinearGradient(stops: [
                        .init(color: .css(0x01062a, 0.2), location: 0), .init(color: .css(0x01062a, 0.4), location: 0.1),
                        .init(color: .css(0x01062a, 0.7), location: 0.26), .init(color: .css(0x01062a, 0.8), location: 1)
                    ], startPoint: .top, endPoint: .bottom))
                    .offset(y: -proxy.frame(in: .global).minY)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
            .clipped()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The ice-blue glass of a page's main button, as Login has it. Its text is `ink`.
struct IndigoButtonGlass: View {
    static let ink = Color.css(0x0a0f45)
    var radius: CGFloat = 16

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape.fill(LinearGradient(stops: [
            .init(color: .css(0xd3e6ff), location: 0), .init(color: .css(0xa9c6fd), location: 0.35),
            .init(color: .css(0x809ff1), location: 0.7), .init(color: .css(0xb9d3fd), location: 1)
        ], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(shape.strokeBorder(Color.css(0xf0f7ff, 0.9), lineWidth: 1))
            .shadow(color: .css(0x3f6bf0, 0.45), radius: 8)
    }
}

/// The indigo glass of the home page's cards; `arc` adds the light arc of FC Dashboard.
struct HomeGlass: View {
    let radius: CGFloat
    var arc = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            LinearGradient(stops: [
                .init(color: .css(0x263a70), location: 0), .init(color: .css(0x162451), location: 0.3),
                .init(color: .css(0x0a1235), location: 0.72), .init(color: .css(0x131d46), location: 1)
            ], startPoint: UnitPoint(x: 0.1, y: 0), endPoint: UnitPoint(x: 0.72, y: 1))
            if arc {
                GeometryReader { proxy in
                    let line = Self.arc(proxy.size)
                    Path { path in
                        path.addPath(line)
                        path.addLine(to: CGPoint(x: proxy.size.width, y: proxy.size.height))
                        path.addLine(to: CGPoint(x: 0, y: proxy.size.height))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(stops: [
                        .init(color: .css(0xa6cfff, 0), location: 0), .init(color: .css(0x6b9cf7, 0.17), location: 0.56), .init(color: .css(0x436edc, 0.03), location: 1)
                    ], startPoint: UnitPoint(x: 0.25, y: 0), endPoint: UnitPoint(x: 0.72, y: 1)))
                    line.stroke(LinearGradient(stops: [
                        .init(color: .css(0x4c7dea, 0), location: 0), .init(color: .css(0x85b4ff, 0.22), location: 0.55),
                        .init(color: .css(0x97c6ff, 0.42), location: 0.86), .init(color: .css(0x5f88da, 0), location: 1)
                    ], startPoint: .leading, endPoint: .trailing), lineWidth: 6)
                    line.stroke(LinearGradient(stops: [
                        .init(color: .css(0x3856ac, 0.14), location: 0), .init(color: .css(0x7da8e9, 0.58), location: 0.35),
                        .init(color: .css(0xc8e7ff, 0.94), location: 0.76), .init(color: .css(0xb5cffb, 0.62), location: 1)
                    ], startPoint: .leading, endPoint: .trailing), lineWidth: 1.5)
                }
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(LinearGradient(stops: [
            .init(color: .css(0xaac4f2, 0.85), location: 0), .init(color: .css(0x6686c3, 0.8), location: 0.3),
            .init(color: .css(0x3a518d, 0.8), location: 0.66), .init(color: .css(0x7290d1, 0.8), location: 1)
        ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
    }

    /// The curve of FC-Light-Arc.svg (202 × 96).
    private static func arc(_ size: CGSize) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x / 202 * size.width, y: y / 96 * size.height) }
        var path = Path()
        path.move(to: p(0, 76))
        path.addCurve(to: p(202, 46), control1: p(58, 98), control2: p(126, 85))
        return path
    }
}

/// The FORM tile of Flights: choose 240, CBS Form or Miss FLT.
struct NativeFormsView: View {
    @ObservedObject var nav: WebNavigator

    private struct Form: Identifiable {
        let title: String
        let detail: String
        let icon: FlightServiceIcon.Kind
        let path: String
        var id: String { path }
    }
    private let forms = [
        Form(title: "240", detail: "240-hour transit without visa", icon: .transit240, path: "/240.html"),
        Form(title: "CBS Form", detail: "Delayed, lost or damaged baggage", icon: .cbsForm, path: "/cbs-form.html"),
        Form(title: "Miss FLT", detail: "Passengers who missed their flight", icon: .missFlight, path: "/contact-form.html")
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Button { nav.load(path: "/flights.html") } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.left").font(.system(size: 13, weight: .medium))
                        Text("Flight services").font(.system(size: 14))
                    }
                    .foregroundColor(.css(0xcee1fb))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Text("Form")
                    .font(.system(size: 30, weight: .light))
                    .foregroundColor(.white)
                    .padding(.bottom, 10)
                    .accessibilityAddTraits(.isHeader)
                ForEach(forms) { form in row(form) }
            }
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 120)
        }
        .background(backdrop.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
    }

    private var backdrop: some View {
        GeometryReader { proxy in
            ZStack {
                Color.css(0x01062a)
                Image("HomeBackground").resizable().scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                    .clipped()
            }
        }
    }

    private func row(_ form: Form) -> some View {
        let shape = RoundedRectangle(cornerRadius: 21, style: .continuous)
        return Button { nav.load(path: form.path) } label: {
            HStack(spacing: 18) {
                FlightServiceIcon(kind: form.icon)
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 4) {
                    Text(form.title).font(.system(size: 18, weight: .semibold)).foregroundColor(.white)
                    Text(form.detail).font(.system(size: 13)).foregroundColor(.css(0xc1dcfc))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundColor(.css(0xc1dcfc))
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: 92)
            .background(HomeGlass(radius: 21))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
    }
}

/// A page of another site in the app's own browser (Done closes it). It keeps that site's sign-in.
private struct SafariPage: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

/// The newest SY of a flight (GET /flight-sy), read again every 15 s while it is open.
private struct FlightSYView: View {
    let flight: NativeFlightsModel.Flight
    @Environment(\.dismiss) private var dismiss
    @State private var sy: [String: Any]?
    @State private var loaded = false
    @State private var message: String?

    private func value(_ key: String) -> String { sy?[key] as? String ?? "" }
    private func shown(_ key: String) -> String { value(key).isEmpty ? "–" : value(key) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("SY \(flight.flightNo)")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(.white)
                        if !value("status").isEmpty {
                            Text(value("status"))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Capsule().fill(Color.css(0x1d6fc4)))
                        }
                    }
                    Text(flight.flightDate)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.css(0x8fe9ff))
                    if !value("updated").isEmpty {
                        Text("Updated \(value("updated"))")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.white.opacity(0.75))
                    }
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Color.white.opacity(0.13)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            .padding(.horizontal, 18)
            .padding(.top, 22)
            .padding(.bottom, 14)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let message = message {
                        Text(message)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.css(0xffb4b4))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if sy != nil {
                        details
                    } else if !loaded {
                        ProgressView().tint(.white).frame(maxWidth: .infinity).padding(.vertical, 40)
                    } else if message == nil {
                        Text("No SY for this flight yet today.")
                            .font(.system(size: 15))
                            .foregroundColor(.white.opacity(0.75))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.bottom, 30)
            }
            .pullToRefresh { await load(refresh: true) }
        }
        .background(LinearGradient(colors: [.css(0x0b2438), .css(0x020b18)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task {
            while !Task.isCancelled {
                await load(refresh: false)
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
        }
    }

    @ViewBuilder private var details: some View {
        card("RK") { mono(shown("rk"), size: 14) }
        HStack(alignment: .top, spacing: 12) {
            card("RESERVATION") { mono(shown("reservation")); mono(shown("reservationTicketed")) }
            card("CHECK-IN") { mono(shown("checkedIn")); mono(shown("checkedInTicketed")) }
        }
        card("BAGS") {
            mono(shown("bags"))
            if let pieces = sy?["bagPieces"] as? Int, let weight = sy?["bagWeightKg"] as? Int {
                Text("\(pieces) pcs · \(weight) KG")
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.75))
            }
        }
        card("SPECIAL") {
            row("WCH", value("wch"))
            row("INF", value("inf"))
            row("CHD", value("chd"))
            if !value("um").isEmpty { row("UM", value("um")) }
        }
    }

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.2)
                .foregroundColor(.css(0x8fe9ff))
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
    }

    private func mono(_ text: String, size: CGFloat = 16) -> some View {
        Text(text)
            .font(.system(size: size, weight: .semibold, design: .monospaced))
            .foregroundColor(.white)
            .minimumScaleFactor(0.7)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }

    private func row(_ label: String, _ text: String) -> some View {
        HStack {
            Text(label).foregroundColor(.white.opacity(0.7))
            Spacer()
            Text(text.isEmpty ? "–" : text).fontWeight(.semibold).foregroundColor(.white)
        }
        .font(.system(size: 14))
    }

    private func load(refresh: Bool) async {
        do {
            let response = try await NativeAPI.request("/flight-sy?flightNo=\(flight.flightNo)&flightDate=\(flight.flightDate)" + (refresh ? "&refresh=1" : ""))
                .check("Unable to load SY.")
            sy = response.object["sy"] as? [String: Any]
            message = nil
        } catch NativeAPI.Failure.signedOut {
            dismiss()
            WebNavigator.shared.nativeSignedOutLocally()
            return
        } catch {
            // Closing the sheet cancels the request; that is not a failure to show.
            if Task.isCancelled { return }
            message = error.localizedDescription
        }
        loaded = true
    }
}

/// "THINKING" with moving dots, like the web page while flights load.
private struct ThinkingLabel: View {
    @State private var dots = 0
    private let timer = Timer.publish(every: 0.275, on: .main, in: .common).autoconnect()
    var body: some View {
        Text("THINKING" + String(repeating: ".", count: dots))
            .font(.system(size: 34, weight: .black))
            .tracking(1)
            .foregroundColor(.white)
            .shadow(color: .black.opacity(0.8), radius: 9, y: 4)
            .frame(width: 260, alignment: .center)
            .onReceive(timer) { _ in dots = (dots + 1) % 4 }
    }
}

/// The white line icons of the Form page (24 × 24 SVG paths from CapacitorView).
struct FlightServiceIcon: Shape {
    enum Kind { case transit240, cbsForm, missFlight }
    let kind: Kind

    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 24
        let ox = rect.minX + (rect.width - 24 * s) / 2, oy = rect.minY + (rect.height - 24 * s) / 2
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }
        var path = Path()
        func poly(_ points: [(CGFloat, CGFloat)], close: Bool = false) {
            guard let first = points.first else { return }
            path.move(to: p(first.0, first.1))
            for point in points.dropFirst() { path.addLine(to: p(point.0, point.1)) }
            if close { path.closeSubpath() }
        }
        func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
            path.addEllipse(in: CGRect(x: ox + (x - r) * s, y: oy + (y - r) * s, width: 2 * r * s, height: 2 * r * s))
        }
        func document(left: CGFloat, fold: CGFloat) {
            poly([(left, 3), (fold, 3), (fold + 4, 7), (fold + 4, 21), (left, 21)], close: true)
        }
        switch kind {
        case .transit240:
            circle(12, 6, 3); circle(4, 8, 2); circle(20, 8, 2)
            path.move(to: p(7, 21)); path.addLine(to: p(7, 16))
            path.addCurve(to: p(12, 11), control1: p(7, 13.24), control2: p(9.76, 11))
            path.addCurve(to: p(17, 16), control1: p(14.24, 11), control2: p(17, 13.24))
            path.addLine(to: p(17, 21))
            path.move(to: p(1, 21)); path.addLine(to: p(1, 16)); path.addQuadCurve(to: p(5, 13), control: p(1, 13))
            path.move(to: p(23, 21)); path.addLine(to: p(23, 16)); path.addQuadCurve(to: p(19, 13), control: p(23, 13))
            poly([(11, 15), (11, 21)]); poly([(13, 15), (13, 21)])
        case .cbsForm:
            document(left: 6, fold: 15)
            poly([(15, 3), (15, 8), (19, 8)])
            poly([(9, 12), (16, 12)]); poly([(9, 16), (16, 16)])
        case .missFlight:
            poly([(3, 12), (10, 10), (10, 4), (12, 2), (14, 4), (14, 10), (21, 12), (21, 14), (14, 13), (14, 18), (16, 20),
                  (8, 20), (10, 18), (10, 13), (3, 14)], close: true)
            poly([(3, 3), (21, 21)])
        }
        return path
    }
}

// MARK: - Native page routing

/// Pages of the site that have a native SwiftUI version in the app.
enum NativePage: Hashable {
    case flights, dashboard, boarding, bab, forms, notes, broadcast, transit240, missFlight, cbsForm
    case briefing, schedule, readSign, lbs, baggage, report, box, pirForm, profile

    init?(path: String) {
        switch path {
        case "/flights.html", "/flights": self = .flights
        case "/index.html", "/index": self = .dashboard
        case "/scan.html", "/scan": self = .boarding
        case "/m-board.html", "/m-board": self = .bab
        case "/box.html", "/box": self = .box
        case "/forms.html": self = .forms // only in the app
        case "/app-notes.html": self = .notes // only in the app
        case "/app-broadcast.html": self = .broadcast // only in the app
        case "/240.html", "/240": self = .transit240
        case "/contact-form.html", "/contact-form": self = .missFlight
        case "/cbs-form.html", "/cbs-form": self = .cbsForm
        case "/pir-form.html", "/pir-form": self = .pirForm
        case "/read-sign.html", "/read-sign": self = .readSign
        case "/report.html", "/report", "/reports.html", "/reports": self = .report
        case "/baggage.html", "/baggage": self = .baggage
        case "/schedule.html", "/schedule": self = .schedule
        case "/briefing.html", "/briefing": self = .briefing
        case "/profile.html", "/profile": self = .profile
        case "/cbs.html", "/cbs", "/lbs.html", "/lbs": self = .lbs
        default: return nil
        }
    }

    /// Light pages (the pearl-white boarding and form pages) get dark status bar text.
    var isLight: Bool {
        switch self {
        case .flights, .dashboard, .box, .baggage, .report, .forms, .notes, .broadcast: return false
        default: return true
        }
    }
}

struct NativePageView: View {
    let page: NativePage
    @ObservedObject var nav: WebNavigator

    var body: some View {
        switch page {
        case .flights: NativeFlightsView(nav: nav)
        case .dashboard: NativeDashboardView(nav: nav)
        case .boarding: NativeBoardingView(nav: nav)
        case .bab: NativeBABView(nav: nav)
        case .forms: NativeFormsView(nav: nav)
        case .notes: NativeNotesView(nav: nav)
        case .broadcast: NativeNotesView(nav: nav, book: .broadcast)
        case .transit240: NativeTransit240View(nav: nav)
        case .missFlight: NativeMissFlightView(nav: nav)
        case .cbsForm: NativeCBSFormView(nav: nav)
        case .pirForm: NativePIRFormView(nav: nav)
        case .briefing: NativeBriefingView(nav: nav)
        case .schedule: NativeScheduleView(nav: nav)
        case .readSign: NativeReadSignView(nav: nav)
        case .lbs: NativeLBSView(nav: nav)
        case .baggage: NativeBaggageView(nav: nav)
        case .report: NativeReportView(nav: nav)
        case .box: NativeBoxView(nav: nav)
        case .profile: NativeProfileView(nav: nav)
        }
    }
}

