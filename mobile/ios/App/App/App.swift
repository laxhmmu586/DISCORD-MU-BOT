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
                    if nav.showsNativeFlights {
                        NativeFlightsView(nav: nav)
                            .transition(.opacity)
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
                if !Self.isFlights(self.path) { self.flightsWebVersion = false }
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
        if tab.title == "Flights" { flightsWebVersion = false }
        guard let url = URL(string: AppScope.site + tab.path) else { return }
        webView?.load(URLRequest(url: url))
    }

    // MARK: Native Flights

    /// The person asked for the web Flights page (account menu, anything the native page lacks).
    @Published var flightsWebVersion = false

    static func isFlights(_ path: String) -> Bool { ["/flights.html", "/flights"].contains(path) }

    /// The native Flights page covers the web one; the web page stays loaded underneath
    /// and does the signed-in network calls for it.
    var showsNativeFlights: Bool { Self.isFlights(path) && !flightsWebVersion && !pageHidesTabs }

    /// Opens a page of the site in the web view.
    func load(path: String) {
        guard let url = URL(string: AppScope.site + path) else { return }
        webView?.load(URLRequest(url: url))
    }

    /// Runs an async function body in the page (its Firebase sign-in and signed fetch).
    /// The body must return a string.
    @MainActor
    func runInPage(_ body: String, arguments: [String: Any] = [:]) async throws -> String {
        guard let webView = webView else { throw NativeFlightsError.message("The page is not ready yet.") }
        let value = try await webView.callAsyncJavaScript(body, arguments: arguments, in: nil, contentWorld: .page)
        return value as? String ?? ""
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

// MARK: - Native Flights page

enum NativeFlightsError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}

/// Today's flights and briefing quick tasks, read through the web page so the
/// sign-in token and approved-device signing are the same as on the website.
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

    private static let script = """
    if (!(window.firebase && firebase.apps && firebase.apps.length)) return JSON.stringify({ pending: true });
    const user = await new Promise(resolve => { const off = firebase.auth().onAuthStateChanged(u => { off(); resolve(u); }); });
    if (!user) return JSON.stringify({ signedOut: true });
    const base = (window.MU_API_BASE || 'https://api.mufcapp.net').replace(/\\/$/, '');
    const auth = { Authorization: 'Bearer ' + await user.getIdToken() };
    const get = async (path, extra) => {
      const r = await fetch(base + path, { cache: 'no-store', headers: Object.assign({}, extra || {}, auth) });
      return { status: r.status, body: await r.text() };
    };
    const flights = await get('/flights' + (force ? '?refresh=1' : ''));
    let tasks = null;
    try { tasks = await get('/briefing-api/quick-tasks', (window.workspaceHeaders && window.workspaceHeaders()) || {}); } catch (e) {}
    return JSON.stringify({ flights: flights, tasks: tasks });
    """

    func start() {
        Task { await refresh(force: false) }
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh(force: false) }
        }
    }

    private func pendingRetry() {
        guard !loaded else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 800_000_000)
            await self.refresh(force: false)
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refresh(force: Bool) async {
        if running { return }
        running = true
        if force { refreshing = true }
        defer { running = false; refreshing = false }
        do {
            let text = try await WebNavigator.shared.runInPage(Self.script, arguments: ["force": force])
            guard let object = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
                throw NativeFlightsError.message("Unable to read flight list.")
            }
            if object["pending"] != nil || object["signedOut"] != nil {
                // The web page is still starting (or sends the person to sign in); try again shortly.
                pendingRetry()
                return
            }
            let response = object["flights"] as? [String: Any] ?? [:]
            let status = response["status"] as? Int ?? 0
            let body = (try? JSONSerialization.jsonObject(with: Data((response["body"] as? String ?? "").utf8))) as? [String: Any] ?? [:]
            if status >= 400 || body["error"] != nil {
                throw NativeFlightsError.message(body["error"] as? String ?? "Unable to read flight logs.")
            }
            guard let list = body["flights"] as? [[String: Any]] else { throw NativeFlightsError.message("Unable to read flight list.") }
            flights = list.map { Flight(raw: $0) }
            message = nil
            if let tasksResponse = object["tasks"] as? [String: Any], tasksResponse["status"] as? Int == 200,
               let tasksBody = (try? JSONSerialization.jsonObject(with: Data((tasksResponse["body"] as? String ?? "").utf8))) as? [String: Any],
               let list = tasksBody["tasks"] as? [[String: Any]] {
                tasks = list.compactMap { item in
                    guard let id = item["id"] as? String, let label = item["label"] as? String else { return nil }
                    return QuickTask(id: id, label: label)
                }
            } else {
                tasks = []
            }
        } catch {
            message = error.localizedDescription
        }
        loaded = true
    }

    /// Same as the web page: remember the flight for Boarding, then open the scanner.
    func enterBoarding(_ flight: Flight) {
        Task {
            _ = try? await WebNavigator.shared.runInPage("""
            if (window.setMufcFlight) window.setMufcFlight(Object.assign({}, flight, { source: 'current' }));
            location.assign('/scan.html');
            return 'ok';
            """, arguments: ["flight": flight.raw])
        }
    }
}

struct NativeFlightsView: View {
    @ObservedObject var nav: WebNavigator
    @StateObject private var model = NativeFlightsModel()

    private struct Service: Identifiable {
        let title: String
        let icon: String
        let path: String
        var id: String { path }
    }
    private let services = [
        Service(title: "BAGGAGE", icon: "suitcase", path: "/baggage.html"),
        Service(title: "REPORT", icon: "doc.text", path: "/report.html"),
        Service(title: "BRIEFING", icon: "list.clipboard", path: "/briefing"),
        Service(title: "240", icon: "doc.badge.clock", path: "/240.html"),
        Service(title: "CBS FORM", icon: "suitcase.rolling", path: "/cbs-form.html"),
        Service(title: "MISS FLT", icon: "clock.badge.exclamationmark", path: "/contact-form.html")
    ]

    /// The same background the app gives the web Flights page (embedded in AppStyle.css).
    private static let background: UIImage? = {
        let css = AppStyle.css
        guard let anchor = css.range(of: "html.mufc-flights body.airport-scene.flight-glass-page"),
              let start = css.range(of: "data:image/webp;base64,", range: anchor.upperBound..<css.endIndex),
              let end = css.range(of: "'", range: start.upperBound..<css.endIndex),
              let data = Data(base64Encoded: String(css[start.upperBound..<end.lowerBound])) else { return nil }
        return UIImage(data: data)
    }()

    private let accent = Color(red: 0.29, green: 0.62, blue: 1.0)
    private let cardFill = Color(red: 0.024, green: 0.075, blue: 0.145).opacity(0.72)
    private let cardStroke = Color(red: 0.62, green: 0.78, blue: 1.0).opacity(0.22)

    var body: some View {
        ZStack {
            Color(red: 0.031, green: 0.09, blue: 0.165).ignoresSafeArea()
            if let image = Self.background {
                GeometryReader { proxy in
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                }
                .ignoresSafeArea()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    content
                    servicesGrid
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 120)
            }
            .refreshable { await model.refresh(force: true) }
        }
        .environment(\.colorScheme, .dark)
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("WELCOME TO MUFC")
                    .font(.system(size: 12, weight: .semibold))
                    .tracking(1.5)
                    .foregroundColor(accent.opacity(0.9))
                Text("Select Your Flight")
                    .font(.system(size: 30, weight: .heavy))
                    .foregroundColor(.white)
            }
            Spacer()
            Menu {
                Button { nav.flightsWebVersion = true } label: { Label("Web version", systemImage: "globe") }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundColor(.white.opacity(0.9))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("More")
        }
    }

    @ViewBuilder private var content: some View {
        if !model.loaded {
            HStack { Spacer(); ProgressView("THINKING").tint(.white).foregroundColor(.white); Spacer() }
                .padding(.vertical, 40)
        } else if model.flights.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(model.message == nil ? "No flights detected" : "Flights unavailable")
                    .font(.system(size: 20, weight: .bold)).foregroundColor(.white)
                Text(model.message ?? "MU586 · MU9586 · MU578 · MU9578\nOnly today's LAX departures found in today's SY logs appear here.")
                    .font(.system(size: 14)).foregroundColor(.white.opacity(0.75))
                HStack(spacing: 10) {
                    Button("Try again") { Task { await model.refresh(force: true) } }
                        .buttonStyle(.borderedProminent)
                    Button("Web version") { nav.flightsWebVersion = true }
                        .buttonStyle(.bordered)
                }
                .padding(.top, 4)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(cardStroke))
        } else {
            VStack(spacing: 14) {
                ForEach(model.flights) { flight in
                    flightCard(flight, showsTasks: flight.id == taskFlightID)
                }
            }
            if let message = model.message {
                Text(message).font(.footnote).foregroundColor(.orange)
            } else {
                Text("\(model.flights.count) flight\(model.flights.count == 1 ? "" : "s") departing LAX today")
                    .font(.footnote).foregroundColor(.white.opacity(0.65))
            }
        }
    }

    /// Briefing quick tasks sit on the MU586 card, or the first card, like the web page.
    private var taskFlightID: String? {
        (model.flights.first { $0.flightNo == "MU586" } ?? model.flights.first)?.id
    }

    private func flightCard(_ flight: NativeFlightsModel.Flight, showsTasks: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(flight.flightNo)
                        .font(.system(size: 34, weight: .heavy))
                        .foregroundColor(.white)
                    Text(flight.flightDate)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(accent)
                }
                Spacer()
            }
            Button { model.enterBoarding(flight) } label: {
                Text("Enter Boarding")
                    .font(.system(size: 17, weight: .bold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .foregroundColor(.white)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(LinearGradient(colors: [Color(red: 0.16, green: 0.47, blue: 0.93), Color(red: 0.09, green: 0.33, blue: 0.75)],
                                             startPoint: .top, endPoint: .bottom)))
            }
            .accessibilityLabel("Enter \(flight.flightNo) boarding")
            if showsTasks && !model.tasks.isEmpty {
                HStack(spacing: 10) {
                    ForEach(model.tasks) { task in
                        let color = task.id == "arrival" ? Color(red: 0.22, green: 0.73, blue: 1.0) : Color(red: 1.0, green: 0.82, blue: 0.27)
                        Button { nav.load(path: "/briefing?quick=" + (task.id.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? task.id)) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "list.clipboard").foregroundColor(color)
                                Text(task.label)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(.white)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                                Image(systemName: "arrow.right").foregroundColor(color)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, minHeight: 64)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.25)))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(color.opacity(0.8)))
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(cardFill))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(cardStroke))
    }

    private var servicesGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
            ForEach(services) { service in
                Button { nav.load(path: service.path) } label: {
                    VStack(spacing: 8) {
                        Image(systemName: service.icon)
                            .font(.system(size: 24, weight: .semibold))
                            .frame(height: 28)
                            .foregroundColor(accent)
                        Text(service.title)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 84)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(cardFill))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(cardStroke))
                }
                .accessibilityLabel(service.title)
            }
        }
    }
}

