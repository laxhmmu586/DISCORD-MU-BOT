import SwiftUI
import WebKit
import CryptoKit
import Security
import LocalAuthentication
import Capacitor

public struct CapacitorView: UIViewControllerRepresentable {
    public func makeUIViewController(context: Context) -> CAPBridgeViewController {
        MUFCBridgeViewController()
    }

    public func updateUIViewController(_ vc: CAPBridgeViewController, context: Context) {}
}

// MARK: - Which pages the app shows

enum AppScope {
    static let site = "https://www.mufcapp.net"

    /// Pages that stay web/desktop only: the desktop-only Notes and DA pages, Checklist,
    /// and the pages that have no native version (removed from the app 2026-12-21):
    /// Emergency Boarding (scan2 / m-board2), Wrong Baggage, Lounge, Request, Feedback, Home,
    /// Attendance, My Approvals, HR, QA, Info, Contact, Uniform, Admin, HAS Form and PBB.
    static let excludedNames = [
        "notes", "da", "da-report", "has-checklist",
        "scan2", "m-board2", "wrong-baggage-form", "lounge", "request", "feedback", "home",
        "attendance", "attendance-request", "my-approvals", "hr", "qa", "info", "contact", "uniform",
        "admin", "has-form", "has-pbb", "has-pbb-dashboard", "pbb"
    ]

    static let excludedPaths = try! NSRegularExpression(
        pattern: "^/(?:public/)*(?:has/)?(?:" + excludedNames.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|") + ")(?:\\.html)?/?$",
        options: [.caseInsensitive]
    )

    /// Where the app goes instead of an excluded page.
    static let homeURL = URL(string: site + "/flights.html")!

    static func isSite(_ url: URL?) -> Bool {
        guard let host = url?.host?.lowercased() else { return false }
        return host == "www.mufcapp.net" || host == "mufcapp.net"
    }

    /// Flight Control (/index.html): native only, the website does not serve it.
    static func isDashboard(_ url: URL?) -> Bool {
        guard let url = url, isSite(url) else { return false }
        return ["/index.html", "/index"].contains(url.path.lowercased())
    }

    static func isExcluded(_ url: URL?) -> Bool {
        guard let url = url, isSite(url) else { return false }
        let path = url.path.isEmpty ? "/" : url.path
        return excludedPaths.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)) != nil
    }

    /// `a[href="/hr"],a[href="/hr.html"],a[href^="/hr?"]…` for every excluded page.
    private static var excludedLinkSelectors: String {
        excludedNames.flatMap { (name: String) -> [String] in
            ["/" + name, "/" + name + ".html", "/has/" + name, "/has/" + name + ".html"].flatMap { (path: String) -> [String] in
                ["a[href=\"\(path)\"]", "a[href^=\"\(path)?\"]", "a[href^=\"\(path)#\"]"]
            }
        }.joined(separator: ",")
    }

    /// Loaded by `WebNavigator.signOut()` at /app-sign-out: the website's logout() without its page.
    static let signOutPage = """
    <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
    <style>body{margin:0;height:100vh;display:grid;place-items:center;background:#eef3fb;color:#2c477d;font:15px -apple-system,Arial,sans-serif}</style>
    <script src="https://www.gstatic.com/firebasejs/10.12.2/firebase-app-compat.js"></script>
    <script src="https://www.gstatic.com/firebasejs/10.12.2/firebase-auth-compat.js"></script>
    <script src="/__/firebase/init.js"></script></head><body>Signing out…<script>
    (function () {
      var done = false;
      function finish() {
        if (done) return; done = true;
        var origin = '';
        try { origin = localStorage.getItem('mufc_login_origin') || sessionStorage.getItem('mufc_login_origin') || ''; } catch (e) {}
        [window.localStorage, window.sessionStorage].forEach(function (store) {
          ['mufc_allow_app_entry', 'mufc_auth_session_started_at', 'mufc_auth_last_activity_at', 'mufc_login_origin', 'mufc-online-flight']
            .forEach(function (key) { try { store.removeItem(key); } catch (e) {} });
        });
        location.replace(origin === 'has' ? '/has-login.html' : '/login.html');
      }
      setTimeout(finish, 12000);
      var auth;
      try { auth = firebase.auth(); } catch (e) { finish(); return; }
      var stop = auth.onAuthStateChanged(function (user) {
        stop();
        if (!user) { finish(); return; }
        var id = '';
        try { id = localStorage.getItem('mufc-push-device') || ''; } catch (e) {}
        var push = id ? user.getIdToken().then(function (token) {
          return fetch('https://api.mufcapp.net/notification-api/device', { method: 'POST', cache: 'no-store',
            headers: { Authorization: 'Bearer ' + token, 'Content-Type': 'application/json' },
            body: JSON.stringify({ deviceId: id, enabled: false }) });
        }).catch(function () {}) : Promise.resolve();
        push.then(function () { return auth.signOut(); }).catch(function () {}).then(finish);
      });
    })();
    </script></body></html>
    """

    /// Hides links to excluded pages before the page is drawn.
    static let hideLinksScript = """
    (function () {
      var css = 'a[href$="/index.html"],a[href="index.html"],a[href*="index.html#"],a[href*="index.html?"],' +
                'a[href^="/notes"],a[href^="/da-report"],a[href*="has-checklist"],a.flight-pbb-link,a[href*="has-pbb"],' +
                '\(excludedLinkSelectors){display:none!important}';
      function add() {
        if (document.getElementById('mufc-app-scope')) return;
        var s = document.createElement('style');
        s.id = 'mufc-app-scope';
        s.textContent = css;
        (document.head || document.documentElement).appendChild(s);
      }
      add();
      document.addEventListener('DOMContentLoaded', add);
    })();
    """
}

// MARK: - Report and LBS, shipped inside the app like MUFC Desktop

/// mufcapp.net never serves Report and LBS (they are packaged with MUFC Desktop).
/// The app carries the same files in public/private and shows them at their
/// usual address, so the pages run on the mufcapp.net origin.
enum LocalPages {
    struct Page { let file: String; let scripts: [String] }

    static func page(for url: URL?) -> Page? {
        guard let url = url, AppScope.isSite(url) else { return nil }
        let name = url.path.lowercased()
            .replacingOccurrences(of: "^/(?:public/)*", with: "/", options: .regularExpression)
        switch name {
        case "/report", "/report.html", "/reports", "/reports.html":
            return Page(file: "report.html", scripts: ["report.js"])
        case "/cbs", "/cbs.html", "/lbs", "/lbs.html":
            return Page(file: "cbs.html", scripts: [])
        default:
            return nil
        }
    }

    static func html(for page: Page) -> String? {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("public/private"),
              var html = try? String(contentsOf: dir.appendingPathComponent(page.file), encoding: .utf8) else { return nil }
        for script in page.scripts {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(script)) else { return nil }
            // Keep the <script defer> order: a data: URL is still an external, deferred script.
            let source = "data:text/javascript;base64," + data.base64EncodedString()
            let pattern = "src=\"/?" + NSRegularExpression.escapedPattern(for: script) + "(?:\\?[^\"]*)?\""
            html = html.replacingOccurrences(of: pattern, with: "src=\"\(source)\"", options: .regularExpression)
        }
        return html
    }
}

final class MUFCBridgeViewController: CAPBridgeViewController {
    override func capacitorDidLoad() {
        bridge?.registerPluginInstance(AppScopePlugin())
        bridge?.registerPluginInstance(MUFCDevicePlugin())
        bridge?.registerPluginInstance(MUFCAuthPlugin())
        // No zooming: pages stay at their real size (pinch-zoom left pages stuck enlarged).
        if let scroll = webView?.scrollView {
            scroll.minimumZoomScale = 1
            scroll.maximumZoomScale = 1
            scroll.bouncesZoom = false
            scroll.pinchGestureRecognizer?.isEnabled = false
        }
        let controller = webView?.configuration.userContentController
        controller?.addUserScript(WKUserScript(source: AppScope.hideLinksScript,
                                               injectionTime: .atDocumentStart, forMainFrameOnly: false))
        controller?.addUserScript(WKUserScript(source: FaceIDLogin.loginScript,
                                               injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller?.addUserScript(WKUserScript(source: AppStyle.script,
                                               injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller?.addUserScript(WKUserScript(source: AppStyle.pagesScript,
                                               injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller?.addUserScript(WKUserScript(source: AppStyle.chromeScript,
                                               injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller?.addUserScript(WKUserScript(source: AppStyle.lbsScript,
                                               injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller?.addUserScript(WKUserScript(source: AppStyle.scheduleScript,
                                               injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller?.addUserScript(WKUserScript(source: AppStyle.briefingScript,
                                               injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller?.addUserScript(WKUserScript(source: AppStyle.round2Script,
                                               injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller?.addUserScript(WKUserScript(source: NativePush.script,
                                               injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller?.addUserScript(WKUserScript(source: MUFCDevicePlugin.fetchShim,
                                               injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller?.addUserScript(WKUserScript(source: NativeAuth.captureScript,
                                               injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        controller?.add(NativeAuthHandler(), name: "mufcAuth")
        controller?.add(PageChromeHandler(), name: "mufcChrome")
        controller?.add(FileShareHandler(), name: "mufcShare")
        if let webView = webView {
            Task { @MainActor in WebNavigator.shared.attach(webView) }
        }
    }
}

/// Decides every page load: excluded pages go to flight selection, Report and
/// LBS come from the app bundle, everything else loads normally.
@objc(AppScopePlugin)
final class AppScopePlugin: CAPPlugin, CAPBridgedPlugin {
    let identifier = "AppScopePlugin"
    let jsName = "AppScope"
    let pluginMethods: [CAPPluginMethod] = []

    /// The address of the bundled page being shown right now, so its own load is let through.
    private var showing: URL?

    override func shouldOverrideLoad(_ navigationAction: WKNavigationAction) -> NSNumber? {
        let url = navigationAction.request.url
        let mainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        if let shown = showing, let url = url, url == shown {
            showing = nil
            return false
        }
        // Pages with a native version open natively (no web page is loaded for them).
        if mainFrame, let url = url, NativeRoute.intercepts(url) {
            DispatchQueue.main.async { WebNavigator.shared.showNative(url) }
            return true
        }
        if mainFrame, let url = url, let page = LocalPages.page(for: url), let html = LocalPages.html(for: page) {
            showing = url
            DispatchQueue.main.async { [weak self] in
                self?.bridge?.webView?.loadHTMLString(html, baseURL: url)
            }
            return true
        }
        // The dashboard is native only: without a sign-in in the app, Flights opens (and signs in).
        guard AppScope.isExcluded(url) || AppScope.isDashboard(url) else { return nil }
        if mainFrame {
            DispatchQueue.main.async { [weak self] in
                self?.bridge?.webView?.load(URLRequest(url: AppScope.homeURL))
            }
        }
        return true
    }
}

// MARK: - Approved-device signing (same protocol as MUFC Desktop)

/// The iPhone's device identity: an Ed25519 key kept in this iPhone's Keychain
/// (never backed up or synced). An administrator approves the device once by
/// signing in on it; the server then accepts requests this key signs.
final class MUFCDevice {
    static let shared = MUFCDevice()

    private let service = "net.mufcapp.app"
    private let account = "mufc-device-key-v1"
    private let api = "api.mufcapp.net"
    private lazy var key: Curve25519.Signing.PrivateKey = loadOrCreateKey()

    var publicKeyPEM: String {
        // SubjectPublicKeyInfo for Ed25519 (RFC 8410) followed by the 32-byte key.
        var spki = Data([0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00])
        spki.append(key.publicKey.rawRepresentation)
        return "-----BEGIN PUBLIC KEY-----\n\(spki.base64EncodedString())\n-----END PUBLIC KEY-----\n"
    }

    var id: String { Self.hex(SHA256.hash(data: Data(publicKeyPEM.utf8))) }

    private func loadOrCreateKey() -> Curve25519.Signing.PrivateKey {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true
        ]
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
           let data = item as? Data,
           let existing = try? Curve25519.Signing.PrivateKey(rawRepresentation: data) {
            return existing
        }
        let created = Curve25519.Signing.PrivateKey()
        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(identity as CFDictionary)
        var add = identity
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        add[kSecValueData as String] = created.rawRepresentation
        SecItemAdd(add as CFDictionary, nil)
        return created
    }

    static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func sha256Hex(_ data: Data) -> String { hex(SHA256.hash(data: data)) }

    private static func base64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func authorization(in headers: [String: String]) -> String? {
        headers.first { $0.key.lowercased() == "authorization" }?.value
    }

    private func signedRequest(url: URL, method: String, headers: [String: String], body: Data) throws -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 120)
        request.httpMethod = method
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if !body.isEmpty { request.httpBody = body }

        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw URLError(.badURL) }
        var target = parts.percentEncodedPath.isEmpty ? "/" : parts.percentEncodedPath
        if let query = parts.percentEncodedQuery { target += "?" + query }
        let time = String(Int64(Date().timeIntervalSince1970 * 1000))
        var random = [UInt8](repeating: 0, count: 24)
        guard SecRandomCopyBytes(kSecRandomDefault, random.count, &random) == errSecSuccess else { throw URLError(.unknown) }
        let nonce = Self.base64url(Data(random))
        let message = ["MUFC-DESKTOP-1", method, target, time, nonce,
                       Self.sha256Hex(Data((Self.authorization(in: headers) ?? "").utf8)),
                       Self.sha256Hex(body)].joined(separator: "\n")
        let signature = Self.base64url(try key.signature(for: Data(message.utf8)))
        request.setValue(id, forHTTPHeaderField: "X-MUFC-Device")
        request.setValue(time, forHTTPHeaderField: "X-MUFC-Time")
        request.setValue(nonce, forHTTPHeaderField: "X-MUFC-Nonce")
        request.setValue(signature, forHTTPHeaderField: "X-MUFC-Signature")
        return request
    }

    /// A signed event stream (text/event-stream) of the protected API.
    func stream(url: URL, headers: [String: String]) async throws -> (URLSession.AsyncBytes, HTTPURLResponse) {
        guard url.scheme == "https", url.host == api else { throw URLError(.unsupportedURL) }
        let (bytes, response) = try await URLSession.shared.bytes(for: signedRequest(url: url, method: "GET", headers: headers, body: Data()))
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (bytes, http)
    }

    private func perform(_ request: URLRequest) async throws -> (HTTPURLResponse, Data) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (http, data)
    }

    func send(url: URL, method: String, headers: [String: String], body: Data) async throws -> (HTTPURLResponse, Data) {
        guard url.scheme == "https", url.host == api else { throw URLError(.unsupportedURL) }
        let first = try await perform(signedRequest(url: url, method: method, headers: headers, body: body))
        // Not approved yet: if an administrator is signed in, this approves the iPhone, then retries.
        guard first.0.statusCode == 403,
              let authorization = Self.authorization(in: headers), !authorization.isEmpty,
              let details = try? JSONSerialization.jsonObject(with: first.1) as? [String: Any],
              details["code"] as? String == "DESKTOP_REQUIRED" else { return first }
        let enrollment = try await enroll(authorization: authorization)
        if enrollment.0.statusCode != 200 { return enrollment }
        return try await perform(signedRequest(url: url, method: method, headers: headers, body: body))
    }

    private func enroll(authorization: String) async throws -> (HTTPURLResponse, Data) {
        let body = try JSONSerialization.data(withJSONObject: ["id": id, "publicKey": publicKeyPEM, "computer": "MUFC iPhone app"])
        return try await perform(signedRequest(url: URL(string: "https://\(api)/desktop-device-enroll")!, method: "POST",
                                               headers: ["Authorization": authorization, "Content-Type": "application/json"],
                                               body: body))
    }
}

/// Carries the protected mufcapp.net API calls of the web pages: signs them with
/// the device key and sends them from the app (the way MUFC Desktop does).
@objc(MUFCDevicePlugin)
final class MUFCDevicePlugin: CAPPlugin, CAPBridgedPlugin {
    let identifier = "MUFCDevicePlugin"
    let jsName = "MUFCDevice"
    let pluginMethods: [CAPPluginMethod] = [CAPPluginMethod(name: "request", returnType: CAPPluginReturnPromise)]

    @objc func request(_ call: CAPPluginCall) {
        guard let raw = call.getString("url"), let url = URL(string: raw) else {
            call.reject("Invalid URL")
            return
        }
        let method = (call.getString("method") ?? "GET").uppercased()
        var headers: [String: String] = [:]
        for (name, value) in call.getObject("headers") ?? [:] {
            if let text = value as? String { headers[name] = text }
        }
        let body = call.getString("body").flatMap { Data(base64Encoded: $0) } ?? Data()
        Task {
            do {
                let (response, data) = try await MUFCDevice.shared.send(url: url, method: method, headers: headers, body: body)
                var outHeaders: [String: String] = [:]
                for (name, value) in response.allHeaderFields {
                    if let name = name as? String, let value = value as? String { outHeaders[name] = value }
                }
                call.resolve(["status": response.statusCode, "headers": outHeaders, "body": data.base64EncodedString()])
            } catch {
                call.reject(error.localizedDescription)
            }
        }
    }

    /// Runs at the start of every mufcapp.net page. Calls to the protected API
    /// paths (the same list as desktopProtection.privateApi on the server) go
    /// through the app; every other request is left to the browser as before.
    static let fetchShim = """
    (function () {
      if (!/^(www\\.)?mufcapp\\.net$/i.test(location.hostname) || window.__mufcDeviceFetch) return;
      window.__mufcDeviceFetch = true;
      var privateApi = /^\\/(?:nextday-info\\/|record-scan|flight-day-sync|flight-email-checks|desktop-access|search|dashboard-snapshot|sy-live-stream|flight-telex|notes|security-reviews|warning-acknowledgements|stored-report|reports\\/|sales-report\\/|(?:reissue|sales-details|vip|psm|inad|spml|wch|miss-connection|test-baggage|bagroom)-report|pbb-api(?:\\/|$)|test-baggage(?:\\/|$)|cbs-(?!scan(?:2)?(?:\\/|$)))/i;
      var original = window.fetch.bind(window);
      function toBase64(buffer) {
        var bytes = new Uint8Array(buffer), out = '', chunk = 0x8000;
        for (var i = 0; i < bytes.length; i += chunk) out += String.fromCharCode.apply(null, bytes.subarray(i, i + chunk));
        return btoa(out);
      }
      function fromBase64(text) {
        var raw = atob(text || ''), bytes = new Uint8Array(raw.length);
        for (var i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
        return bytes;
      }
      function signedInToken() {
        try {
          if (!window.firebase || !firebase.apps || !firebase.apps.length) return Promise.resolve(null);
          var auth = firebase.auth();
          var ready = auth.currentUser ? Promise.resolve(auth.currentUser) : new Promise(function (resolve) {
            var stop = auth.onAuthStateChanged(function (user) { stop(); resolve(user); });
            setTimeout(function () { resolve(auth.currentUser); }, 5000);
          });
          return ready.then(function (user) { return user ? user.getIdToken() : null; }).catch(function () { return null; });
        } catch (e) { return Promise.resolve(null); }
      }
      window.fetch = function (input, init) {
        var url;
        try { url = new URL(input instanceof Request ? input.url : String(input), location.href); } catch (e) { return original(input, init); }
        if (url.hostname !== 'api.mufcapp.net' || !privateApi.test(url.pathname) || !window.Capacitor || !window.Capacitor.nativePromise) {
          return original(input, init);
        }
        var request = new Request(input, init);
        var headers = {};
        request.headers.forEach(function (value, name) { headers[name] = value; });
        var read = (request.method === 'GET' || request.method === 'HEAD') ? Promise.resolve(new ArrayBuffer(0)) : request.arrayBuffer();
        // MUFC Desktop adds the signed-in employee's token to these calls; so does the app.
        var token = headers.authorization ? Promise.resolve(null) : signedInToken();
        return Promise.all([read, token]).then(function (parts) {
          var buffer = parts[0];
          if (parts[1]) headers.authorization = 'Bearer ' + parts[1];
          return window.Capacitor.nativePromise('MUFCDevice', 'request', {
            url: url.href, method: request.method, headers: headers, body: toBase64(buffer)
          });
        }).then(function (result) {
          var empty = result.status === 204 || result.status === 205 || result.status === 304 || request.method === 'HEAD';
          return new Response(empty ? null : fromBase64(result.body), { status: result.status, headers: result.headers });
        }).catch(function (error) {
          throw new TypeError('MUFC network request failed: ' + (error && error.message || error));
        });
      };
    })();
    """
}

// MARK: - Face ID login (works without any website change)

/// Email + password for Face ID login, in this iPhone's Keychain. The item can
/// only be read after Face ID / Touch ID succeeds (never synced or backed up).
enum FaceIDLogin {
    private static let service = "net.mufcapp.app.login"
    private static let account = "mufc-login-v1"
    private static let emailKey = "mufc.faceid.email"
    private static let declinedKey = "mufc.faceid.declined"

    static var savedEmail: String? { UserDefaults.standard.string(forKey: emailKey) }

    static var biometryName: String? {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return nil }
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        default: return nil
        }
    }

    static func declined(_ email: String) -> Bool {
        (UserDefaults.standard.stringArray(forKey: declinedKey) ?? []).contains(email.lowercased())
    }

    static func decline(_ email: String) {
        var list = UserDefaults.standard.stringArray(forKey: declinedKey) ?? []
        list.append(email.lowercased())
        UserDefaults.standard.set(list, forKey: declinedKey)
    }

    private static var identity: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    @discardableResult
    static func save(email: String, password: String) -> Bool {
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
                                                           .biometryAny, nil),
              let data = try? JSONSerialization.data(withJSONObject: ["email": email, "password": password]) else { return false }
        SecItemDelete(identity as CFDictionary)
        var add = identity
        add[kSecAttrAccessControl as String] = access
        add[kSecValueData as String] = data
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { return false }
        UserDefaults.standard.set(email, forKey: emailKey)
        return true
    }

    static func forget() {
        SecItemDelete(identity as CFDictionary)
        UserDefaults.standard.removeObject(forKey: emailKey)
    }

    enum ReadResult { case success(String, String), cancelled, missing, failed }

    /// Shows the Face ID prompt. Call off the main thread.
    static func read() -> ReadResult {
        let context = LAContext()
        context.localizedReason = "登录 MUFC / Sign in to MUFC"
        context.localizedFallbackTitle = ""
        var query = identity
        query[kSecReturnData as String] = true
        query[kSecUseAuthenticationContext as String] = context
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data,
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: String],
                  let email = object["email"], let password = object["password"] else { return .failed }
            return .success(email, password)
        case errSecUserCanceled:
            return .cancelled
        case errSecItemNotFound:
            forget()
            return .missing
        default:
            return .failed
        }
    }

    // The credentials of the last login attempt, held in memory only until the
    // app sees whether that login succeeded.
    private static let lock = NSLock()
    private static var pending: (String, String)?
    static func stash(email: String, password: String) { lock.lock(); pending = (email, password); lock.unlock() }
    static func takePending() -> (String, String)? { lock.lock(); defer { pending = nil; lock.unlock() }; return pending }

    /// Runs on mufcapp.net login pages: removes Google sign-in (Google blocks it
    /// inside apps) and remembers the attempt for the Face ID offer.
    static let loginScript = """
    (function () {
      if (!/^(www\\.)?mufcapp\\.net$/i.test(location.hostname) || !/^\\/(?:has-)?login(?:\\.html)?$/i.test(location.pathname)) return;
      window.__mufcNativeLogin = true;
      var style = document.createElement('style');
      style.textContent = '#google-login{display:none!important}' +
        '.mufc-faceid-button{display:flex;align-items:center;justify-content:center;gap:10px;margin-top:12px;width:100%}' +
        '.mufc-faceid-button svg{width:22px;height:22px}';
      (document.head || document.documentElement).appendChild(style);
      function call(method, options) {
        return window.Capacitor && window.Capacitor.nativePromise
          ? window.Capacitor.nativePromise('MUFCAuth', method, options || {}) : Promise.reject(new Error('unavailable'));
      }
      function ready(fn) { if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', fn); else fn(); }
      ready(function () {
        var form = document.getElementById('login-form');
        var email = document.getElementById('email');
        var password = document.getElementById('password');
        if (!form || !email || !password) return;
        // Google sign-in is fully off in the app: the button stays in the page (the page's
        // own script still updates it) but is hidden, unfocusable and ignores taps.
        var google = document.getElementById('google-login');
        if (google) {
          google.hidden = true;
          google.setAttribute('aria-hidden', 'true');
          google.tabIndex = -1;
          google.onclick = null;
        }
        document.addEventListener('click', function (event) {
          if (event.target && event.target.closest && event.target.closest('#google-login')) {
            event.preventDefault(); event.stopImmediatePropagation();
          }
        }, true);
        form.addEventListener('submit', function () {
          if (email.value && password.value) call('stash', { email: email.value.trim(), password: password.value }).catch(function () {});
        }, true);
        // Face ID sign-in is a button on the native login page (NativeLogin.swift).
      });
    })();
    """
}

@objc(MUFCAuthPlugin)
final class MUFCAuthPlugin: CAPPlugin, CAPBridgedPlugin {
    let identifier = "MUFCAuthPlugin"
    let jsName = "MUFCAuth"
    let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "status", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "unlock", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "stash", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "markAutoPrompted", returnType: CAPPluginReturnPromise)
    ]

    /// The automatic Face ID prompt shows once per app launch.
    static var autoPrompted = false

    @objc func status(_ call: CAPPluginCall) {
        call.resolve(["saved": FaceIDLogin.savedEmail != nil,
                      "biometry": FaceIDLogin.biometryName ?? "",
                      "autoPrompted": Self.autoPrompted])
    }

    @objc func markAutoPrompted(_ call: CAPPluginCall) {
        Self.autoPrompted = true
        call.resolve()
    }

    @objc func stash(_ call: CAPPluginCall) {
        if let email = call.getString("email"), let password = call.getString("password"), !email.isEmpty, !password.isEmpty {
            FaceIDLogin.stash(email: email, password: password)
        }
        call.resolve()
    }

    @objc func unlock(_ call: CAPPluginCall) {
        DispatchQueue.global(qos: .userInitiated).async {
            switch FaceIDLogin.read() {
            case .success(let email, let password): call.resolve(["email": email, "password": password])
            case .cancelled: call.resolve([:])
            case .missing: call.reject("No saved login", "MISSING")
            case .failed: call.reject("Face ID login failed", "FAILED")
            }
        }
    }
}

// MARK: - Push notifications (the Notifications switch in the avatar menu)

/// The website's switch uses Web Push, which needs "Add to Home Screen". In the app the
/// switch drives native push instead (FirebaseMessaging plugin, FCM over APNs) and the
/// device registers with the server as platform "ios-app".
enum NativePush {
    static let script = """
    (function () {
      if (window.__mufcNativePush) return;
      window.__mufcNativePush = true;
      var C = window.Capacitor;
      if (!C || !C.nativePromise) return;
      var call = function (method, options) { return C.nativePromise('FirebaseMessaging', method, options || {}); };
      var base = (window.MU_API_BASE || 'https://api.mufcapp.net').replace(/\\/$/, '');
      var on = null, busy = false;

      function auth() { try { return (window.firebase && firebase.apps && firebase.apps.length) ? firebase.auth() : null; } catch (e) { return null; } }
      function device() {
        var id = localStorage.getItem('mufc-push-device');
        if (!id) { id = crypto.randomUUID(); localStorage.setItem('mufc-push-device', id); }
        return id;
      }
      function prefKey(user) { return 'mufc-push-enabled:' + user.uid; }
      function api(user, body) {
        return user.getIdToken().then(function (token) {
          return fetch(base + '/notification-api/device', { method: 'POST', cache: 'no-store',
            headers: { Authorization: 'Bearer ' + token, 'Content-Type': 'application/json' }, body: JSON.stringify(body) });
        }).then(function (response) {
          return response.json().catch(function () { return {}; }).then(function (result) {
            if (!response.ok) throw new Error(result.error || 'Unable to save notification settings.');
            return result;
          });
        });
      }
      function button() { return document.querySelector('#enable-notifications'); }
      function tell(message) {
        var b = button(); if (!b) return;
        var status = b.nextElementSibling;
        if (status && status.getAttribute('role') === 'status') { status.textContent = message; status.hidden = !message; }
      }
      function paint() {
        var b = button(); if (!b) return;
        var value = String(Boolean(on));
        if (b.getAttribute('aria-checked') !== value) b.setAttribute('aria-checked', value);
        if (b.disabled !== busy) b.disabled = busy;
        b.title = '';
      }
      // Register this phone's current token (it can change) with the server.
      function register(user) {
        return call('getToken').then(function (result) {
          if (!result || !result.token) throw new Error('Unable to register this iPhone. Please retry.');
          return api(user, { deviceId: device(), token: result.token, platform: 'ios-app', userAgent: navigator.userAgent });
        }).then(function () { try { localStorage.setItem(prefKey(user), 'true'); } catch (e) {} on = true; });
      }
      function sync(user) {
        var off = false;
        try { off = localStorage.getItem(prefKey(user)) === 'false'; } catch (e) {}
        if (off) { on = false; paint(); return; }
        call('checkPermissions').then(function (p) {
          if (p && p.receive === 'granted') return register(user);
          // First sign-in on this iPhone: ask once whether to turn notifications on.
          var askedKey = 'mufc-push-asked:' + user.uid, asked = true;
          try { asked = localStorage.getItem(askedKey) === '1'; } catch (e) {}
          if (p && /^prompt/.test(p.receive || '') && !asked && !/\\/(?:has-)?login/.test(location.pathname)) {
            try { localStorage.setItem(askedKey, '1'); } catch (e) {}
            return call('requestPermissions').then(function (q) {
              if (q && q.receive === 'granted') return register(user);
              on = false;
            });
          }
          on = false;
        }).catch(function () {}).then(paint);
      }
      function toggle() {
        var a = auth(), user = a && a.currentUser;
        if (busy) return;
        if (!user) { tell('Please sign in first.'); return; }
        busy = true; paint(); tell('');
        var job = on
          ? api(user, { deviceId: device(), enabled: false }).then(function () {
              try { localStorage.setItem(prefKey(user), 'false'); } catch (e) {} on = false;
            })
          : call('requestPermissions').then(function (p) {
              if (!p || p.receive !== 'granted') {
                throw new Error('Notifications are off for MUFC. Turn them on in iPhone Settings → MUFC → Notifications, then try again.');
              }
              return register(user);
            });
        job.catch(function (error) { tell(error.message || String(error)); })
          .then(function () { busy = false; paint(); });
      }

      // Take over the website's switch: run before its own click handler.
      document.addEventListener('click', function (event) {
        var b = event.target && event.target.closest && event.target.closest('#enable-notifications');
        if (!b) return;
        event.preventDefault(); event.stopImmediatePropagation();
        toggle();
      }, true);
      // The website's script repaints the switch from Web Push state; keep the app's state.
      new MutationObserver(function () {
        var b = button(); if (!b) return;
        if (on !== null && (b.getAttribute('aria-checked') !== String(Boolean(on)) || b.disabled !== busy)) paint();
        var status = b.nextElementSibling;
        if (status && /Home Screen|Web Push|phone only/.test(status.textContent || '')) tell('');
      }).observe(document.documentElement, { subtree: true, attributes: true, attributeFilter: ['aria-checked', 'disabled'], childList: true, characterData: true });

      var tries = 0;
      (function waitForAuth() {
        var a = auth();
        if (!a) { if (++tries < 40) setTimeout(waitForAuth, 250); return; }
        a.onAuthStateChanged(function (user) { on = user ? on : null; if (user) sync(user); });
      })();

      // Tapping a notification opens its page, like the website's notifications.
      try {
        C.Plugins.FirebaseMessaging.addListener('notificationActionPerformed', function (event) {
          var data = (event && event.notification && event.notification.data) || {};
          // Home and HAS Form are not in the app: other notifications open Flights.
          var allowed = ['/schedule', '/read-sign'];
          var path = allowed.indexOf(data.url) >= 0 ? data.url : '/flights.html';
          var type = data.eventType || data.type;
          if (path === '/schedule' && data.source === 'schedule' && (type === 'approval_required' || type === 'schedule_notification')
              && /^[a-zA-Z0-9_-]{1,128}$/.test(data.requestId || '')) {
            path += '?request=' + encodeURIComponent(data.requestId);
          }
          location.href = path;
        });
      } catch (e) {}
    })();
    """
}

// MARK: - App look

/// The app's Flights page background: navy with light-blue waves instead of the
/// website's night photo. Only the app gets this; the website is unchanged.
enum AppStyle {
    static let css = "html.mufc-svc body.service-page,html.mufc-login body.login-orbit,html.mufc-flights body.airport-scene.flight-glass-page,html body.airport-scene.flight-glass-page{background:#08172a url('data:image/webp;base64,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') center top/cover scroll no-repeat!important;background-color:#0a2233!important}" +
        "body.airport-scene.flight-glass-page::before,body.airport-scene.flight-glass-page::after{content:none!important;background:none!important}" +
        "html.mufc-rs [data-filter=\"all\"]{display:none!important}" +
        "html.mufc-login .login-card:before,html.mufc-login .login-card:after{content:none!important;display:none!important}" +
        "html.mufc-briefing #gate-assignments .gate-setting{display:none!important}" +
        "html.mufc-briefing .assignment-person{width:auto!important;min-width:0!important;overflow:visible!important}" +
        "html.mufc-briefing .assignment-person>span:not(.briefing-person-avatar){display:inline!important;position:static!important;width:auto!important;overflow:visible!important}" +
        "html.mufc-briefing .assignment-person .unassign-person{position:static!important;flex:none!important;width:22px!important;height:22px!important;margin:0!important;padding:0!important;transform:none!important}" +
        "html.mufc-briefing #gate-assignments .assignment-cell{flex-wrap:nowrap!important}" +
        "html.mufc-noscroll,html.mufc-noscroll body{overflow:hidden!important;overscroll-behavior:none!important;height:100%!important}" +
        "html.mufc-briefing main{padding-left:12px!important;padding-right:12px!important}" +
        "html.mufc-briefing .briefing-mobile-tabs>button:after,html.mufc-briefing .briefing-mobile-tabs>button:before{content:none!important;display:none!important}" +
        "html.mufc-briefing .mufc-ref-row>button{justify-content:center!important;text-align:center!important}" +
        "html.mufc-briefing:has(#arrival-tab[aria-pressed=true]) #tab-gatelead{display:none!important}" +
        "html.mufc-briefing #gate-assignments>.gate-assignment-row>:not(label){display:none!important}" +
        "html.mufc-briefing .assignment-person{flex:none!important;white-space:nowrap!important;max-width:100%!important}" +
        "html.mufc-briefing .assignment-person>*{white-space:nowrap!important}" +
        "html.mufc-svc body.service-page:before,html.mufc-svc body.service-page:after{content:none!important;background:none!important}" +
        "html.mufc-svc .service-topbar{background:transparent!important;border:0!important;border-bottom:1px solid #ffffff1f!important;box-shadow:none!important;backdrop-filter:none!important;-webkit-backdrop-filter:none!important}" +
        "html.mufc-svc .report-page{background:linear-gradient(160deg,#14304fb8,#081a30cc)!important;border:1px solid #9fc6ff2e!important;border-radius:28px!important;box-shadow:0 22px 44px #00000059,inset 0 1px 0 #ffffff14!important;backdrop-filter:blur(14px)!important;-webkit-backdrop-filter:blur(14px)!important}" +
        "html.mufc-svc .report-page input:not([type=checkbox]):not([type=radio]),html.mufc-svc .report-page select{background:#06132599!important;border:1px solid #9fc6ff33!important;border-radius:16px!important;color:#f2f6ff!important;-webkit-text-fill-color:#f2f6ff!important}" +
        "html.mufc-svc .report-page .detail-action,html.mufc-svc .departure-rush-link,html.mufc-svc a.departure-rush,html.mufc-svc .report-mode-actions>button{background:linear-gradient(160deg,#163557d9,#0a1d36e6)!important;border:1px solid #9fc6ff38!important;border-radius:18px!important;box-shadow:0 10px 22px #0000004d,inset 0 1px 0 #ffffff14!important;color:#f2f6ff!important}" +
        "html.mufc-svc .report-page .detail-action.is-active{border-color:#6fc0ff!important;box-shadow:0 0 0 1px #6fc0ff,0 0 18px #3d9bff66!important}" +
        "html.mufc-svc .report-page button[type=submit],html.mufc-svc .report-page .report-run,html.mufc-svc .report-page .report-download:not([hidden]),html.mufc-svc .report-page .primary-action{background:linear-gradient(180deg,#183d6a,#0b2546)!important;border:1.5px solid #6fc0ff!important;border-radius:18px!important;box-shadow:0 0 16px #3d9bff59,inset 0 1px 0 #ffffff1f!important;color:#fff!important}" +
        "html.mufc-svc .report-page button:disabled{opacity:.55!important}" +
        ".mufc-reissue-list{display:flex;flex-direction:column;gap:10px;margin-top:12px}" +
        ".mufc-reissue-card{padding:14px 16px;border:1px solid #9fc6ff2e;border-radius:18px;background:#06132599;color:#e8f0ff}" +
        ".mufc-reissue-card header{display:flex;justify-content:space-between;gap:10px;align-items:baseline;margin-bottom:8px}" +
        ".mufc-reissue-card header strong{font:800 16px -apple-system,system-ui,sans-serif;color:#fff}" +
        ".mufc-reissue-card header strong{min-width:0;overflow-wrap:anywhere}" +
        ".mufc-reissue-card header span{flex:none;white-space:nowrap;font:600 13px -apple-system,system-ui,sans-serif;color:#9fc6ff}" +
        ".mufc-reissue-remark{display:flex;flex-direction:column;gap:4px;margin-top:10px;font:600 11px -apple-system,system-ui,sans-serif;letter-spacing:.06em;text-transform:uppercase;color:#8fa6c8}" +
        ".mufc-reissue-remark input{box-sizing:border-box;width:100%;height:44px;padding:0 12px;border:1px solid #9fc6ff4d;border-radius:12px;background:#0b1d36;color:#f2f6ff;font:500 16px -apple-system,system-ui,sans-serif;letter-spacing:0;text-transform:none}" +
        ".mufc-reissue-remark input.is-saving{border-color:#f5c26b}.mufc-reissue-remark input.is-save-error{border-color:#ff7a7a}" +
        ".mufc-reissue-card dl{display:grid;grid-template-columns:1fr 1fr;gap:8px 12px;margin:0}" +
        ".mufc-reissue-card dt{font:600 11px -apple-system,system-ui,sans-serif;letter-spacing:.06em;text-transform:uppercase;color:#8fa6c8}" +
        ".mufc-reissue-card dd{margin:2px 0 0;font:700 15px -apple-system,system-ui,sans-serif;color:#f2f6ff}" +
        ".mufc-reissue-card p{margin:10px 0 0;color:#c9d7ee;font-size:14px}" +
        "html.mufc-login body.login-orbit:before,html.mufc-login body.login-orbit:after,html.mufc-login .login-signature,html.mufc-login .brand>svg{display:none!important;content:none!important}" +
        "html.mufc-login body.login-orbit{display:flex!important;align-items:center!important;justify-content:center!important;min-height:100vh!important}" +
        "html.mufc-login .login-card{width:min(88vw,360px)!important;max-width:none!important;margin:0 auto!important;padding:0!important;background:none!important;border:0!important;box-shadow:none!important;backdrop-filter:none!important;-webkit-backdrop-filter:none!important;text-align:center!important}" +
        "html.mufc-login .brand{position:relative!important;display:block!important;margin:0 auto!important;padding-top:18px!important;background:none!important}" +
        "html.mufc-login .brand:before{content:'';position:absolute;left:50%;top:0;width:150px;height:24px;transform:translateX(-35%);background:url(\"data:image/svg+xml,%3Csvg%20xmlns%3D%22http%3A%2F%2Fwww.w3.org%2F2000%2Fsvg%22%20viewBox%3D%220%200%20200%2030%22%3E%3Cpath%20d%3D%22M6%2026C60%204%20140%202%20196%2014%22%20fill%3D%22none%22%20stroke%3D%22%235cc8ff%22%20stroke-width%3D%227%22%20stroke-linecap%3D%22round%22%2F%3E%3C%2Fsvg%3E\") center/contain no-repeat}" +
        "html.mufc-login .brand strong{display:block!important;font:italic 900 58px/1 -apple-system,\"Helvetica Neue\",Arial,sans-serif!important;letter-spacing:-1px!important;color:#fff!important;text-shadow:0 4px 18px #00000059!important}" +
        "html.mufc-login .subhead{margin:12px 0 34px!important;color:#9fd8ff!important;font:500 17px -apple-system,system-ui,sans-serif!important;letter-spacing:.08em!important;opacity:1!important}" +
        "html.mufc-login #login-form{display:flex!important;flex-direction:column!important;gap:16px!important}" +
        "html.mufc-login .field{display:block!important;margin:0!important;position:relative!important}" +
        "html.mufc-login .field input{width:100%!important;height:52px!important;padding:0 48px 0 18px!important;border:1px solid #a8dcff59!important;border-radius:12px!important;background:#ffffff14!important;box-shadow:inset 0 1px 0 #ffffff14!important;color:#fff!important;-webkit-text-fill-color:#fff!important;font:500 16px -apple-system,system-ui,sans-serif!important}" +
        "html.mufc-login .field input::placeholder{color:#e6f2ffcc!important;-webkit-text-fill-color:#e6f2ffcc!important}" +
        "html.mufc-login .password-toggle{color:#e6f2ff!important;background:none!important}" +
        "html.mufc-login .login-button:not(.mufc-faceid-button){position:relative!important;height:52px!important;margin:6px 0 0!important;border:0!important;border-radius:12px!important;background:linear-gradient(180deg,#c9ebff,#8fd0f7)!important;box-shadow:0 8px 24px #3aa8ff47!important;color:#102a44!important;font:700 18px -apple-system,system-ui,sans-serif!important}" +
        "html.mufc-login .login-button:not(.mufc-faceid-button):after{content:'';position:absolute;right:18px;top:50%;width:22px;height:22px;margin-top:-11px;background:url(\"data:image/svg+xml,%3Csvg%20xmlns%3D%22http%3A%2F%2Fwww.w3.org%2F2000%2Fsvg%22%20viewBox%3D%220%200%2024%2024%22%20fill%3D%22none%22%20stroke%3D%22%23102a44%22%20stroke-width%3D%222.2%22%20stroke-linecap%3D%22round%22%20stroke-linejoin%3D%22round%22%3E%3Cpath%20d%3D%22M4%2012h15M13%206l6%206-6%206%22%2F%3E%3C%2Fsvg%3E\") center/contain no-repeat}" +
        "html.mufc-login .mufc-faceid-button{position:relative!important;display:flex!important;align-items:center!important;justify-content:center!important;gap:12px!important;height:52px!important;margin:0!important;border:1px solid #a8dcff73!important;border-radius:12px!important;background:#ffffff0f!important;box-shadow:none!important;color:#fff!important;font:600 16px -apple-system,system-ui,sans-serif!important}" +
        "html.mufc-login .mufc-faceid-button svg{width:26px!important;height:26px!important}" +
        "html.mufc-login .mufc-faceid-button:after{content:'';position:absolute;right:18px;top:50%;width:20px;height:20px;margin-top:-10px;background:url(\"data:image/svg+xml,%3Csvg%20xmlns%3D%22http%3A%2F%2Fwww.w3.org%2F2000%2Fsvg%22%20viewBox%3D%220%200%2024%2024%22%20fill%3D%22none%22%20stroke%3D%22%23ffffff%22%20stroke-width%3D%222.2%22%20stroke-linecap%3D%22round%22%20stroke-linejoin%3D%22round%22%3E%3Cpath%20d%3D%22M4%2012h15M13%206l6%206-6%206%22%2F%3E%3C%2Fsvg%3E\") center/contain no-repeat}" +
        "html.mufc-login .login-status{margin:4px 0 0!important;color:#cfe6ff!important;font-size:13px!important}" +
        "html.mufc-briefing .briefing-shell{padding-top:6px!important}" +
        "html.mufc-briefing main.briefing-shell,html.mufc-briefing main.briefing-shell.has-reference-tabs,html.mufc-briefing .employee-sheet-view.briefing-shell{padding-left:14px!important;padding-right:14px!important}" +
        "html.mufc-briefing .briefing-card.flight-information{padding:12px!important;box-sizing:border-box!important}" +
        "html.mufc-briefing .briefing-datebar{display:block!important;width:100%!important;margin:12px 0 0!important}" +
        "html.mufc-briefing .briefing-actions{display:grid!important;grid-template-columns:repeat(auto-fit,minmax(64px,1fr))!important;gap:8px!important;width:100%!important;margin:0!important}" +
        "html.mufc-briefing .briefing-actions>[hidden]{display:none!important}" +
        "html.mufc-briefing .briefing-actions>button,html.mufc-briefing .briefing-actions>#briefing-status,html.mufc-briefing .mufc-ref-row>button{display:flex!important;align-items:center!important;justify-content:center!important;gap:6px!important;height:40px!important;min-width:0!important;margin:0!important;padding:0 6px!important;border:1px solid #dfe7f2!important;border-radius:12px!important;background:#fff!important;box-shadow:0 2px 8px #1d3c6a12!important;color:#24365a!important;font:600 14px -apple-system,system-ui,sans-serif!important;white-space:nowrap!important;overflow:hidden!important;text-overflow:ellipsis!important;writing-mode:horizontal-tb!important;transform:none!important}" +
        "html.mufc-briefing #briefing-clear{color:#d43c3c!important}" +
        "html.mufc-briefing .briefing-actions>#briefing-status{font-size:0!important;color:transparent!important}" +
        "html.mufc-briefing .briefing-actions>#briefing-status:after{content:attr(data-short);font:700 14px -apple-system,system-ui,sans-serif;color:#24365a}" +
        "html.mufc-briefing .briefing-actions>#briefing-status[data-state=ok]:after{color:#1f8a4c}" +
        "html.mufc-briefing .briefing-actions>#briefing-status[data-state=error]:after{color:#d43c3c}" +
        // No "Saved." box: the status shows only when saving fails.
        "html.mufc-briefing .briefing-actions>#briefing-status:not([data-state=error]){display:none!important}" +
        "html.mufc-briefing .briefing-reference-rail.mufc-ref-row{position:static!important;inset:auto!important;transform:none!important;display:grid!important;grid-auto-flow:column!important;grid-auto-columns:1fr!important;gap:8px!important;width:auto!important;height:auto!important;margin:8px 0 0!important;padding:0!important;background:none!important;border:0!important;box-shadow:none!important;writing-mode:horizontal-tb!important;z-index:auto!important}" +
        "html.mufc-briefing .mufc-ref-row>button[hidden],html.mufc-briefing .mufc-ref-row>[data-reference=gatelead]{display:none!important}" +
        "html.mufc-briefing .mufc-ref-row>button:before{content:'';width:18px;height:18px;flex:none;background:center/contain no-repeat}" +
        "html.mufc-briefing .mufc-ref-row>[data-reference=membership]:before{background-image:url(\"data:image/svg+xml,%3Csvg%20xmlns%3D%22http%3A%2F%2Fwww.w3.org%2F2000%2Fsvg%22%20viewBox%3D%220%200%2024%2024%22%20fill%3D%22none%22%20stroke%3D%22%232563c9%22%20stroke-width%3D%221.8%22%3E%3Crect%20x%3D%223%22%20y%3D%225%22%20width%3D%2218%22%20height%3D%2214%22%20rx%3D%222%22%2F%3E%3Ccircle%20cx%3D%229%22%20cy%3D%2211%22%20r%3D%222%22%2F%3E%3Cpath%20d%3D%22M6%2016c.6-1.6%201.7-2.4%203-2.4s2.4.8%203%202.4M14%2010h4M14%2014h3%22%2F%3E%3C%2Fsvg%3E\")}" +
        "html.mufc-briefing .mufc-ref-row>[data-reference=important]:before{background-image:url(\"data:image/svg+xml,%3Csvg%20xmlns%3D%22http%3A%2F%2Fwww.w3.org%2F2000%2Fsvg%22%20viewBox%3D%220%200%2024%2024%22%20fill%3D%22none%22%20stroke%3D%22%23e08a1e%22%20stroke-width%3D%221.8%22%3E%3Ccircle%20cx%3D%2212%22%20cy%3D%2212%22%20r%3D%229%22%2F%3E%3Cpath%20d%3D%22M12%2011v5M12%208h.01%22%2F%3E%3C%2Fsvg%3E\")}" +
        "html.mufc-briefing .mufc-ref-row>[data-reference=price]:before{background-image:url(\"data:image/svg+xml,%3Csvg%20xmlns%3D%22http%3A%2F%2Fwww.w3.org%2F2000%2Fsvg%22%20viewBox%3D%220%200%2024%2024%22%20fill%3D%22none%22%20stroke%3D%22%232e9a5e%22%20stroke-width%3D%221.8%22%3E%3Cpath%20d%3D%22M3%2012V4h8l10%2010-8%208z%22%2F%3E%3Ccircle%20cx%3D%227.5%22%20cy%3D%228.5%22%20r%3D%221.5%22%2F%3E%3C%2Fsvg%3E\")}" +
        "html.mufc-briefing .mufc-ref-row>[data-reference=contacts]:before{background-image:url(\"data:image/svg+xml,%3Csvg%20xmlns%3D%22http%3A%2F%2Fwww.w3.org%2F2000%2Fsvg%22%20viewBox%3D%220%200%2024%2024%22%20fill%3D%22none%22%20stroke%3D%22%232563c9%22%20stroke-width%3D%221.8%22%20stroke-linecap%3D%22round%22%20stroke-linejoin%3D%22round%22%3E%3Cpath%20d%3D%22M6.5%203.5h3l1.5%204-2%201.3a11%2011%200%200%200%206.2%206.2l1.3-2%204%201.5v3a2%202%200%200%201-2%202A16%2016%200%200%201%204.5%205.5a2%202%200%200%201%202-2z%22%2F%3E%3C%2Fsvg%3E\")}" +
        "html.mufc-briefing .mufc-ref-row>[data-reference=instructions]:before{background-image:url(\"data:image/svg+xml,%3Csvg%20xmlns%3D%22http%3A%2F%2Fwww.w3.org%2F2000%2Fsvg%22%20viewBox%3D%220%200%2024%2024%22%20fill%3D%22none%22%20stroke%3D%22%237a4fd0%22%20stroke-width%3D%221.8%22%20stroke-linecap%3D%22round%22%20stroke-linejoin%3D%22round%22%3E%3Cpath%20d%3D%22M14%203H7a2%202%200%200%200-2%202v14a2%202%200%200%200%202%202h10a2%202%200%200%200%202-2V8z%22%2F%3E%3Cpath%20d%3D%22M14%203v5h5M9%2012h6M9%2016h6%22%2F%3E%3C%2Fsvg%3E\")}" +
        "html.mufc-briefing .mufc-ref-row>[data-reference=lostfound]:before{background-image:url(\"data:image/svg+xml,%3Csvg%20xmlns%3D%22http%3A%2F%2Fwww.w3.org%2F2000%2Fsvg%22%20viewBox%3D%220%200%2024%2024%22%20fill%3D%22none%22%20stroke%3D%22%23e08a1e%22%20stroke-width%3D%221.8%22%20stroke-linecap%3D%22round%22%20stroke-linejoin%3D%22round%22%3E%3Crect%20x%3D%223%22%20y%3D%227%22%20width%3D%2213%22%20height%3D%2211%22%20rx%3D%222%22%2F%3E%3Cpath%20d%3D%22M7%207V5h5v2%22%2F%3E%3Ccircle%20cx%3D%2217.5%22%20cy%3D%2215.5%22%20r%3D%223%22%2F%3E%3Cpath%20d%3D%22M19.7%2017.7l2%202%22%2F%3E%3C%2Fsvg%3E\")}" +
        "html.mufc-briefing .briefing-mobile-tabs{display:grid!important;grid-auto-flow:column!important;grid-auto-columns:1fr!important;gap:0!important;margin:12px 0 0!important;padding:4px 6px 0!important;border:1px solid #e3eaf5!important;border-radius:16px!important;background:#fff!important;box-shadow:0 2px 10px #1d3c6a10!important}" +
        "html.mufc-briefing .briefing-mobile-tabs>[hidden]{display:none!important}" +
        "html.mufc-briefing .briefing-mobile-tabs>button{display:flex!important;flex-direction:row!important;align-items:center!important;justify-content:center!important;gap:6px!important;height:44px!important;margin:0!important;padding:0 4px!important;border:0!important;border-bottom:3px solid transparent!important;border-radius:0!important;background:none!important;box-shadow:none!important;color:#5b6e8c!important;font:600 15px -apple-system,system-ui,sans-serif!important}" +
        "html.mufc-briefing .briefing-mobile-tabs>button>span{font-size:15px!important;margin:0!important}" +
        "html.mufc-briefing .briefing-mobile-tabs>button[aria-selected=true]{color:#1d5fb4!important;border-bottom-color:#1d5fb4!important;font-weight:800!important}" +
        "html.mufc-briefing .briefing-panel .briefing-card{border:1px solid #e3eaf5!important;border-radius:18px!important;background:#fff!important;box-shadow:0 4px 16px #1d3c6a12!important}" +
        "html.mufc-briefing .briefing-panel input:not([type=checkbox]):not([type=radio]),html.mufc-briefing .briefing-panel textarea,html.mufc-briefing .briefing-panel select{background-color:#f7f9fd!important;border:1px solid #dfe6f1!important;border-radius:10px!important;color:#14233d!important;font-weight:700!important;box-shadow:none!important}" +
        "html.mufc-briefing .flight-information>h2{display:none!important}" +
        "html.mufc-briefing .flight-information{padding:0!important;background:none!important;border:0!important;box-shadow:none!important}" +
        "html.mufc-briefing .flight-information .flight-fields{display:grid!important;grid-template-columns:1fr 1fr!important;gap:10px!important}" +
        "html.mufc-briefing .flight-fields>label:not([hidden]){display:flex!important;flex-direction:column!important;gap:4px!important;margin:0!important;padding:10px 12px!important;border:1px solid #e3eaf5!important;border-radius:14px!important;background:#fff!important;box-shadow:0 2px 10px #1d3c6a10!important;color:#33425c!important;font:600 13px -apple-system,system-ui,sans-serif!important}" +
        "html.mufc-briefing .flight-fields>label:not([hidden]) input{width:100%!important;padding:4px 8px!important;font-size:19px!important}" +
        "html.mufc-briefing .flight-fields>label:has(#briefing-flight){order:-2;flex-direction:row!important;align-items:center!important;gap:10px!important;margin-right:-10px!important;padding:14px 4px 14px 16px!important;border:0!important;border-radius:16px 0 0 16px!important;background:#0f2a5a!important;font-size:0!important;color:transparent!important;box-shadow:0 6px 18px #0f2a5a40!important}" +
        "html.mufc-briefing .flight-fields>label:has(#briefing-flight):before{content:'\\2708';font-size:24px;color:#fff}" +
        "html.mufc-briefing .flight-fields>label:has(#etab-gate){order:-1;flex-direction:row!important;align-items:center!important;justify-content:flex-end!important;gap:8px!important;padding:14px 16px 14px 12px!important;border:0!important;border-left:1px solid #ffffff40!important;border-radius:0 16px 16px 0!important;background:linear-gradient(90deg,#0f2a5a,#1d4d9a)!important;color:#dfe8f7!important;font-size:16px!important;box-shadow:0 6px 18px #0f2a5a40!important}" +
        "html.mufc-briefing .flight-fields>label:has(#briefing-flight) input,html.mufc-briefing .flight-fields>label:has(#etab-gate) input{padding:0!important;border:0!important;background:transparent!important;font-size:28px!important;font-weight:800!important}" +
        "html.mufc-briefing .flight-fields>label:has(#briefing-flight) input{color:#fff!important;-webkit-text-fill-color:#fff!important}" +
        "html.mufc-briefing .flight-fields>label:has(#etab-gate) input{width:4.2em!important;color:#f5d38a!important;-webkit-text-fill-color:#f5d38a!important}" +
        "html.mufc-briefing .booking-table{display:flex!important;flex-direction:column!important;gap:8px!important}" +
        "html.mufc-briefing .booking-row{display:grid!important;grid-template-columns:48px 1fr 1fr 1fr!important;align-items:center!important;gap:8px!important;padding:6px!important;border:1px solid #e8eef7!important;border-radius:12px!important;background:#fbfcff!important}" +
        "html.mufc-briefing .booking-row.booking-heading{padding:0 6px!important;border:0!important;background:none!important;color:#6b7a92!important;font:600 12px -apple-system,system-ui,sans-serif!important;text-align:center!important}" +
        "html.mufc-briefing .booking-row>strong{display:flex!important;align-items:center!important;justify-content:center!important;height:38px!important;border-radius:10px!important;background:#e3eefc!important;color:#1d3c6a!important;font-size:18px!important}" +
        "html.mufc-briefing .booking-row input{text-align:center!important;font-size:18px!important}" +
        "html.mufc-briefing .assignment-switch{display:grid!important;grid-template-columns:1fr 1fr!important;gap:4px!important;padding:4px!important;border-radius:14px!important;background:#eef2f8!important}" +
        "html.mufc-briefing .assignment-switch .assignment-slider{display:none!important}" +
        "html.mufc-briefing .assignment-switch>button{height:36px!important;border:0!important;border-radius:10px!important;background:transparent!important;color:#4a5b78!important;font:700 14px -apple-system,system-ui,sans-serif!important}" +
        "html.mufc-briefing .assignment-switch>button[aria-selected=true]{background:#1d5fb4!important;color:#fff!important;box-shadow:0 4px 10px #1d5fb440!important}" +
        "html.mufc-briefing .duty-fields>label:not([hidden]){display:grid!important;grid-template-columns:38% 1fr!important;align-items:center!important;gap:8px!important;margin:0!important;padding:9px 4px!important;border:0!important;border-bottom:1px solid #edf1f7!important;border-radius:0!important;background:none!important;box-shadow:none!important;color:#1c2b45!important;font:700 15px -apple-system,system-ui,sans-serif!important}" +
        "html.mufc-briefing .assignment-cell{display:flex!important;flex-wrap:wrap!important;align-items:center!important;gap:6px!important;min-width:0!important;background:none!important;border:0!important;padding:0!important}" +
        "html.mufc-briefing .assignment-cell input{min-width:0!important;height:34px!important;font-size:14px!important;font-weight:500!important}" +
        "html.mufc-briefing .assignment-person{display:inline-flex!important;align-items:center!important;gap:6px!important;height:32px!important;margin:0!important;padding:0 8px 0 3px!important;border:1px solid #dfe6f1!important;border-radius:16px!important;background:#fff!important;box-shadow:0 1px 4px #1d3c6a14!important;color:#14233d!important;font:700 14px -apple-system,system-ui,sans-serif!important}" +
        "html.mufc-briefing .assignment-person .briefing-person-avatar{width:26px!important;height:26px!important;flex:none!important;border-radius:50%!important;overflow:hidden!important}" +
        "html.mufc-briefing .assignment-person .briefing-person-avatar img{width:100%!important;height:100%!important;object-fit:cover!important;border-radius:50%!important}" +
        "html.mufc-briefing .assignment-add{width:30px!important;height:30px!important;flex:none!important;padding:0!important;border:1px solid #cfd9e8!important;border-radius:50%!important;background:#fff!important;color:#2b3d5c!important;font:600 18px/1 -apple-system,system-ui,sans-serif!important}" +
        "html.mufc-briefing .counter-assignment:not([hidden]){border-radius:12px!important}" +
        "html.mufc-briefing #gate-assignments .gate-role{display:flex!important;align-items:center!important;gap:8px!important;padding:0!important;border:0!important;background:none!important;box-shadow:none!important}" +
        "html.mufc-briefing #gate-assignments .gate-role:before{content:'';width:10px;height:10px;flex:none;border-radius:50%;background:#2f79e6}" +
        "html.mufc-briefing #gate-assignments label:nth-of-type(3) .gate-role:before,html.mufc-briefing #gate-assignments label:nth-of-type(10) .gate-role:before{background:#8b5cf6}" +
        "html.mufc-briefing #gate-assignments label:nth-of-type(n+4):nth-of-type(-n+7) .gate-role:before,html.mufc-briefing #gate-assignments label:nth-of-type(12) .gate-role:before{background:#2e9a5e}" +
        "html.mufc-briefing #gate-assignments label:nth-of-type(8) .gate-role:before,html.mufc-briefing #gate-assignments label:nth-of-type(9) .gate-role:before{background:#f59e0b}" +
        "html.mufc-briefing #gate-assignments .gate-role textarea{padding:0!important;border:0!important;background:transparent!important;color:#1c2b45!important;-webkit-text-fill-color:#1c2b45!important;font:700 15px/1.2 -apple-system,system-ui,sans-serif!important;resize:none!important;box-shadow:none!important}" +
        "html.mufc-briefing .gate-control-dialog .briefing-card{border:1px solid #e3eaf5!important;border-radius:18px!important;background:#fff!important;box-shadow:0 4px 16px #1d3c6a12!important}" +
        "html.mufc-briefing .gate-control-inputs>section:first-child>label{position:relative!important;display:grid!important;grid-template-columns:1fr 120px!important;align-items:center!important;gap:10px!important;margin:0!important;padding:10px 0 10px 28px!important;color:#1c2b45!important;font:600 15px -apple-system,system-ui,sans-serif!important}" +
        "html.mufc-briefing .gate-control-inputs>section:first-child>label:before{content:'';position:absolute;left:4px;top:50%;width:12px;height:12px;margin-top:-8px;border:2.5px solid #2f79e6;border-radius:50%;background:#fff}" +
        "html.mufc-briefing .gate-control-inputs>section:first-child>label:not(:last-of-type):after{content:'';position:absolute;left:11px;top:calc(50% + 8px);height:calc(100% - 14px);width:2px;background:#bcd3f3}" +
        "html.mufc-briefing .gate-control-inputs>section:first-child input,html.mufc-briefing .gate-delay-inputs input{padding-right:30px!important;background:#fff url(\"data:image/svg+xml,%3Csvg%20xmlns%3D%22http%3A%2F%2Fwww.w3.org%2F2000%2Fsvg%22%20viewBox%3D%220%200%2024%2024%22%20fill%3D%22none%22%20stroke%3D%22%236b7a92%22%20stroke-width%3D%222%22%3E%3Cpath%20d%3D%22M4%2020h4L19%209l-4-4L4%2016z%22%2F%3E%3C%2Fsvg%3E\") right 10px center/14px no-repeat!important;border:1px solid #cfd9e8!important;border-radius:10px!important;text-align:center!important;font:800 17px -apple-system,system-ui,sans-serif!important;color:#14233d!important}" +
        "html.mufc-briefing .gate-control-pax{display:grid!important;grid-template-columns:repeat(4,1fr)!important;gap:8px!important}" +
        "html.mufc-briefing .gate-control-pax>label{display:flex!important;flex-direction:column!important;align-items:center!important;gap:2px!important;padding:8px 4px!important;border-radius:12px!important;background:#f1f6fd!important;color:#33425c!important;font:800 15px -apple-system,system-ui,sans-serif!important}" +
        "html.mufc-briefing .gate-control-pax input{width:100%!important;border:0!important;background:transparent!important;text-align:center!important;font:800 26px -apple-system,system-ui,sans-serif!important;color:#14233d!important}" +
        "html.mufc-briefing .gate-delay-inputs{display:grid!important;grid-template-columns:110px 1fr!important;gap:8px!important}" +
        "html.mufc-briefing .gate-delay-inputs input{text-align:left!important;font-weight:600!important}" +
        "html.mufc-briefing .mufc-ref-row>button{gap:4px!important;padding:0 4px!important;font-size:13px!important}" +
        "html.mufc-briefing .mufc-ref-row>button:before{width:16px!important;height:16px!important}" +
        "html.mufc-briefing .briefing-mobile-tabs>button{white-space:nowrap!important;font-size:14px!important}" +
        "html.mufc-briefing .flight-fields>label:has([data-field=boardingTime]),html.mufc-briefing .flight-fields>label:has([data-field=sta]){order:1}" +
        "html.mufc-briefing .flight-fields>label:has([data-field=etd]),html.mufc-briefing .flight-fields>label:has([data-field=eta]){order:2}" +
        "html.mufc-briefing .flight-fields>label:has([data-field=registration]){order:3}" +
        "html.mufc-briefing .flight-fields>label:has([data-field=aircraftType]){order:4}" +
        "html.mufc-briefing .mufc-ref-row>button{font-size:12px!important;letter-spacing:-.1px!important}" +
        "html.mufc-briefing #gate-assignments>label:not([hidden]){display:grid!important;grid-template-columns:40% 1fr auto!important;align-items:center!important;gap:8px!important;margin:0!important;padding:8px 4px!important;border:0!important;border-bottom:1px solid #edf1f7!important;border-radius:0!important;background:none!important;box-shadow:none!important}" +
        "html.mufc-briefing #gate-assignments .gate-role textarea{width:100%!important;min-height:0!important;height:auto!important;text-align:left!important;font-size:14px!important;overflow:hidden!important}" +
        "html.mufc-briefing #gate-assignments>label:nth-child(4) .gate-role:before,html.mufc-briefing #gate-assignments>label:nth-child(11) .gate-role:before{background:#8b5cf6!important}" +
        "html.mufc-briefing #gate-assignments>label:nth-child(n+5):nth-child(-n+8) .gate-role:before,html.mufc-briefing #gate-assignments>label:nth-child(13) .gate-role:before{background:#2e9a5e!important}" +
        "html.mufc-briefing #gate-assignments>label:nth-child(9) .gate-role:before,html.mufc-briefing #gate-assignments>label:nth-child(10) .gate-role:before{background:#f59e0b!important}" +
        "html.mufc-briefing .gate-control-dialog input:not([type=checkbox]),html.mufc-briefing .gate-control-dialog textarea{background-color:#fff!important;border:1px solid #cfd9e8!important;border-radius:10px!important;box-shadow:none!important;color:#14233d!important}" +
        "html.mufc-briefing .gate-control-dialog .gate-control-inputs>section:first-child>label{font-size:14px!important;font-weight:600!important;grid-template-columns:1fr 112px!important}" +
        "html.mufc-briefing .gate-control-dialog .gate-control-inputs>section:first-child input,html.mufc-briefing .gate-control-dialog .gate-delay-inputs input{padding-right:28px!important;background:#fff url(\"data:image/svg+xml,%3Csvg%20xmlns%3D%22http%3A%2F%2Fwww.w3.org%2F2000%2Fsvg%22%20viewBox%3D%220%200%2024%2024%22%20fill%3D%22none%22%20stroke%3D%22%236b7a92%22%20stroke-width%3D%222%22%3E%3Cpath%20d%3D%22M4%2020h4L19%209l-4-4L4%2016z%22%2F%3E%3C%2Fsvg%3E\") right 9px center/13px no-repeat!important;font-size:16px!important}" +
        "html.mufc-briefing .gate-control-dialog .gate-control-pax input{border:0!important;background:transparent!important;font-size:24px!important}" +
        "html.mufc-briefing .gate-control-dialog .gate-control-pax>label{font-size:14px!important}" +
        "html.mufc-briefing #gate-assignments>.gate-assignment-row{margin:0!important;padding:0!important;border:0!important;border-radius:0!important;background:none!important;box-shadow:none!important}" +
        "html.mufc-briefing #gate-assignments>.gate-assignment-row>label:not([hidden]){display:grid!important;grid-template-columns:40% 1fr!important;align-items:center!important;gap:8px!important;margin:0!important;padding:8px 4px!important;border:0!important;border-bottom:1px solid #edf1f7!important;background:none!important;box-shadow:none!important}" +
        "html.mufc-briefing #gate-assignments>.gate-assignment-row:nth-child(3) .gate-role:before,html.mufc-briefing #gate-assignments>.gate-assignment-row:nth-child(10) .gate-role:before{background:#8b5cf6!important}" +
        "html.mufc-briefing #gate-assignments>.gate-assignment-row:nth-child(n+4):nth-child(-n+7) .gate-role:before,html.mufc-briefing #gate-assignments>.gate-assignment-row:nth-child(12) .gate-role:before{background:#2e9a5e!important}" +
        "html.mufc-briefing #gate-assignments>.gate-assignment-row:nth-child(8) .gate-role:before,html.mufc-briefing #gate-assignments>.gate-assignment-row:nth-child(9) .gate-role:before{background:#f59e0b!important}" +
        "html.mufc-briefing body .gate-control-dialog .gate-control-pax label input[data-field]{background:transparent!important;background-color:transparent!important;border:0!important}" +
        "html.mufc-briefing #gate-assignments>.gate-assignment-row{display:flex!important;align-items:center!important;gap:6px!important;border-bottom:1px solid #edf1f7!important}" +
        "html.mufc-briefing #gate-assignments>.gate-assignment-row>label:not([hidden]){flex:1 1 auto!important;min-width:0!important;grid-template-columns:118px 1fr!important;border-bottom:0!important}" +
        "html.mufc-briefing #gate-assignments>.gate-assignment-row>:not(label){flex:0 0 58px!important;width:58px!important}" +
        "html.mufc-briefing .mufc-ref-row>button{font-size:11.5px!important}" +
        "html.mufc-lbs .case-stat-heading .case-stat-label{display:none!important}html.mufc-lbs [data-case-group=bag-room]>.case-stat-label{font-size:0!important}html.mufc-lbs body tr.case-summary-row>td.mufc-tag:has(.on-hand-tag-summary){display:flex!important;flex-wrap:wrap!important;align-items:center!important;gap:7px 8px!important}html.mufc-lbs body tr.case-summary-row.case-summary-row>td.mufc-tag.mufc-tag .on-hand-tag-summary{display:contents!important}html.mufc-lbs body tr.case-summary-row.case-summary-row>td.mufc-tag.mufc-tag .on-hand-tag-summary>.bag-tag-value,html.mufc-lbs body tr.case-summary-row.case-summary-row>td.mufc-tag.mufc-tag .exchange-tag-flow{order:1!important;flex:0 0 100%!important}html.mufc-lbs body tr.case-summary-row.case-summary-row>td.mufc-tag.mufc-tag .on-hand-match{order:2!important;display:inline-flex!important;align-items:center;height:26px;margin:0!important;padding:0 11px!important;border:0!important;border-radius:13px!important;background:#dcfae6!important;color:#067647!important;font:800 12px Arial,sans-serif!important;letter-spacing:0!important;text-transform:none!important}html.mufc-lbs body tr.case-summary-row.case-summary-row>td.mufc-tag.mufc-tag [data-link-on-hand]{order:3!important;display:inline-flex!important;align-items:center;width:auto!important;min-height:0!important;height:26px!important;margin:0!important;padding:0 14px!important;border:0!important;border-radius:13px!important;background:#2f79e6!important;color:#fff!important;font:800 12px Arial,sans-serif!important;box-shadow:none!important}html.mufc-lbs body tr.case-summary-row.case-summary-row>td.mufc-tag.mufc-tag .exchange-tag-flow{display:flex!important;flex-direction:column-reverse!important;align-items:flex-start!important;gap:4px!important;min-width:0!important;width:auto!important}html.mufc-lbs body tr.case-summary-row.case-summary-row>td.mufc-tag.mufc-tag .exchange-tag-arrow{display:none!important}html.mufc-lbs body tr.case-summary-row.case-summary-row>td.mufc-tag.mufc-tag .exchange-tag-old{font:600 13px/17px -apple-system,system-ui,sans-serif!important;color:#6b7c98!important;text-decoration:none!important;background:none!important;padding:0!important;border:0!important}html.mufc-lbs body tr.case-summary-row.case-summary-row>td.mufc-tag.mufc-tag .exchange-tag-old:before{content:'Exchanged from';margin-right:5px}html.mufc-lbs [data-case-group=bag-room]>.case-stat-label:after{content:'Unload';font:800 15px/17px Arial,sans-serif;color:#0f1f44;white-space:nowrap;display:block}html.mufc-lbs body tr.case-summary-row>td.mufc-tag,html.mufc-lbs body tr.case-summary-row>td.mufc-tag *{text-overflow:clip!important}html.mufc-lbs body .case-stat-card .case-stat-subtitle{display:block!important;font-size:15px!important;line-height:17px!important;margin:0!important;white-space:nowrap}html.mufc-lbs body .case-stat-card{padding-left:2px!important;padding-right:2px!important}html.mufc-lbs body main{margin-top:0!important}html.mufc-lbs body .page-tabs{position:fixed!important;left:0!important;top:0!important;bottom:0!important;width:min(78vw,300px)!important;z-index:2000!important;display:flex!important;flex-direction:column!important;gap:6px!important;margin:0!important;padding:calc(env(safe-area-inset-top) + 96px) 14px 24px!important;border:0!important;border-right:1px solid #dfe7f3!important;border-radius:0 24px 24px 0!important;background:linear-gradient(180deg,#f7faff,#eaf1fc)!important;transform:translateX(-105%)!important;transition:transform .25s ease!important;box-shadow:none!important;overflow-y:auto!important}html.mufc-lbs.mufc-lbs-drawer body .page-tabs{transform:none!important;box-shadow:14px 0 40px #0a1e4438!important}html.mufc-lbs body .page-tabs:before{content:'LAKE';position:absolute;left:30px;top:calc(env(safe-area-inset-top) + 26px);font:900 28px/1 -apple-system,system-ui,sans-serif;letter-spacing:2px;color:#0f2b55}html.mufc-lbs body .page-tabs:after{content:'BAGGAGE OPERATIONS';position:absolute;left:30px;top:calc(env(safe-area-inset-top) + 62px);font:800 12px/1 -apple-system,system-ui,sans-serif;letter-spacing:2px;color:#56688a}html.mufc-lbs body .page-tabs>.page-tab,html.mufc-lbs body .page-tabs>.page-tab:not(#open-cases-tab):not(#worldtracer-tab):not(#add-baggage-tab){display:flex!important;flex-direction:row!important;align-items:center!important;justify-content:flex-start!important;gap:14px!important;width:100%!important;min-height:54px!important;padding:8px 14px!important;border:1px solid transparent!important;border-radius:16px!important;background:transparent!important;box-shadow:none!important;color:#2b3d5c!important;font:600 16px -apple-system,system-ui,sans-serif!important;text-align:left!important}html.mufc-lbs body .page-tabs>.page-tab .page-tab-icon,html.mufc-lbs body .page-tabs>.page-tab .page-tab-icon img{width:32px!important;height:32px!important;flex:none!important;margin:0!important}html.mufc-lbs body .page-tabs>.page-tab.is-active{background:#fff!important;border-color:#e3ebf7!important;border-left:3px solid #2f79e6!important;box-shadow:0 6px 18px #2f5ea01c!important;color:#1d5fb4!important}html.mufc-lbs body .page-tabs>.page-tab:after,html.mufc-lbs body .page-tabs>.page-tab.is-active:after{display:none!important}.mufc-lbs-scrim{position:fixed;inset:0;z-index:1999;background:#0a142838;opacity:0;pointer-events:none;transition:opacity .2s}html.mufc-lbs-drawer .mufc-lbs-scrim{opacity:1;pointer-events:auto}.mufc-lbs-handle{position:fixed;left:0;top:46%;z-index:1998;width:18px;height:64px;border:0;border-radius:0 12px 12px 0;background:#2f79e6;box-shadow:2px 4px 12px #2f79e655;color:#fff;font:700 16px/64px -apple-system,system-ui,sans-serif;padding:0;text-align:center}html.mufc-lbs-drawer .mufc-lbs-handle{display:none}html.mufc-lbs body tr.case-summary-row{-webkit-mask:none!important;mask:none!important;border:1px solid #e3eaf5!important;border-radius:18px!important;box-shadow:0 6px 18px #3a5a9a17!important}html.mufc-lbs body tr.case-summary-row:after{content:'';position:absolute;right:22px;top:24px;width:9px;height:9px;border-right:2.5px solid #5b6e8c;border-bottom:2.5px solid #5b6e8c;transform:rotate(45deg);transition:transform .2s}html.mufc-lbs body tr.case-summary-row[aria-expanded=true]:after{transform:rotate(-135deg);top:28px}html.mufc-lbs body tr.case-summary-row>td.mufc-tag{padding:15px 52px 15px 60px!important;border-bottom:1px solid #e3eaf5!important;background:linear-gradient(180deg,#f7faff,#eef4fd)!important;font-size:21px!important;line-height:1.2!important}html.mufc-lbs body tr.case-summary-row>td.mufc-tag:before{content:none!important;display:none!important}html.mufc-lbs body tr.case-summary-row>td.mufc-tag:after{left:18px!important;top:50%!important;width:30px!important;height:30px!important;margin-top:-15px!important}html.mufc-lbs body tr.case-summary-row>td.mufc-tag *{color:#1d5fb4!important}html.mufc-lbs body tr.case-summary-row>td:not(.mufc-tag){padding:11px 0!important;font-size:15px!important}html.mufc-lbs body tr.case-summary-row>td:not(.mufc-tag):before{color:#33425c!important}html.mufc-lbs .stage-bar .inline-update{display:flex!important;flex-direction:column!important;align-items:stretch!important;gap:10px!important;width:100%!important;margin:0!important;padding:0!important}html.mufc-lbs .stage-bar [data-cbs-inline-fields]{display:flex!important;flex-direction:column!important;align-items:stretch!important;gap:6px!important;width:100%!important;margin:0!important;padding:0!important}html.mufc-lbs .stage-bar .stage-field,html.mufc-lbs .stage-bar .tracking-stage-picker{display:flex!important;flex-direction:column!important;align-items:stretch!important;gap:6px!important;width:100%!important;margin:0!important;padding:0!important}html.mufc-lbs .stage-bar .stage-label{justify-content:flex-start!important;margin:0!important;padding:0!important}html.mufc-lbs-drawer body header{z-index:2001!important}html.mufc-lbs form.unresolved-update{display:flex!important;flex-direction:column!important;align-items:stretch!important;gap:12px!important}html.mufc-lbs .unresolved-update-fields{display:flex!important;flex-direction:column!important;align-items:stretch!important;align-self:stretch!important;gap:10px!important;width:100%!important;margin:0!important;padding:0!important}html.mufc-lbs .unresolved-update-fields>*{width:100%!important;max-width:none!important;margin:0!important;flex:none!important}html.mufc-lbs .unresolved-update-fields .stage-label{justify-content:flex-start!important}" +
        "html.mufc-lbs body tr.case-summary-row>td.mufc-tag[data-mufc-type]{padding-right:116px!important}" +
        "html.mufc-lbs body tr.case-summary-row>td.mufc-tag[data-mufc-type]:before{content:attr(data-mufc-type)!important;display:block!important;position:absolute;right:52px;top:50%;transform:translateY(-50%);margin:0;font:800 17px -apple-system,system-ui,sans-serif!important;letter-spacing:.3px;color:#1d5fb4!important;pointer-events:none}" +
        "html.mufc-schedule .mufc-off-hidden{display:none!important}html.mufc-schedule .mufc-off-range,html.mufc-schedule .mufc-cto{display:flex;flex-direction:column;gap:6px;margin:0 0 14px}html.mufc-schedule .mufc-range-label{font-size:14px;font-weight:600;color:#33425c}html.mufc-schedule .mufc-range-button{display:flex!important;align-items:center;justify-content:space-between;width:100%!important;min-height:48px;padding:0 14px!important;border:1px solid #dbe3ef!important;border-radius:14px!important;background:#fff!important;color:#16243a!important;font:600 16px -apple-system,system-ui,sans-serif!important;box-shadow:0 2px 8px #1d3c6a10!important}html.mufc-schedule .mufc-range-button svg{color:#2563c9;flex:none}html.mufc-schedule .mufc-cto>div{display:grid;grid-template-columns:1fr 1fr;gap:8px}html.mufc-schedule .mufc-cto button{min-height:44px;border-radius:12px!important;border:1px solid #dbe3ef!important;background:#fff!important;color:#2b3950!important;font:600 15px -apple-system,system-ui,sans-serif!important}html.mufc-schedule .mufc-cto button.is-on{background:#1d5fb4!important;border-color:#1d5fb4!important;color:#fff!important}html.mufc-schedule dialog .mufc-cal-scrim{z-index:2147483000}" +
        "html.mufc-lbs body{background:linear-gradient(180deg,#eef4ff 0%,#e3ecfb 100%)!important}html.mufc-lbs header{background:transparent!important;box-shadow:none!important;border:0!important}html.mufc-lbs .nav-kicker,html.mufc-lbs .sidebar-toggle,html.mufc-lbs .sidebar-action-label{display:none!important}html.mufc-lbs .page-tabs{display:grid!important;grid-template-columns:repeat(3,1fr);gap:4px;overflow:visible!important;margin:6px 12px 0!important;padding:8px 6px!important;border:1px solid #ffffffe6;border-radius:20px;background:linear-gradient(180deg,#ffffffd9,#f1f5fdc7);box-shadow:inset 0 1px #fff,0 8px 22px #3a5a9a1f}html.mufc-lbs .page-tabs>.page-tab:not(#open-cases-tab):not(#worldtracer-tab):not(#add-baggage-tab){display:none!important}html.mufc-lbs .page-tab{display:flex!important;flex-direction:column;align-items:center;justify-content:center;gap:4px;min-width:0!important;width:auto!important;height:auto!important;margin:0!important;padding:4px 2px 8px!important;border:0!important;border-radius:0!important;background:none!important;box-shadow:none!important;color:#14254a!important;font-weight:700!important;position:relative}html.mufc-lbs .page-tab .page-tab-icon{width:34px!important;height:34px!important;margin:0!important;background:none!important;box-shadow:none!important;border:0!important}html.mufc-lbs .page-tab .page-tab-icon img{width:32px!important;height:32px!important}html.mufc-lbs .page-tab .page-tab-label{font-size:15px!important;line-height:1.1;white-space:nowrap;display:block!important}html.mufc-lbs .page-tab .zh{display:none!important}html.mufc-lbs .page-tab.is-active{color:#1f63d8!important}html.mufc-lbs .page-tab.is-active:after{content:'';position:absolute;left:18%;right:18%;bottom:0;height:3px;border-radius:3px;background:#2a6ee0}html.mufc-lbs main.wrap{padding:12px 12px 110px!important}html.mufc-lbs main.wrap>.card{border-radius:24px!important;border:1px solid #ffffffe6!important;background:linear-gradient(180deg,#ffffffe0,#f3f7fee0)!important;box-shadow:inset 0 1px #fff,0 10px 26px #3a5a9a1c!important;padding:18px 14px 20px!important}html.mufc-lbs .case-dashboard-head{display:block!important}html.mufc-lbs .case-dashboard-head h1,html.mufc-lbs main.wrap>.card>h1{font-size:30px!important;font-weight:800!important;color:#0f1f44!important;margin:0 0 14px!important}html.mufc-lbs .case-dashboard-head h1 .zh{display:none!important}html.mufc-lbs .case-search-wrap{display:block!important;width:100%!important}html.mufc-lbs .case-search-wrap input{width:100%!important;height:46px!important;border-radius:14px!important;font-size:16px!important}html.mufc-lbs .case-summary-cards{display:grid!important;grid-template-columns:repeat(3,1fr)!important;gap:10px!important;margin:16px 0 8px!important}html.mufc-lbs .case-stat-card{display:flex!important;flex-direction:column!important;align-items:center!important;justify-content:center!important;gap:6px!important;min-height:0!important;height:auto!important;padding:16px 6px 14px!important;border:1px solid #ffffffe6!important;border-radius:18px!important;background:linear-gradient(180deg,#fff,#f2f6fd)!important;box-shadow:inset 0 1px #fff,0 6px 16px #3a5a9a1a!important;text-align:center!important}html.mufc-lbs .case-stat-card.is-active{border:2px solid #2f79e6!important;background:linear-gradient(180deg,#f3f8ff,#d9e8ff)!important;box-shadow:0 8px 20px #2f79e62e!important}html.mufc-lbs .case-stat-card .case-stat-icon{position:static!important;margin:0!important;width:38px!important;height:38px!important;background:none!important;box-shadow:none!important}html.mufc-lbs .case-stat-card .case-stat-heading,html.mufc-lbs .case-stat-card .case-stat-subtitle{position:static!important;display:block!important;font-size:15px!important;font-weight:800!important;color:#0f1f44!important;text-align:center!important;margin:0!important;line-height:1.15}html.mufc-lbs .case-stat-card .case-stat-count{position:static!important;font-size:34px!important;font-weight:800!important;color:#0f1f44!important;line-height:1!important;margin:0!important}html.mufc-lbs .open-case-group{border:0!important;background:none!important;box-shadow:none!important;padding:0!important;margin-top:8px!important}html.mufc-lbs .open-case-group-head{display:flex!important;align-items:center;gap:8px;padding:10px 2px 12px!important;border-bottom:1px solid #dfe6f3;margin-bottom:14px}html.mufc-lbs .open-case-group-head h2{display:flex!important;align-items:center;gap:8px;font-size:18px!important;font-weight:800!important;color:#0f1f44!important;margin:0!important}html.mufc-lbs .open-case-group-head h2 img{width:28px!important;height:28px!important}html.mufc-lbs .open-case-group-head .case-view-all{margin-left:auto!important;border:0!important;background:none!important;color:#1f63d8!important;font-weight:800!important;font-size:16px!important;box-shadow:none!important;padding:4px!important}html.mufc-lbs .sheet-shell{overflow:visible!important;border:0!important;background:none!important;box-shadow:none!important;max-height:none!important}html.mufc-lbs table.cbs-sheet{display:block!important;width:100%!important;min-width:0!important;border:0!important;background:none!important}html.mufc-lbs table.cbs-sheet colgroup,html.mufc-lbs table.cbs-sheet thead{display:none!important}html.mufc-lbs table.cbs-sheet tbody{display:block!important}html.mufc-lbs tr.case-summary-row{display:flex!important;flex-direction:column;position:relative;margin:0 0 14px;border:1px solid #ffffffe6;border-radius:20px;background:#fff;box-shadow:0 8px 20px #3a5a9a1f;overflow:hidden;-webkit-mask:radial-gradient(circle 11px at 0 94px,#0000 98%,#000) left/51% 100% no-repeat,radial-gradient(circle 11px at 100% 94px,#0000 98%,#000) right/51% 100% no-repeat}html.mufc-lbs tr.case-summary-row>td{display:flex!important;align-items:center;gap:12px;width:auto!important;margin:0 18px;padding:12px 0!important;border:0!important;border-top:1px solid #e8edf6!important;background:none!important;font-size:16px!important;color:#0f1f44!important;text-align:left!important;white-space:normal!important}html.mufc-lbs tr.case-summary-row>td:before{content:attr(data-label);flex:0 0 46%;font-weight:500;color:#26365a}html.mufc-lbs tr.case-summary-row>td{font-weight:800}html.mufc-lbs tr.case-summary-row>td.mufc-tag{order:-1;display:block!important;margin:0;padding:16px 18px 18px 84px!important;border:0!important;border-bottom:2px dashed #9cc0f1!important;background:linear-gradient(120deg,#dceaff,#f4f8ff 70%)!important;font-size:30px!important;letter-spacing:.5px;min-height:88px;position:relative}html.mufc-lbs tr.case-summary-row>td.mufc-tag:before{content:'Bag Tag';display:block;font-size:15px;font-weight:600;color:#26365a;letter-spacing:0;margin-bottom:2px}html.mufc-lbs tr.case-summary-row>td.mufc-tag:after{content:'';position:absolute;left:20px;top:22px;width:46px;height:46px;background:url('/assets/cbs-icons/on-hand.webp') center/contain no-repeat}html.mufc-lbs tr.case-summary-row>td.mufc-tag+td{border-top:0!important}html.mufc-lbs tr.case-summary-row>td.mufc-tag *{font-size:inherit!important;font-weight:800!important;color:#0f1f44!important;background:none!important;border:0!important;padding:0!important}html.mufc-lbs tr.case-summary-row[aria-expanded=true]{border-color:#2f79e6;box-shadow:0 0 0 2px #2f79e6,0 8px 20px #2f79e62e}html.mufc-lbs tr.case-detail-row{display:block!important;margin:-6px 0 18px}html.mufc-lbs tr.case-detail-row[hidden]{display:none!important}html.mufc-lbs tr.case-detail-row>td{display:block!important;padding:0!important;border:0!important;background:none!important}html.mufc-lbs .case-detail-layout{display:flex!important;flex-direction:column!important;gap:14px!important;padding:0!important}html.mufc-lbs .case-progress-column,html.mufc-lbs .case-detail-right{width:auto!important;max-width:none!important;min-width:0!important;position:static!important;height:auto!important;max-height:none!important}html.mufc-lbs .case-detail-right{display:flex!important;flex-direction:column!important;gap:14px!important}html.mufc-lbs .case-detail-right>*{margin:0!important;border-radius:20px!important}html.mufc-lbs .unresolved-update,html.mufc-lbs form.case-update{display:grid!important;grid-template-columns:1fr!important;gap:10px!important;padding:16px!important;background:#fff!important;border:1px solid #e6ecf7!important;box-shadow:0 6px 16px #3a5a9a14!important}html.mufc-lbs .unresolved-update label,html.mufc-lbs .unresolved-update-fields,html.mufc-lbs .unresolved-update-fields label{display:block!important;width:auto!important;grid-column:auto!important}html.mufc-lbs .unresolved-update input,html.mufc-lbs .unresolved-update select,html.mufc-lbs .unresolved-update textarea{width:100%!important;min-height:46px;font-size:16px!important;border-radius:12px!important}html.mufc-lbs .unresolved-update .actions,html.mufc-lbs .unresolved-update .actions button{width:100%!important}html.mufc-lbs .unresolved-update .actions button{min-height:48px;border-radius:14px!important;font-size:17px!important}html.mufc-lbs textarea,html.mufc-lbs input,html.mufc-lbs select{font-size:16px!important}html.mufc-lbs .list-pagination{display:flex!important;justify-content:center;gap:8px;flex-wrap:wrap}html.mufc-lbs .case-stat-card>*{align-self:center!important;justify-self:center!important;text-align:center!important;width:auto!important}html.mufc-lbs .open-case-group-head h2:before{content:'';width:28px;height:28px;flex:none;background:url('/assets/cbs-icons/passenger.webp') center/contain no-repeat}html.mufc-lbs .open-case-group-head h2:has(img):before{display:none}html.mufc-lbs #on-hand-group .open-case-group-head h2:before{background-image:url('/assets/cbs-icons/on-hand.webp')}html.mufc-lbs #bag-room-unload-group .open-case-group-head h2:before{background-image:url('/assets/cbs-icons/bag-room.webp')}html.mufc-lbs [data-case-title-count]{font-size:18px!important;font-weight:800!important;color:#0f1f44!important}html.mufc-lbs #bag-room-unload-group tr.case-summary-row>td.mufc-tag:after{background-image:url('/assets/cbs-icons/bag-room.webp')}html.mufc-lbs #cases-output tr.case-summary-row>td.mufc-tag:after{background-image:url('/assets/cbs-icons/passenger.webp')}html.mufc-lbs tr.case-detail-row,html.mufc-lbs tr.case-detail-row>td{height:auto!important;max-height:none!important;min-height:0!important;overflow:visible!important}html.mufc-lbs tr.case-summary-row>td{height:auto!important;min-height:0!important}html.mufc-lbs .case-progress-column,html.mufc-lbs .tracking-workspace{padding:16px!important;border-radius:20px!important;background:#fff!important;border:1px solid #e6ecf7!important;box-shadow:0 6px 16px #3a5a9a14!important}html.mufc-lbs .case-progress-column .tracking-workspace{padding:0!important;border:0!important;box-shadow:none!important}html.mufc-lbs .on-hand-status{display:flex!important;flex-direction:column;align-items:flex-start;gap:4px}html.mufc-lbs .unresolved-update label,html.mufc-lbs .unresolved-update-fields label{display:flex!important;flex-direction:column!important;align-items:stretch!important;gap:6px!important;margin:0!important}html.mufc-lbs .unresolved-update label>span{text-align:left!important;width:auto!important;font-size:13px!important}html.mufc-lbs .unresolved-update-fields{display:flex!important;flex-direction:column!important;gap:10px!important}html.mufc-lbs .case-progress-column *{overflow-wrap:anywhere;min-width:0}html.mufc-lbs .case-progress-column [class*=tracking-step],html.mufc-lbs .case-progress-column li{max-width:100%!important;box-sizing:border-box}html.mufc-lbs .case-progress-column *{white-space:normal!important;text-overflow:clip!important}html.mufc-report .service-topbar nav,html.mufc-report .flight-switch,html.mufc-report .report-intro .back-home,html.mufc-report .report-intro .eyebrow,html.mufc-report .report-intro p,html.mufc-report a.report-download[href*=\"mufc-report\"],html.mufc-report .report-intro{padding-bottom:4px!important}html.mufc-report .report-mode-actions{display:grid!important;grid-template-columns:1fr 1fr!important;gap:10px!important;margin:0 0 18px!important}html.mufc-report .report-mode-actions>button{width:100%!important;min-width:0!important;height:56px!important;margin:0!important;padding:0 8px!important;font-size:15px!important;white-space:normal!important;line-height:1.15!important}html.mufc-report form.report-form{display:grid!important;grid-template-columns:1fr 1fr!important;gap:14px 10px!important;align-items:end!important}html.mufc-report form.report-form .report-field{display:flex!important;flex-direction:column!important;gap:6px!important;min-width:0!important;width:auto!important;margin:0!important;grid-column:auto!important;grid-row:auto!important}html.mufc-report form.report-form .report-field>span{margin:0!important;line-height:1.2!important}html.mufc-report form.report-form :is(input,select){box-sizing:border-box!important;width:100%!important;min-width:0!important;max-width:100%!important;height:52px!important;margin:0!important;font-size:16px!important;-webkit-appearance:none;appearance:none;text-align:left!important}html.mufc-report form.report-form input[type=date]::-webkit-date-and-time-value{text-align:left}html.mufc-report form.report-form .report-run{grid-column:1/-1!important;width:100%!important;height:52px!important;margin:4px 0 0!important}html.mufc-report .report-actions-row{display:grid!important;grid-template-columns:1fr 1fr!important;gap:10px!important}html.mufc-report .report-actions-row>button{width:100%!important;min-width:0!important;height:52px!important;margin:0!important}html.mufc-report .report-actions-row>button[hidden]{display:none!important}html.mufc-report .report-shell{padding-bottom:110px!important}html.mufc-report .report-actions-row:has(#report-pdf-download[hidden]) #report-download{grid-column:1/-1}html.mufc-report form.report-form .report-run{font-size:17px!important}html.mufc-report .mufc-range-hidden{display:none!important}html.mufc-report .mufc-range{grid-column:1/-1;display:flex;flex-direction:column;gap:6px;min-width:0}html.mufc-report .mufc-range-label{font-size:13px;font-weight:600;color:#c9d6ee}html.mufc-report .mufc-range-button{display:flex!important;align-items:center!important;justify-content:space-between!important;gap:10px!important;width:100%!important;height:52px!important;padding:0 16px!important;border:1.5px solid #3b7be0!important;border-radius:12px!important;background:#fff!important;color:#123a73!important;font:600 16px -apple-system,system-ui,sans-serif!important;box-shadow:0 0 0 3px #3b7be033!important;text-align:left!important}html.mufc-report .mufc-range-button svg{flex:none!important;color:#2563c9!important}.mufc-cal-scrim{position:fixed!important;inset:0!important;z-index:2147483600!important;display:flex!important;align-items:flex-end!important;justify-content:center!important;background:#0a142866!important;-webkit-backdrop-filter:blur(2px)!important;backdrop-filter:blur(2px)!important}.mufc-cal{width:100%!important;max-width:440px!important;box-sizing:border-box!important;padding:18px 16px calc(env(safe-area-inset-bottom) + 18px)!important;border-radius:24px 24px 0 0!important;background:#fff!important;color:#1b2a44!important;font-family:-apple-system,system-ui,sans-serif!important;box-shadow:0 -10px 40px #0a14284d!important}.mufc-cal-head{display:flex!important;align-items:center!important;justify-content:space-between!important;padding:0 4px 12px!important;border-bottom:1px solid #e8edf5!important}.mufc-cal-head strong{font-size:20px!important;font-weight:800!important;color:#1d5fb4!important}.mufc-cal-head button{width:40px!important;height:40px!important;border:0!important;border-radius:20px!important;background:none!important;font-size:26px!important;color:#5a6b86!important}.mufc-cal-grid{display:grid!important;grid-template-columns:repeat(7,1fr)!important;row-gap:6px!important;padding:12px 0 8px!important}.mufc-cal-dow{text-align:center!important;font-size:13px!important;color:#8692a6!important;padding-bottom:6px!important}.mufc-cal-day{position:relative!important;height:44px!important;border:0!important;background:none!important;padding:0!important;font:500 17px -apple-system,system-ui,sans-serif!important;color:#1b2a44!important}.mufc-cal-day b{position:relative!important;z-index:1!important;display:inline-grid!important;place-items:center!important;width:40px!important;height:40px!important;border-radius:20px!important;font-weight:inherit!important}.mufc-cal-day.in-range{background:#e5efff!important;color:#1d5fb4!important}.mufc-cal-day.is-start:not(.is-end){background:linear-gradient(90deg,transparent 50%,#e5efff 50%)!important}.mufc-cal-day.is-end:not(.is-start){background:linear-gradient(90deg,#e5efff 50%,transparent 50%)!important}.mufc-cal-day.is-start b,.mufc-cal-day.is-end b{background:#1d5fb4!important;color:#fff!important;font-weight:800!important}.mufc-cal-day.is-today b:after{content:''!important;position:absolute!important;bottom:4px!important;left:50%!important;width:4px!important;height:4px!important;margin-left:-2px!important;border-radius:2px!important;background:currentColor!important}.mufc-cal-quick{display:flex!important;gap:18px!important;padding:8px 4px 14px!important;border-top:1px solid #e8edf5!important}.mufc-cal-quick button{border:0!important;background:none!important;padding:6px 0!important;font:500 16px -apple-system,system-ui,sans-serif!important;color:#1d5fb4!important}.mufc-cal-foot{display:grid!important;grid-template-columns:1fr 1fr!important;gap:12px!important}.mufc-cal-foot button{height:50px!important;border-radius:12px!important;font:600 17px -apple-system,system-ui,sans-serif!important}.mufc-cal-cancel{border:1px solid #d9dfe9!important;background:#f2f4f8!important;color:#2b3950!important}.mufc-cal-ok{border:0!important;background:#1d5fb4!important;color:#fff!important}html.mufc-report form.report-form .report-field.mufc-range-hidden{display:none!important}html.mufc-report form.report-form>*{order:5}html.mufc-report form.report-form>.report-field:has(#report-flight){order:1}html.mufc-report form.report-form>.report-keyword-field{order:2}html.mufc-report form.report-form>.mufc-range{order:3}html.mufc-report form.report-form>.report-run{order:6}" +
        "html.mufc-flights .flight-actions{display:none!important}" +
        "html,body{overflow-x:hidden!important;max-width:100%}" +
        "body[data-workspace-page=\"profile\"] section[aria-labelledby=\"profile-pbb-title\"],body[data-workspace-page=\"profile\"] .profile-emergency-panel{display:none!important}" +
        "html.mufc-briefing .briefing-roster.mufc-roster{display:block!important;position:fixed!important;z-index:2147483000;top:0;bottom:0;left:0;width:auto!important;max-width:200px!important;min-width:0!important;max-height:none!important;margin:0;padding:calc(env(safe-area-inset-top) + 12px) 8px 110px 10px!important;border-radius:0 22px 22px 0!important;overflow:auto;transform:translateX(-105%);transition:transform .22s ease;background:linear-gradient(160deg,#f7f9fe,#e8eef9)!important;box-shadow:12px 0 30px #1b2f5a33}html.mufc-roster-open .briefing-roster.mufc-roster{transform:none}.mufc-roster-scrim{display:none!important}html.mufc-briefing .mufc-roster h2{font-size:15px!important;margin:0 0 2px!important}html.mufc-briefing .mufc-roster #roster-date{font-size:11px!important;margin:0 0 8px!important}html.mufc-briefing .mufc-roster #roster-people>*{display:flex!important;align-items:center!important;gap:5px!important;margin:0 0 6px!important}html.mufc-briefing .mufc-roster .roster-person{flex:1 1 auto!important;width:auto!important;min-width:0!important;gap:6px!important;padding:5px 8px 5px 5px!important;font-size:14px!important;line-height:1.1!important}html.mufc-briefing .mufc-roster .roster-person img,html.mufc-briefing .mufc-roster .roster-person .avatar,html.mufc-briefing .mufc-roster .roster-person>:first-child{width:26px!important;height:26px!important;min-width:26px!important;font-size:10px!important}html.mufc-briefing .mufc-roster .roster-person span{white-space:nowrap!important;overflow:hidden!important;text-overflow:ellipsis!important;max-width:96px!important}html.mufc-briefing .mufc-roster .roster-shift{flex:none!important;min-width:26px!important;height:26px!important;padding:0 4px!important;font-size:12px!important;line-height:26px!important;border-radius:7px!important}.mufc-roster-toggle{position:fixed;z-index:2147483001;top:42%;left:0;width:28px;height:64px;padding:0;border:1px solid #ffffffe6;border-left:0;border-radius:0 14px 14px 0;background:linear-gradient(180deg,#2f6fd8,#1d4fae);color:#fff;font:700 22px/1 -apple-system,sans-serif;box-shadow:4px 4px 14px #1b2f5a40;transition:left .22s ease}html.mufc-briefing .briefing-roster.mufc-roster .roster-person{-webkit-user-select:none;user-select:none;-webkit-touch-callout:none}.mufc-drag-ghost{position:fixed;z-index:2147483600;pointer-events:none;padding:8px 14px;border-radius:14px;background:#fff;box-shadow:0 10px 28px #1b2f5a55;font:600 15px -apple-system,sans-serif;color:#1b315d;transform:translate(-50%,-120%)}html.mufc-briefing .drag-over{outline:2px dashed #3a72c9!important;outline-offset:2px}" +
        "html.mufc-flights nav.flight-services{display:grid!important;grid-template-columns:repeat(3,minmax(0,1fr))!important}" +
        "html.mufc-flights nav.flight-services>a{display:flex!important}" +
        // Workspace pages (Briefing, Schedule, Read & Sign, Admin): no top menu row and no
        // Permissions button; the side menu opens by swiping right from the left edge.
        "body.workspace-glass .home-topbar .top-nav,body.workspace-glass .home-topbar .menu-toggle,[data-page-permissions]{display:none!important}" +
        // ...and no empty row where that menu was.
        "body.workspace-glass .home-topbar{grid-template-rows:auto!important;min-height:0!important;row-gap:0!important;padding-bottom:7px!important}" +
        "html.mufc-briefing #gate-assignments>.gate-assignment-row>label.gate-setting:not([hidden]){display:none!important}" +
        "html.mufc-briefing #gate-assignments .assignment-person>span:not(.briefing-person-avatar):not(.x){display:inline-block!important;flex:none!important;width:auto!important;min-width:max-content!important}" +
        "html.mufc-lbs tr.case-detail-row>td{display:block!important;width:100%!important;max-width:100%!important;box-sizing:border-box!important}" +
        "html.mufc-lbs .case-detail-layout{display:flex!important;flex-direction:column!important;align-items:stretch!important;width:100%!important;max-width:100%!important}" +
        "html.mufc-lbs .case-detail-layout>*,html.mufc-lbs .case-detail-layout .tracking-workspace,html.mufc-lbs .case-detail-layout .tracking-history,html.mufc-lbs .case-detail-layout .stage-bar,html.mufc-lbs .case-detail-layout .case-activity,html.mufc-lbs .case-detail-layout .case-detail-content{width:100%!important;max-width:100%!important;min-width:0!important;box-sizing:border-box!important;margin-left:0!important;margin-right:0!important;grid-column:1/-1!important}" +
        "html.mufc-lbs .case-detail-layout *{min-width:0;max-width:100%;box-sizing:border-box}" +
        "html.mufc-lbs .case-detail-content [class*=grid]:not(.tracking-chip){grid-template-columns:repeat(2,minmax(0,1fr))!important}" +
        "html.mufc-lbs .case-activity-tabs{grid-template-columns:none!important;grid-auto-flow:column!important;grid-auto-columns:minmax(0,1fr)!important}" +
        "html.mufc-lbs .case-activity-tabs>[hidden],html.mufc-lbs .case-activity-tabs>:empty{display:none!important}" +
        "html.mufc-lbs body tr.case-summary-row:not([aria-expanded=true])>td:not(.mufc-tag){display:none!important}html.mufc-lbs body tr.case-summary-row:not([aria-expanded=true])>td.mufc-tag{border-bottom:0!important}" +
                "html.mufc-form body.aviation-page>header,html.mufc-form .mobile-aircraft-sky{display:none!important}" +
                "html.mufc-form body.aviation-page>main{padding-top:14px!important}" +
        "html.mufc-form main .mufc-primary{background:linear-gradient(180deg,#183d6a,#0b2546)!important;background-color:#0b2546!important;border:1.5px solid #6fc0ff!important;box-shadow:0 0 16px #3d9bff59,inset 0 1px 0 #ffffff1f!important;color:#fff!important}" +
        "html.mufc-form main .mufc-primary *{color:#fff!important}" +
        "html.mufc-lbs .activity-meta,html.mufc-lbs .activity-meta *,html.mufc-lbs .unresolved-history p,html.mufc-lbs .unresolved-history p *{white-space:normal!important;overflow:visible!important;text-overflow:clip!important;overflow-wrap:anywhere!important;max-width:100%!important}" +
        "html.mufc-briefing #etab-pax,html.mufc-briefing #etab-crew,html.mufc-briefing .briefing-info input[data-field=rushBags]{text-align:right!important;padding:0 12px 0 8px!important;box-sizing:border-box!important}" +
        "html.mufc-briefing .flight-information .flight-fields>label input:not(#briefing-flight):not(#etab-gate){text-align:right!important;padding:0 12px 0 8px!important;box-sizing:border-box!important}html.mufc-briefing div.briefing-card>span+strong{display:block!important;text-align:right!important;width:100%!important}" +
        "html.mufc-login,html.mufc-login body.login-orbit{background:#0b2233 url('data:image/webp;base64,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') center bottom/cover no-repeat fixed!important}html.mufc-login .brand:before{width:61%!important;height:16px!important;top:9px!important;left:40%!important;transform:none!important;background:url('data:image/webp;base64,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') center/contain no-repeat!important}" +
        "html.mufc-briefing .flight-information .flight-fields>label:has(#etab-gate){border:0!important;box-shadow:none!important;margin-left:-2px!important;padding-left:2px!important}html.mufc-briefing .flight-information .flight-fields:has(#etab-gate){grid-template-columns:minmax(0,1.27fr) minmax(0,1fr)!important}html.mufc-briefing .flight-information .flight-fields>label:has(#briefing-flight){padding-right:20px!important}html.mufc-briefing .flight-information .flight-fields>label:has(#etab-gate){position:relative!important;justify-content:flex-start!important;padding-left:20px!important;background:radial-gradient(170px 24px at 96% 104%,#3b9bffd9,#3b9bff00 72%),linear-gradient(90deg,#0f2a5a,#2560bd)!important}html.mufc-briefing .flight-information .flight-fields>label:has(#etab-gate):before{content:''!important;position:absolute!important;left:0!important;top:50%!important;width:1.5px!important;height:26px!important;margin-top:-13px!important;background:#ffffff73!important;border-radius:1px!important;display:block!important}html.mufc-briefing .flight-information .flight-fields>label:has(#briefing-flight){border:0!important;box-shadow:none!important}html.mufc-briefing .flight-information .flight-fields>label:has(#briefing-flight) input,html.mufc-briefing .flight-information .flight-fields>label:has(#etab-gate) input{border:0!important;box-shadow:none!important}"

    // LBS: section menu slides out from the left (swipe right or tap the edge tab).
    static let lbsScript = """
(function () {
  if (!/[/](?:cbs|lbs)(?:[.]html)?[/]?$/i.test(location.pathname)) return;
  var root = document.documentElement;
  var open = function (on) { root.classList.toggle('mufc-lbs-drawer', on); };
  function setup() {
    if (document.querySelector('.mufc-lbs-scrim')) return;
    var scrim = document.createElement('div'); scrim.className = 'mufc-lbs-scrim';
    scrim.addEventListener('click', function () { open(false); });
    var handle = document.createElement('button'); handle.type = 'button'; handle.className = 'mufc-lbs-handle';
    handle.setAttribute('aria-label', 'Open LBS menu'); handle.textContent = '›';
    handle.addEventListener('click', function () { open(true); });
    document.body.appendChild(scrim); document.body.appendChild(handle);
    document.addEventListener('click', function (e) { if (e.target.closest && e.target.closest('.page-tabs .page-tab')) setTimeout(function () { open(false); }, 120); }, true);
  }
  /* Swipe right from the left half opens the menu; swipe left closes it. */
  var sx = 0, sy = 0, track = false;
  document.addEventListener('touchstart', function (e) {
    var t = e.touches[0]; if (!t || e.touches.length > 1) return;
    var tgt = e.target;
    if (tgt.closest && tgt.closest('input,textarea,select,[contenteditable=true],canvas,.mufc-cal-scrim')) { track = false; return; }
    sx = t.clientX; sy = t.clientY;
    track = root.classList.contains('mufc-lbs-drawer') || sx < window.innerWidth / 2;
  }, { passive: true });
  document.addEventListener('touchend', function (e) {
    if (!track) return; track = false;
    var t = e.changedTouches[0]; if (!t) return;
    var dx = t.clientX - sx, dy = t.clientY - sy;
    if (Math.abs(dx) < 60 || Math.abs(dy) > Math.abs(dx) * 0.6) return;
    var drawerOpen = root.classList.contains('mufc-lbs-drawer');
    if (dx > 0 && !drawerOpen) {
      var el = document.elementFromPoint(sx, sy), n = el;
      while (n && n !== document.body) { if (n.scrollWidth > n.clientWidth + 4 && /(auto|scroll)/.test(getComputedStyle(n).overflowX)) return; n = n.parentElement; }
      open(true);
    } else if (dx < 0 && drawerOpen) open(false);
  }, { passive: true });
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', setup); else setup();
})();
"""

    // Tab bar out of the way of pop-ups; hide Schedule for people not on it.
    static let chromeScript = """
(function () {
  var post = function (msg) { try { window.webkit.messageHandlers.mufcChrome.postMessage(msg); } catch (e) {} };
  /* Tab bar steps aside while a pop-up is open, so its buttons are never covered. */
  var hidden = null;
  var popupOpen = function () {
    if (document.querySelector('.mufc-cal-scrim')) return true;
    var open = document.querySelectorAll('dialog[open]');
    for (var i = 0; i < open.length; i++) { if (open[i].offsetParent !== null || getComputedStyle(open[i]).display !== 'none') return true; }
    return false;
  };
  var check = function () { var h = popupOpen(); if (h !== hidden) { hidden = h; post({ hideTabs: h }); } };
  var start = function () {
    check();
    new MutationObserver(function () { clearTimeout(check.t); check.t = setTimeout(check, 30); })
      .observe(document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ['open', 'hidden', 'class'] });
    document.addEventListener('close', function () { setTimeout(check, 0); }, true);
  };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', start); else start();

  /* Is this person on the LAX / MU schedule? The schedule service answers 403 when not. */
  var asked = false;
  var ask = function (user) {
    if (asked || !user) return; asked = true;
    user.getIdToken().then(function (token) {
      var base = (window.MU_API_BASE || 'https://api.mufcapp.net').replace(/[/]$/, '');
      var headers = { Authorization: 'Bearer ' + token };
      try { var extra = window.workspaceHeaders && window.workspaceHeaders(); if (extra) for (var k in extra) headers[k] = extra[k]; } catch (e) {}
      return fetch(base + '/staff-schedule-api/revision', { cache: 'no-store', headers: headers });
    }).then(function (r) {
      if (r.ok) post({ schedule: true }); else if (r.status === 403) post({ schedule: false });
    }).catch(function () {});
  };
  var tries = 0;
  var wait = setInterval(function () {
    tries++;
    if (window.firebase && firebase.apps && firebase.apps.length && firebase.auth) {
      clearInterval(wait);
      firebase.auth().onAuthStateChanged(function (u) { if (u) ask(u); });
    } else if (tries > 60) clearInterval(wait);
  }, 500);
})();
"""

    // Schedule: Request Off date range + CTO question; light Call Off / Coming Late form.
    // Downloads (Sales Report, CSV exports) open the iPhone share sheet; Reissue Report on the
    // Report page; Briefing labels; Flights stays put when it fits on screen.
    static let round2Script = """
(function () {
  var last = '';
  function color() { return colorAt(2); }
  function colorAt(y) {
    var el = document.elementFromPoint(Math.round(window.innerWidth / 2), y);
    while (el && el.nodeType === 1) {
      var cs = getComputedStyle(el), m = cs.backgroundColor.match(/[0-9.]+/g);
      if (m && (m.length < 4 || Number(m[3]) > 0.6)) return [m[0], m[1], m[2]].map(Math.round).join(',');
      if (cs.backgroundImage && cs.backgroundImage !== 'none' && el === document.body) break;
      el = el.parentElement;
    }
    return '11,26,46';
  }
  function send() {
    if (!document.body) return;
    var c = color(); if (c === last) return; last = c;
    try { window.webkit.messageHandlers.mufcChrome.postMessage({ topColor: c, bottomColor: colorAt(window.innerHeight - 3) }); } catch (e) {}
  }
  var later = function () { clearTimeout(later.t); later.t = setTimeout(send, 250); };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', later); else later();
  window.addEventListener('load', later); window.addEventListener('pageshow', later); window.addEventListener('scroll', later, { passive: true });
  new MutationObserver(later).observe(document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ['class'] });
})();
(function () {
  var p = location.pathname;
  function ready(fn) { if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', fn); else fn(); }
  function share(name, mime, blob) {
    var reader = new FileReader();
    reader.onload = function () {
      var data = String(reader.result || '').split(',')[1] || '';
      try { window.webkit.messageHandlers.mufcShare.postMessage({ name: name, mime: mime, data: data }); } catch (e) {}
    };
    reader.readAsDataURL(blob);
  }
  window.__mufcShare = share;
  if (/^[/](?:reports?|baggage)(?:[.]html)?[/]?$/i.test(p)) document.documentElement.classList.add('mufc-svc');
  if (/^[/](?:240|contact-form|cbs-form|pir-form|rush-form|miss-flt)(?:[.]html)?[/]?$/i.test(p)) {
    document.documentElement.classList.add('mufc-form');
    var markButtons = function () {
      document.querySelectorAll('main button, main a.button, main input[type=submit]').forEach(function (b) {
        if (b.classList.contains('mufc-primary')) return;
        var cs = getComputedStyle(b), bg = cs.backgroundImage + ' ' + cs.backgroundColor;
        var m = cs.backgroundColor.match(/[0-9.]+/g);
        var strong = /gradient/.test(cs.backgroundImage) || (m && (m.length < 4 || Number(m[3]) > 0.8) && (Number(m[2]) - Number(m[0]) > 60));
        if (strong && b.offsetWidth > 60) b.classList.add('mufc-primary');
      });
    };
    var mark = function () { clearTimeout(mark.t); mark.t = setTimeout(markButtons, 120); };
    document.addEventListener('DOMContentLoaded', function () { markButtons(); new MutationObserver(mark).observe(document.body, { childList: true, subtree: true }); });
    window.addEventListener('load', markButtons);
  }
  if (/^[/](?:login|has-login)?(?:[.]html)?[/]?$/i.test(p)) document.documentElement.classList.add('mufc-login');

  if (/^[/]flights(?:[.]html)?[/]?$/i.test(p)) {
    var lock = function () {
      var fits = document.documentElement.scrollHeight <= window.innerHeight + 2;
      document.documentElement.classList.toggle('mufc-noscroll', fits);
    };
    ready(function () { lock(); setTimeout(lock, 400); setTimeout(lock, 1500); });
    window.addEventListener('resize', lock);
  }

  if (/^[/]briefing(?:[.]html)?[/]?$/i.test(p)) {
    var names = { 'Contact Information': 'Contact Info', 'On Duty / Supervisor / Lead': 'On Duty' };
    var rename = function () {
      document.querySelectorAll('.briefing-reference-rail [data-reference]').forEach(function (b) {
        var t = b.textContent.trim(); if (names[t]) b.textContent = names[t];
      });
      var lab = document.querySelector('label[for=briefing-duty-counterSupervisor]');
      if (lab) lab.childNodes.forEach(function (n) {
        if (n.nodeType === 3 && n.textContent.trim() === 'On Duty / Supervisor / Lead') n.textContent = 'On Duty';
      });
    };
    ready(rename);
    new MutationObserver(function () { clearTimeout(rename.t); rename.t = setTimeout(rename, 80); })
      .observe(document.documentElement, { childList: true, subtree: true });
  }

  if (/^[/]reports?(?:[.]html)?[/]?$/i.test(p)) {
    var blobs = {};
    var make = URL.createObjectURL.bind(URL);
    URL.createObjectURL = function (obj) { var u = make(obj); if (obj instanceof Blob) blobs[u] = obj; return u; };
    var click = HTMLAnchorElement.prototype.click;
    HTMLAnchorElement.prototype.click = function () {
      var b = blobs[this.href];
      if (this.hasAttribute('download') && b) { share(this.getAttribute('download') || 'report', b.type || 'application/octet-stream', b); return; }
      return click.call(this);
    };
    document.addEventListener('click', function (e) {
      var a = e.target.closest && e.target.closest('a[href*="/sales-report/download"]');
      if (!a) return;
      e.preventDefault(); e.stopPropagation();
      var label = a.textContent; a.textContent = 'Preparing…';
      (typeof authHeaders === 'function' ? authHeaders() : Promise.resolve({})).then(function (h) { return fetch(a.href, { headers: h }); }).then(function (r) {
        if (!r.ok) throw new Error('Download failed (' + r.status + ')');
        var cd = r.headers.get('content-disposition') || '', m = cd.match(/filename[*]?=(?:UTF-8'')?"?([^";]+)/i);
        var name = m ? decodeURIComponent(m[1]) : 'Sales Report.xlsx';
        return r.blob().then(function (b) { share(name, b.type || 'application/octet-stream', b); });
      }).catch(function (err) { alert(err.message || 'Download failed'); })
        .then(function () { a.textContent = label; });
    }, true);

    var active = false, rows = [];
    var esc = function (v) { return String(v == null ? '' : v).replace(/[&<>"]/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]; }); };
    var ticket = function (t) { t = String(t || ''); return t.length === 13 ? t.slice(0, 3) + '-' + t.slice(3) : t; };
    var setup = function () {
      var box = document.querySelector('.report-mode-actions'), form = document.getElementById('report-form');
      if (!box || !form || document.getElementById('mufc-reissue-mode')) return;
      var btn = document.createElement('button');
      btn.type = 'button'; btn.className = 'detail-action'; btn.id = 'mufc-reissue-mode'; btn.textContent = 'Reissue Report';
      box.appendChild(btn);
      var run = form.querySelector('.report-run');
      btn.addEventListener('click', function () {
        var range = document.getElementById('report-sales-details-mode'); if (range) range.click();
        active = true;
        box.querySelectorAll('.detail-action').forEach(function (b) { b.classList.toggle('is-active', b === btn); });
        if (run) run.textContent = 'Search';
        var out = document.getElementById('report-output');
        if (out) out.innerHTML = '<p class="panel-muted">Choose dates, then search Reissue Report.</p>';
      });
      box.addEventListener('click', function (e) { var b = e.target.closest('.detail-action'); if (b && b !== btn) active = false; }, true);
      form.addEventListener('submit', function (e) {
        if (!active) return;
        e.preventDefault(); e.stopImmediatePropagation();
        var from = (document.getElementById('report-from') || {}).value || '', to = (document.getElementById('report-to') || {}).value || from;
        var needle = ((document.getElementById('report-keyword') || {}).value || '').trim().toUpperCase();
        var out = document.getElementById('report-output'), dl = document.getElementById('report-download');
        if (out) out.innerHTML = '<p class="panel-muted">Loading Reissue Report…</p>';
        (typeof apiJson === 'function' ? apiJson : function (path) { return fetch('https://api.mufcapp.net' + path).then(function (res) { return res.json().then(function (d) { if (!res.ok) throw new Error(d.error || 'Reissue Report failed'); return d; }); }); })('/reissue-report?' + new URLSearchParams({ from: from, to: to }))
          .then(function (d) {
            rows = (d.rows || []).filter(function (r) { return !needle || JSON.stringify(r).toUpperCase().indexOf(needle) >= 0; });
            if (!out) return;
            out.innerHTML = rows.length ? '<div class="mufc-reissue-list">' + rows.map(function (r) {
              return '<article class="mufc-reissue-card"><header><strong>' + esc(r.passenger) + '</strong><span>' + esc(r.date) + '</span></header>' +
                '<dl><div><dt>Old ticket</dt><dd>' + esc(ticket(r.oldTicket)) + '</dd></div><div><dt>New ticket</dt><dd>' + esc(ticket(r.newTicket)) + '</dd></div>' +
                '<div><dt>Issued</dt><dd>' + esc(r.issuedAt || '—') + '</dd></div></dl>' +
                '<label class="mufc-reissue-remark">Remark<input type="text" maxlength="1000" placeholder="Add a remark" data-reissue-remark="' + esc(r.key) + '" data-saved-remark="' + esc(r.remark || '') + '" value="' + esc(r.remark || '') + '"></label></article>';
            }).join('') + '</div>' : '<p class="panel-muted">No reissue records for these dates.</p>';
            if (dl) {
              dl.disabled = !rows.length;
              dl._csv = ['Date,Passenger,Old Ticket,New Ticket,Locator,Issued,Remark'].concat(rows.map(function (r) {
                return [r.date, r.passenger, ticket(r.oldTicket), ticket(r.newTicket), r.locator, r.issuedAt, r.remark].map(function (v) { return '"' + String(v || '').replace(/"/g, '""') + '"'; }).join(',');
              })).join(String.fromCharCode(10));
              dl._fileName = 'reissue-report-' + from + (to !== from ? '_' + to : '') + '.csv';
            }
          })
          .catch(function (err) { if (out) out.innerHTML = '<p class="panel-muted">' + esc(err.message) + '</p>'; });
      }, true);
      var out0 = document.getElementById('report-output');
      if (out0 && !out0._mufcReissueRemark) {
        out0._mufcReissueRemark = true;
        var save = function (input) {
          clearTimeout(input._mufcTimer);
          var value = input.value, key = input.getAttribute('data-reissue-remark');
          input._mufcQueue = (input._mufcQueue || Promise.resolve()).catch(function () {}).then(function () {
            if (input.getAttribute('data-saved-remark') === value) { input.classList.remove('is-saving'); return; }
            if (typeof apiJson !== 'function') { input.classList.remove('is-saving'); input.classList.add('is-save-error'); input.title = 'Remark save failed'; return; }
            return apiJson('/reissue-report/remark', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ key: key, remark: value }) })
              .then(function () {
                input.setAttribute('data-saved-remark', value);
                rows.forEach(function (r) { if (r.key === key) r.remark = value; });
                if (input.value === value) { input.classList.remove('is-saving', 'is-save-error'); input.title = 'Saved'; }
              }, function (err) { input.classList.remove('is-saving'); input.classList.add('is-save-error'); input.title = (err && err.message) || 'Remark save failed'; });
          });
        };
        out0.addEventListener('input', function (e) {
          var input = e.target.closest && e.target.closest('[data-reissue-remark]'); if (!input) return;
          clearTimeout(input._mufcTimer); input.classList.remove('is-save-error'); input.classList.add('is-saving');
          input._mufcTimer = setTimeout(function () { save(input); }, 600);
        });
        out0.addEventListener('change', function (e) { var input = e.target.closest && e.target.closest('[data-reissue-remark]'); if (input) save(input); });
      }
    };
    ready(setup);
    new MutationObserver(function () { setup(); }).observe(document.documentElement, { childList: true, subtree: true });
  }
})();
"""

    static let briefingScript = """
(function () {
  if (!/[/]briefing(?:[.]html)?[/]?$/i.test(location.pathname)) return;
  var shortText = function (t) {
    t = (t || '').trim();
    if (/^all changes saved/i.test(t) || /^saved/i.test(t)) return ['Saved.', 'ok'];
    if (/^saving/i.test(t)) return ['Saving…', 'busy'];
    if (/^not saved|error|failed|could not/i.test(t)) return ['Not saved', 'error'];
    if (/cleared/i.test(t)) return ['Cleared', 'ok'];
    return [t.length > 12 ? t.slice(0, 11) + '…' : t, 'info'];
  };
  function paint(st) {
    var s = shortText(st.textContent);
    if (st.getAttribute('data-short') !== s[0]) st.setAttribute('data-short', s[0]);
    if (st.getAttribute('data-state') !== s[1]) st.setAttribute('data-state', s[1]);
  }
  function arrange() {
    var actions = document.querySelector('.briefing-actions'), st = document.getElementById('briefing-status');
    if (actions && st && st.parentElement !== actions) {
      actions.appendChild(st);
      new MutationObserver(function () { paint(st); }).observe(st, { childList: true, characterData: true, subtree: true });
    }
    if (st) paint(st);
    var rail = document.querySelector('.briefing-reference-rail'), bar = document.querySelector('.briefing-datebar');
    if (rail && bar && !rail.classList.contains('mufc-ref-row')) { rail.classList.add('mufc-ref-row'); bar.after(rail); }
  }
  var go = function () { arrange(); };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', go); else go();
  new MutationObserver(function () { clearTimeout(go.t); go.t = setTimeout(go, 60); }).observe(document.documentElement, { childList: true, subtree: true });
})();
"""

    static let scheduleScript = """
(function () {
  if (!/[/]schedule(?:[.]html)?[/]?$/i.test(location.pathname)) return;
  document.documentElement.classList.add('mufc-schedule');
  var MONTHS = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
  var pad = function (n) { return (n < 10 ? '0' : '') + n; };
  var ymd = function (d) { return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()); };
  var parse = function (s) { var m = /^([0-9]{4})-([0-9]{2})-([0-9]{2})$/.exec(s || ''); return m ? new Date(+m[1], +m[2] - 1, +m[3]) : null; };
  var nice = function (d) { return d ? MONTHS[d.getMonth()] + ' ' + d.getDate() + ', ' + d.getFullYear() : ''; };
  var icon = '<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><rect x="3.5" y="5" width="17" height="15" rx="2.5"/><path d="M3.5 10h17M8 3v4M16 3v4"/></svg>';
  var fire = function (el) { el.dispatchEvent(new Event('input', { bubbles: true })); el.dispatchEvent(new Event('change', { bubbles: true })); };

  /* ---------- Request Off: one date range field + "Use CTO?" ---------- */
  var cto = null;
  function els(dialog) {
    var f = dialog.querySelector('form');
    return f && { form: f, mode: f.elements.mode, date: f.elements.date, end: f.elements.endDate, days: dialog.querySelector('#off-day-choices'), help: dialog.querySelector('.request-help') };
  }
  function applyCto(dialog) {
    var e = els(dialog); if (!e || !e.days || cto === null) return;
    e.days.querySelectorAll('select[data-date]').forEach(function (s) { var v = cto ? 'VAC' : 'X'; if (s.value !== v) { s.value = v; s.dispatchEvent(new Event('change', { bubbles: true })); } });
  }
  function paintRange(dialog) {
    var e = els(dialog), b = dialog.querySelector('.mufc-off-range .mufc-range-button span'); if (!e || !b) return;
    var a = parse(e.date.value), z = e.mode.value === 'range' ? parse(e.end.value) : a;
    b.textContent = a ? (z && ymd(z) !== ymd(a) ? nice(a) + ' – ' + nice(z) : nice(a)) : 'Select dates';
    dialog.querySelectorAll('.mufc-cto button').forEach(function (btn) { btn.classList.toggle('is-on', cto !== null && String(cto) === btn.dataset.cto); });
  }
  function setupOff(dialog) {
    var e = els(dialog); if (!e || !e.mode || !e.date || !e.end) return;
    if (!dialog.querySelector('.mufc-off-range')) {
      var range = document.createElement('div');
      range.className = 'mufc-range mufc-off-range';
      range.innerHTML = '<span class="mufc-range-label">Dates</span><button type="button" class="mufc-range-button"><span></span>' + icon + '</button>';
      e.mode.closest('label').before(range);
      range.querySelector('button').addEventListener('click', function () { openCal(dialog); });
      var q = document.createElement('div');
      q.className = 'mufc-cto';
      q.innerHTML = '<span class="mufc-range-label">Use CTO?</span><div><button type="button" data-cto="true">Use CTO</button><button type="button" data-cto="false">No CTO</button></div>';
      e.days.after(q);
      q.addEventListener('click', function (ev) {
        var btn = ev.target.closest('button[data-cto]'); if (!btn) return;
        cto = btn.dataset.cto === 'true'; applyCto(dialog); paintRange(dialog);
        var alert = dialog.querySelector('[role=alert]'); if (alert && /CTO|X or Vacation/.test(alert.textContent)) alert.textContent = '';
      });
      [e.mode.closest('label'), e.date.closest('label'), e.end.closest('label'), e.days, e.help].forEach(function (el) { if (el) el.classList.add('mufc-off-hidden'); });
      new MutationObserver(function () { applyCto(dialog); }).observe(e.days, { childList: true, subtree: true });
      dialog.addEventListener('close', function () { cto = null; });
    }
    paintRange(dialog);
  }
  document.addEventListener('submit', function (ev) {
    var dialog = ev.target.closest && ev.target.closest('#quick-request-off-dialog'); if (!dialog) return;
    if (cto === null) {
      ev.preventDefault(); ev.stopImmediatePropagation();
      var alert = dialog.querySelector('[role=alert]'); if (alert) alert.textContent = 'Choose whether to use CTO.';
      return;
    }
    applyCto(dialog);
  }, true);

  var cal = null;
  function openCal(dialog) {
    var e = els(dialog), min = e.date.min || '';
    var a = parse(e.date.value) || new Date(), b = e.mode.value === 'range' ? (parse(e.end.value) || a) : a;
    cal = { start: a, end: b, view: new Date(a.getFullYear(), a.getMonth(), 1), min: min };
    var sheet = document.createElement('div');
    sheet.className = 'mufc-cal-scrim';
    sheet.innerHTML = '<div class="mufc-cal" role="dialog" aria-label="Choose dates"><div class="mufc-cal-head"><button type="button" data-nav="-1" aria-label="Previous month">‹</button><strong></strong><button type="button" data-nav="1" aria-label="Next month">›</button></div><div class="mufc-cal-grid"></div><div class="mufc-cal-foot"><span class="mufc-cal-hint">Tap the first day, then the last day</span><button type="button" class="mufc-cal-cancel">Cancel</button><button type="button" class="mufc-cal-ok">Confirm</button></div></div>';
    /* Inside the open <dialog> so it shows above it (top layer). */
    dialog.appendChild(sheet);
    sheet.addEventListener('click', function (ev) {
      ev.stopPropagation();
      var el = ev.target.closest('button');
      if (ev.target === sheet || (el && el.classList.contains('mufc-cal-cancel'))) { sheet.remove(); return; }
      if (!el) return;
      if (el.dataset.nav) { cal.view = new Date(cal.view.getFullYear(), cal.view.getMonth() + (+el.dataset.nav), 1); draw(sheet); return; }
      if (el.dataset.day) {
        var d = parse(el.dataset.day);
        if (cal.picking) { if (d < cal.start) { cal.end = cal.start; cal.start = d; } else cal.end = d; cal.picking = false; }
        else { cal.start = d; cal.end = d; cal.picking = true; }
        draw(sheet); return;
      }
      if (el.classList.contains('mufc-cal-ok')) {
        var s = ymd(cal.start), z = ymd(cal.end || cal.start);
        e.mode.value = s === z ? 'single' : 'range'; fire(e.mode);
        e.date.value = s; fire(e.date);
        if (s !== z) { e.end.value = z; fire(e.end); }
        sheet.remove(); applyCto(dialog); paintRange(dialog);
      }
    });
    draw(sheet);
  }
  function draw(sheet) {
    var v = cal.view, y = v.getFullYear(), m = v.getMonth();
    sheet.querySelector('.mufc-cal-head strong').textContent = y + ' / ' + MONTHS[m];
    var lead = (new Date(y, m, 1).getDay() + 6) % 7, days = new Date(y, m + 1, 0).getDate();
    var today = ymd(new Date()), s = ymd(cal.start), e = ymd(cal.end || cal.start);
    var html = ['Mon','Tue','Wed','Thu','Fri','Sat','Sun'].map(function (d) { return '<span class="mufc-cal-dow">' + d + '</span>'; }).join('');
    for (var i = 0; i < lead; i++) html += '<span></span>';
    for (var d = 1; d <= days; d++) {
      var key = y + '-' + pad(m + 1) + '-' + pad(d), cls = 'mufc-cal-day', off = cal.min && key < cal.min;
      if (key > s && key < e) cls += ' in-range';
      if (key === s) cls += ' is-start';
      if (key === e) cls += ' is-end';
      if (key === today) cls += ' is-today';
      html += '<button type="button" class="' + cls + '" data-day="' + key + '"' + (off ? ' disabled' : '') + '><b>' + d + '</b></button>';
    }
    sheet.querySelector('.mufc-cal-grid').innerHTML = html;
  }

  /* ---------- Call Off / Coming Late: light fields inside the embedded form ---------- */
  var LIGHT = '.employee-picker,.date-picker,.reason-box,.arrival-card,.summary{background:#ffffff!important;background-image:none!important;border:1px solid #d9e3f0!important;box-shadow:0 2px 10px #1d3c6a12!important;color:#16243a!important}' +
    '.arrival-card .arrival-value{background:#f4f7fc!important;background-image:none!important;border:1px solid #d9e3f0!important;box-shadow:none!important}.arrival-card #time-display{color:#14233d!important}.arrival-card #time-display small{color:#5b6e8c!important}' +
    '.employee-picker *,.date-picker input,.reason-box textarea,.arrival-card *,.summary *{color:#16243a!important;-webkit-text-fill-color:#16243a!important}' +
    '.employee-kicker{color:#5b6e8c!important;-webkit-text-fill-color:#5b6e8c!important}' +
    '.reason-box textarea::placeholder,.summary textarea::placeholder{color:#8a97ab!important;-webkit-text-fill-color:#8a97ab!important}' +
    '.date-icon,.reason-icon,.employee-picker>svg{background:#eef4fd!important;color:#2563c9!important}' +
    '.date-picker input,.reason-box textarea{background:transparent!important}' +
    '[data-page-permissions],.page-permissions-button{display:none!important}';
  function lighten(frame) {
    try {
      var doc = frame.contentDocument; if (!doc || !doc.head || doc.getElementById('mufc-light')) return;
      var st = doc.createElement('style'); st.id = 'mufc-light'; st.textContent = LIGHT; doc.head.appendChild(st);
    } catch (e) {}
  }
  function scan() {
    var off = document.getElementById('quick-request-off-dialog'); if (off) setupOff(off);
    document.querySelectorAll('iframe[src*="attendance-request"]').forEach(function (f) {
      lighten(f);
      if (!f.dataset.mufcLight) { f.dataset.mufcLight = '1'; f.addEventListener('load', function () { lighten(f); }); }
    });
  }
  var go = function () { scan(); };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', go); else go();
  new MutationObserver(function () { clearTimeout(go.t); go.t = setTimeout(go, 40); }).observe(document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ['open', 'src'] });
})();
"""

    // LBS (case cards) and Report (layout + date range picker) in the app only.
    static let pagesScript = """
(function () {
  var p = location.pathname.toLowerCase();
  if (/\\/reports?(\\.html)?\\/?$/.test(p)) { document.documentElement.classList.add('mufc-report'); return; }
  if (!/\\/(?:cbs|lbs)(\\.html)?\\/?$/.test(p)) return;
  document.documentElement.classList.add('mufc-lbs');
  var label = function (root) {
    (root || document).querySelectorAll('table.cbs-sheet').forEach(function (table) {
      var heads = Array.prototype.map.call(table.querySelectorAll('thead th'), function (th) { return th.textContent.trim(); });
      table.querySelectorAll('tr.case-summary-row').forEach(function (tr) {
        Array.prototype.forEach.call(tr.children, function (td, i) {
          var name = heads[i] || '';
          if (td.getAttribute('data-label') !== name) td.setAttribute('data-label', name);
          td.classList.toggle('mufc-tag', /^bag tag$/i.test(name));
        });
        /* The case type (AHL / DPR / OHL) shows on the card, beside the bag tags. */
        var typeAt = heads.findIndex(function (h) { return /^case type/i.test(h) || /^类型$/.test(h); });
        var tag = tr.querySelector('td.mufc-tag'), typeCell = typeAt >= 0 ? tr.children[typeAt] : null;
        var type = typeCell ? typeCell.textContent.trim() : '';
        if (type === '-') type = '';
        if (tag && (tag.getAttribute('data-mufc-type') || '') !== type) {
          if (type) tag.setAttribute('data-mufc-type', type); else tag.removeAttribute('data-mufc-type');
        }
      });
    });
  };
  var run = function () { label(); };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', run); else run();
  new MutationObserver(function () { clearTimeout(run.t); run.t = setTimeout(run, 30); }).observe(document.documentElement, { childList: true, subtree: true });
})();
(function () {
  if (!/\\/report(s)?(\\.html)?\\/?$/i.test(location.pathname)) return;
  var MONTHS = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
  var pad = function (n) { return (n < 10 ? '0' : '') + n; };
  var ymd = function (d) { return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()); };
  var parse = function (s) { var m = /^(\\d{4})-(\\d{2})-(\\d{2})$/.exec(s || ''); return m ? new Date(+m[1], +m[2] - 1, +m[3]) : null; };
  var nice = function (d) { return d ? MONTHS[d.getMonth()] + ' ' + d.getDate() + ', ' + d.getFullYear() : ''; };
  var icon = '<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><rect x="3.5" y="5" width="17" height="15" rx="2.5"/><path d="M3.5 10h17M8 3v4M16 3v4"/></svg>';
  var fromIn = function () { return document.getElementById('report-from'); };
  var toIn = function () { return document.getElementById('report-to'); };
  function setValue(input, value) {
    if (!input || input.value === value) return;
    input.value = value;
    input.dispatchEvent(new Event('input', { bubbles: true }));
    input.dispatchEvent(new Event('change', { bubbles: true }));
  }
  function paint() {
    var btn = document.querySelector('.mufc-range-button span');
    if (!btn) return;
    var a = parse((fromIn() || {}).value), b = parse((toIn() || {}).value);
    btn.textContent = a ? (b && ymd(b) !== ymd(a) ? nice(a) + ' – ' + nice(b) : nice(a)) : 'Select dates';
  }
  function ensure() {
    var f = fromIn(), t = toIn();
    if (!f || !t) return;
    var field = f.closest('label');
    if (!field) return;
    var range = document.querySelector('.mufc-range');
    if (!range || range.nextElementSibling !== field) {
      if (range) range.remove();
      range = document.createElement('div');
      range.className = 'mufc-range';
      range.innerHTML = '<span class="mufc-range-label">Date range</span><button type="button" class="mufc-range-button"><span></span>' + icon + '</button>';
      field.parentNode.insertBefore(range, field);
      range.querySelector('button').addEventListener('click', open);
    }
    field.classList.add('mufc-range-hidden');
    var tf = t.closest('label'); if (tf) tf.classList.add('mufc-range-hidden');
    paint();
  }
  var state = null;
  function open() {
    var a = parse(fromIn().value) || new Date(), b = parse(toIn().value) || a;
    state = { start: a, end: b, view: new Date(b.getFullYear(), b.getMonth(), 1) };
    var sheet = document.createElement('div');
    sheet.className = 'mufc-cal-scrim';
    sheet.innerHTML = '<div class="mufc-cal" role="dialog" aria-label="Choose dates"><div class="mufc-cal-head"><button type="button" data-nav="-1" aria-label="Previous month">‹</button><strong></strong><button type="button" data-nav="1" aria-label="Next month">›</button></div><div class="mufc-cal-grid"></div><div class="mufc-cal-quick"><button type="button" data-quick="today">Today</button><button type="button" data-quick="7">Last 7 days</button><button type="button" data-quick="month">This month</button></div><div class="mufc-cal-foot"><button type="button" class="mufc-cal-cancel">Cancel</button><button type="button" class="mufc-cal-ok">Confirm</button></div></div>';
    document.body.appendChild(sheet);
    sheet.addEventListener('click', function (e) {
      var el = e.target.closest('button');
      if (e.target === sheet || (el && el.classList.contains('mufc-cal-cancel'))) { sheet.remove(); return; }
      if (!el) return;
      if (el.dataset.nav) { state.view = new Date(state.view.getFullYear(), state.view.getMonth() + (+el.dataset.nav), 1); draw(sheet); return; }
      if (el.dataset.day) {
        var d = parse(el.dataset.day);
        if (state.picking) { if (d < state.start) { state.end = state.start; state.start = d; } else state.end = d; state.picking = false; }
        else { state.start = d; state.end = d; state.picking = true; }
        draw(sheet); return;
      }
      if (el.dataset.quick) {
        var now = new Date(); now = new Date(now.getFullYear(), now.getMonth(), now.getDate());
        if (el.dataset.quick === 'today') { state.start = now; state.end = now; }
        else if (el.dataset.quick === '7') { state.start = new Date(now.getFullYear(), now.getMonth(), now.getDate() - 6); state.end = now; }
        else { state.start = new Date(now.getFullYear(), now.getMonth(), 1); state.end = now; }
        state.picking = false; state.view = new Date(state.end.getFullYear(), state.end.getMonth(), 1); draw(sheet); return;
      }
      if (el.classList.contains('mufc-cal-ok')) {
        setValue(fromIn(), ymd(state.start)); setValue(toIn(), ymd(state.end || state.start));
        sheet.remove(); paint();
      }
    });
    draw(sheet);
  }
  function draw(sheet) {
    var v = state.view, y = v.getFullYear(), m = v.getMonth();
    sheet.querySelector('.mufc-cal-head strong').textContent = y + ' / ' + MONTHS[m];
    var lead = (new Date(y, m, 1).getDay() + 6) % 7, days = new Date(y, m + 1, 0).getDate();
    var today = ymd(new Date()), s = ymd(state.start), e = ymd(state.end || state.start);
    var html = ['Mon','Tue','Wed','Thu','Fri','Sat','Sun'].map(function (d) { return '<span class="mufc-cal-dow">' + d + '</span>'; }).join('');
    for (var i = 0; i < lead; i++) html += '<span></span>';
    for (var d = 1; d <= days; d++) {
      var key = y + '-' + pad(m + 1) + '-' + pad(d), cls = 'mufc-cal-day';
      if (key > s && key < e) cls += ' in-range';
      if (key === s) cls += ' is-start';
      if (key === e) cls += ' is-end';
      if (key === today) cls += ' is-today';
      html += '<button type="button" class="' + cls + '" data-day="' + key + '"><b>' + d + '</b></button>';
    }
    sheet.querySelector('.mufc-cal-grid').innerHTML = html;
  }
  var go = function () { ensure(); };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', go); else go();
  new MutationObserver(function () { clearTimeout(go.t); go.t = setTimeout(go, 40); }).observe(document.documentElement, { childList: true, subtree: true });
  document.addEventListener('change', function (e) { if (e.target === fromIn() || e.target === toIn()) paint(); }, true);
})();
"""

    static let script = """
    (function () {
      var style = document.createElement('style');
      style.id = 'mufc-app-style';
      style.textContent = \(String(reflecting: css));
      (document.head || document.documentElement).appendChild(style);
      var path = location.pathname.toLowerCase();
      (function () {
        var content = 'width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover';
        var fix = function () {
          var meta = document.querySelector('meta[name="viewport"]');
          if (!meta && document.head) { meta = document.createElement('meta'); meta.name = 'viewport'; document.head.appendChild(meta); }
          if (meta && meta.content !== content) meta.content = content;
        };
        fix();
        document.addEventListener('DOMContentLoaded', fix);
        document.addEventListener('gesturestart', function (e) { e.preventDefault(); }, { passive: false });
        // After editing a box, put the page back: no leftover sideways shift.
        document.addEventListener('focusout', function () {
          setTimeout(function () {
            var el = document.activeElement;
            if (el && (/^(INPUT|TEXTAREA|SELECT)$/.test(el.tagName) || el.isContentEditable)) return;
            if (window.scrollX) window.scrollTo(0, window.scrollY);
            var s = document.scrollingElement; if (s && s.scrollLeft) s.scrollLeft = 0;
          }, 60);
        });
      })();
      // Flights page: the app's own service tiles, two rows of three.
      if (/^\\/flights(\\.html)?\\/?$/.test(path)) {
        document.documentElement.classList.add('mufc-flights');
        var tiles = "<a href=\\"/baggage.html\\"><span><svg viewBox=\\"0 0 24 24\\" aria-hidden=\\"true\\"><rect x=\\"5\\" y=\\"7\\" width=\\"14\\" height=\\"13\\" rx=\\"2\\"/><path d=\\"M9 7V3h6v4M9 10v7M15 10v7M8 20v2M16 20v2\\"/></svg></span><b>BAGGAGE</b></a><a href=\\"/report.html\\"><span><svg viewBox=\\"0 0 24 24\\" aria-hidden=\\"true\\"><path d=\\"M6 3h9l4 4v14H6zM15 3v5h4\\"/><path d=\\"M9 17v-3M12 17v-6M15 17v-4\\"/></svg></span><b>REPORT</b></a><a href=\\"/briefing.html\\"><span><svg viewBox=\\"0 0 24 24\\" aria-hidden=\\"true\\"><path d=\\"M7 3h7l4 4v14H7z\\"/><path d=\\"M14 3v4h4M10 12h5M10 16h5\\"/></svg></span><b>BRIEFING</b></a><a href=\\"/240.html\\"><span><svg viewBox=\\"0 0 24 24\\" aria-hidden=\\"true\\"><circle cx=\\"12\\" cy=\\"6\\" r=\\"3\\"/><circle cx=\\"4\\" cy=\\"8\\" r=\\"2\\"/><circle cx=\\"20\\" cy=\\"8\\" r=\\"2\\"/><path d=\\"M7 21v-5a5 5 0 0 1 10 0v5M1 21v-5a3 3 0 0 1 4-3M23 21v-5a3 3 0 0 0-4-3M11 15v6M13 15v6\\"/></svg></span><b>240</b></a><a href=\\"/cbs-form.html\\"><span><svg viewBox=\\"0 0 24 24\\" aria-hidden=\\"true\\"><path d=\\"M6 3h9l4 4v14H6zM15 3v5h4M9 12h7M9 16h7\\"/></svg></span><b>CBS FORM</b></a><a href=\\"/contact-form.html\\"><span><svg viewBox=\\"0 0 24 24\\" aria-hidden=\\"true\\"><path d=\\"m3 12 7-2V4l2-2 2 2v6l7 2v2l-7-1v5l2 2H8l2-2v-5l-7 1zM3 3l18 18\\"/></svg></span><b>MISS FLT</b></a>";
        var fill = function () {
          var nav = document.querySelector('nav.flight-services');
          if (nav && nav.getAttribute('data-mufc-tiles') !== '1') { nav.setAttribute('data-mufc-tiles', '1'); nav.innerHTML = tiles; }
        };
        new MutationObserver(fill).observe(document.documentElement, { childList: true, subtree: true });
      }
      // Briefing: an arrow on the left edge opens Today's Team; people are dragged from it (and
      // between assignments) with a long press, reusing the page's own drag and drop.
      var briefing = /^\\/briefing(\\.html)?\\/?$/.test(path);
      if (briefing) document.documentElement.classList.add('mufc-briefing');
      var roster = function () {
        var el = document.querySelector('.briefing-roster');
        if (el && !el.classList.contains('mufc-roster')) {
          el.classList.add('mufc-roster');
          document.body.appendChild(el);
          var scrim = document.createElement('div');
          scrim.className = 'mufc-roster-scrim';
          scrim.addEventListener('click', function () { document.documentElement.classList.remove('mufc-roster-open'); });
          document.body.appendChild(scrim);
        }
        return el;
      };
      var toggle = null;
      var rosterOpen = function (open) {
        var el = roster();
        if (open && !el) return false;
        document.documentElement.classList.toggle('mufc-roster-open', open);
        if (toggle) {
          toggle.textContent = open ? '\\u2039' : '\\u203a';
          toggle.setAttribute('aria-expanded', String(open));
          toggle.style.left = open && el ? Math.round(el.getBoundingClientRect().width) + 'px' : '0';
        }
        return true;
      };
      if (briefing) (function addToggle() {
        if (!document.body || !document.querySelector('.briefing-roster')) { setTimeout(addToggle, 300); return; }
        toggle = document.createElement('button');
        toggle.type = 'button';
        toggle.className = 'mufc-roster-toggle';
        toggle.setAttribute('aria-label', "Today's Team");
        toggle.textContent = '\\u203a';
        toggle.addEventListener('click', function () {
          rosterOpen(!document.documentElement.classList.contains('mufc-roster-open'));
        });
        document.body.appendChild(toggle);
      })();
      if (briefing) (function () {
        var hold = 0, drag = null, ghost = null, dt = null, over = null, sx = 0, sy = 0;
        function target(x, y) {
          var el = document.elementFromPoint(x, y);
          for (var n = el; n && n.nodeType === 1; n = n.parentElement) if (n.ondrop) return n;
          return null;
        }
        function fire(el, type, x, y) {
          var ev;
          try { ev = new DragEvent(type, { bubbles: true, cancelable: true, clientX: x, clientY: y, dataTransfer: dt }); }
          catch (e) { return; }
          el.dispatchEvent(ev);
        }
        function end() { clearTimeout(hold); hold = 0; if (ghost) ghost.remove(); ghost = null; if (over) over.classList.remove('drag-over'); over = null; drag = null; }
        document.addEventListener('touchstart', function (e) {
          var el = e.target && e.target.closest && e.target.closest('[draggable="true"]');
          if (!el || e.touches.length !== 1 || typeof DataTransfer === 'undefined') return;
          sx = e.touches[0].clientX; sy = e.touches[0].clientY;
          hold = setTimeout(function () {
            hold = 0; dt = new DataTransfer(); drag = el;
            fire(el, 'dragstart', sx, sy);
            ghost = document.createElement('div'); ghost.className = 'mufc-drag-ghost';
            ghost.textContent = (el.textContent || '').replace(/[×✕]/g, '').trim();
            ghost.style.left = sx + 'px'; ghost.style.top = sy + 'px'; document.body.appendChild(ghost);
            if (navigator.vibrate) navigator.vibrate(10);
          }, 280);
        }, { passive: true });
        document.addEventListener('touchmove', function (e) {
          var t = e.touches[0];
          if (hold && (Math.abs(t.clientX - sx) > 8 || Math.abs(t.clientY - sy) > 8)) { clearTimeout(hold); hold = 0; }
          if (!drag) return;
          e.preventDefault();
          ghost.style.left = t.clientX + 'px'; ghost.style.top = t.clientY + 'px';
          var next = target(t.clientX, t.clientY);
          if (next !== over) { if (over) { over.classList.remove('drag-over'); fire(over, 'dragleave', t.clientX, t.clientY); } over = next; }
          if (over) fire(over, 'dragover', t.clientX, t.clientY);
        }, { passive: false });
        document.addEventListener('touchend', function (e) {
          if (!drag) { clearTimeout(hold); hold = 0; return; }
          var t = e.changedTouches[0], drop = target(t.clientX, t.clientY);
          if (drop) fire(drop, 'drop', t.clientX, t.clientY);
          fire(drag, 'dragend', t.clientX, t.clientY);
          end();
        });
        document.addEventListener('touchcancel', end);
      })();
      // Swipe right on the left half: open the side menu (or go back where there is none).
      // Swipe left while the menu is open: close it.
      // Not on LBS: its own script opens its section menu, and going back there left LBS
      // for the previously opened tab (Briefing or Schedule).
      if (!/^\\/(?:cbs|lbs)(\\.html)?\\/?$/.test(path)) (function () {
        var x0 = 0, y0 = 0, edge = false, active = false;
        function blocked(node) {
          for (var n = node; n && n.nodeType === 1; n = n.parentElement) {
            if (/^(INPUT|TEXTAREA|SELECT|CANVAS)$/.test(n.tagName) || n.isContentEditable) return true;
            if (n.scrollWidth > n.clientWidth + 2 && n.scrollLeft > 0) {
              var o = getComputedStyle(n).overflowX;
              if (o === 'auto' || o === 'scroll') return true;
            }
          }
          return false;
        }
        document.addEventListener('touchstart', function (e) {
          if (e.touches.length !== 1) { active = false; return; }
          x0 = e.touches[0].clientX; y0 = e.touches[0].clientY;
          // Anywhere on the left half, except where the finger is scrolling sideways,
          // drawing a signature or editing text.
          edge = x0 < innerWidth * 0.5 && !blocked(e.target) && !(e.target.closest && e.target.closest('[draggable="true"]'));
          active = edge || document.body.classList.contains('sidebar-open');
        }, { passive: true });
        document.addEventListener('touchend', function (e) {
          if (!active) return; active = false;
          var t = e.changedTouches[0], dx = t.clientX - x0, dy = t.clientY - y0;
          if (Math.abs(dy) > 60 || Math.abs(dx) < 70 || Math.abs(dx) < Math.abs(dy) * 2) return;
          var menu = document.querySelector('.menu-toggle'), open = document.body.classList.contains('sidebar-open');
          if (dx > 0 && edge && !open) { if (menu) menu.click(); else if (history.length > 1) history.back(); }
          else if (dx < 0 && open) { var scrim = document.querySelector('.sidebar-scrim'); if (scrim) scrim.click(); else if (menu) menu.click(); }
        }, { passive: true });
      })();
      // Read & Sign opens on "To sign"; the "All memos" filter is not shown in the app.
      if (/^\\/read-sign(\\.html)?\\/?$/.test(path)) {
        document.documentElement.classList.add('mufc-rs');
        var q = new URLSearchParams(location.search);
        if (!q.get('memo') && q.get('view') !== 'history') {
          var done = false;
          var pick = function () {
            var content = document.getElementById('rs-content'), b = document.querySelector('[data-filter="pending"]');
            if (done || !content || content.hidden || !b) return;
            done = true; b.click();
          };
          new MutationObserver(pick).observe(document.documentElement, { subtree: true, attributes: true, attributeFilter: ['hidden'] });
        }
      }
    })();
    """
}


/// Messages from the pages: { hideTabs: Bool } while a pop-up is open, { schedule: Bool } once
/// the schedule service has answered whether this person is on the LAX / MU schedule.
final class PageChromeHandler: NSObject, WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, AppScope.isSite(message.frameInfo.request.url ?? message.webView?.url),
              let body = message.body as? [String: Any] else { return }
        Task { @MainActor in
            if let hide = body["hideTabs"] as? Bool { WebNavigator.shared.setPageHidesTabs(hide) }
            if let onSchedule = body["schedule"] as? Bool { WebNavigator.shared.setShowsSchedule(onSchedule) }
            if let top = body["topColor"] as? String { WebNavigator.shared.setTopColor(top) }
            if let bottom = body["bottomColor"] as? String { WebNavigator.shared.setBottomColor(bottom) }
        }
    }
}


/// Saves a file the page produced (Sales Report, CSV) through the iPhone share sheet.
final class FileShareHandler: NSObject, WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, AppScope.isSite(message.frameInfo.request.url ?? message.webView?.url),
              let body = message.body as? [String: Any],
              let encoded = body["data"] as? String,
              let data = Data(base64Encoded: encoded) else { return }
        let rawName = (body["name"] as? String) ?? "report"
        let name = rawName.components(separatedBy: CharacterSet(charactersIn: "/:")).joined(separator: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name.isEmpty ? "report" : name)
        do { try data.write(to: url, options: .atomic) } catch { return }
        Task { @MainActor in
            guard let webView = message.webView else { return }
            var top = webView.window?.rootViewController
            while let next = top?.presentedViewController { top = next }
            let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            sheet.popoverPresentationController?.sourceView = webView
            sheet.popoverPresentationController?.sourceRect = CGRect(x: webView.bounds.midX, y: webView.bounds.midY, width: 1, height: 1)
            top?.present(sheet, animated: true)
        }
    }
}
