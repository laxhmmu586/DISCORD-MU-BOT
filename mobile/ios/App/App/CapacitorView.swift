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

    /// Pages that stay web/desktop only: the flight preparation dashboard
    /// (/index.html, Operations Overview), the desktop-only Notes and DA pages,
    /// and Checklist.
    static let excludedPaths = try! NSRegularExpression(
        pattern: "^/(?:public/)*(?:index|notes|da|da-report|has-checklist)(?:\\.html)?/?$",
        options: [.caseInsensitive]
    )

    /// Where the app goes instead of an excluded page.
    static let homeURL = URL(string: site + "/flights.html")!

    static func isSite(_ url: URL?) -> Bool {
        guard let host = url?.host?.lowercased() else { return false }
        return host == "www.mufcapp.net" || host == "mufcapp.net"
    }

    static func isExcluded(_ url: URL?) -> Bool {
        guard let url = url, isSite(url) else { return false }
        let path = url.path.isEmpty ? "/" : url.path
        return excludedPaths.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)) != nil
    }

    /// Hides links to excluded pages before the page is drawn.
    static let hideLinksScript = """
    (function () {
      var css = 'a[href$="/index.html"],a[href="index.html"],a[href*="index.html#"],a[href*="index.html?"],' +
                'a[href^="/notes"],a[href^="/da-report"],a[href*="has-checklist"],a.flight-pbb-link,a[href*="has-pbb"],nav a[href="/home"],nav a[href^="/home?"],header a[href="/home"]{display:none!important}';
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
        controller?.addUserScript(WKUserScript(source: NativePush.script,
                                               injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller?.addUserScript(WKUserScript(source: MUFCDevicePlugin.fetchShim,
                                               injectionTime: .atDocumentStart, forMainFrameOnly: true))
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
        if mainFrame, let url = url, let page = LocalPages.page(for: url), let html = LocalPages.html(for: page) {
            showing = url
            DispatchQueue.main.async { [weak self] in
                self?.bridge?.webView?.loadHTMLString(html, baseURL: url)
            }
            return true
        }
        guard AppScope.isExcluded(url) else { return nil }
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
    /// inside apps), adds the Face ID button and remembers the attempt.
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
        var busy = false;
        function signIn() {
          if (busy) return;
          busy = true;
          call('unlock').then(function (result) {
            busy = false;
            if (!result || !result.email) return;
            email.value = result.email;
            password.value = result.password;
            email.dispatchEvent(new Event('input', { bubbles: true }));
            password.dispatchEvent(new Event('input', { bubbles: true }));
            if (form.requestSubmit) form.requestSubmit(); else form.submit();
          }, function () { busy = false; });
        }
        call('status').then(function (state) {
          if (!state || !state.saved || !state.biometry || document.querySelector('.mufc-faceid-button')) return;
          var submit = form.querySelector('button[type="submit"]');
          var button = document.createElement('button');
          button.type = 'button';
          button.className = (submit ? submit.className + ' ' : '') + 'mufc-faceid-button';
          button.innerHTML = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" aria-hidden="true"><path d="M4 8V6a2 2 0 0 1 2-2h2M16 4h2a2 2 0 0 1 2 2v2M20 16v2a2 2 0 0 1-2 2h-2M8 20H6a2 2 0 0 1-2-2v-2M9 9v1.5M15 9v1.5M12 9v4h-1M9.5 16c1.5 1 3.5 1 5 0"/></svg><span>' +
            (state.biometry === 'Touch ID' ? '使用 Touch ID 登录' : '使用 Face ID 登录') + '</span>';
          button.addEventListener('click', signIn);
          (submit ? submit.parentNode.insertBefore(button, submit.nextSibling) : form.appendChild(button));
          if (!state.autoPrompted) setTimeout(function () {
            if (!document.hidden && /login/i.test(location.pathname)) { call('markAutoPrompted').catch(function () {}); signIn(); }
          }, 700);
        }).catch(function () {});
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
          var allowed = ['/schedule', '/has-form', '/read-sign'];
          var path = allowed.indexOf(data.url) >= 0 ? data.url : '/home';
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
    static let css = "html.mufc-flights body.airport-scene.flight-glass-page,html body.airport-scene.flight-glass-page{background:#08172a url('data:image/svg+xml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCA0MDAgODYwIiBwcmVzZXJ2ZUFzcGVjdFJhdGlvPSJ4TWlkWU1pZCBzbGljZSI+PGRlZnM+PGxpbmVhckdyYWRpZW50IGlkPSJiIiB4MT0iMCIgeTE9IjAiIHgyPSIwIiB5Mj0iMSI+PHN0b3Agb2Zmc2V0PSIwIiBzdG9wLWNvbG9yPSIjMDgxNzJhIi8+PHN0b3Agb2Zmc2V0PSIuNDUiIHN0b3AtY29sb3I9IiMwYTFhMmMiLz48c3RvcCBvZmZzZXQ9Ii44IiBzdG9wLWNvbG9yPSIjMTAzMjRiIi8+PHN0b3Agb2Zmc2V0PSIxIiBzdG9wLWNvbG9yPSIjMWQ1Njc1Ii8+PC9saW5lYXJHcmFkaWVudD48cmFkaWFsR3JhZGllbnQgaWQ9ImciIGN4PSIuOSIgY3k9Ii4xOCIgcj0iLjciPjxzdG9wIG9mZnNldD0iMCIgc3RvcC1jb2xvcj0iIzNmN2VhNiIgc3RvcC1vcGFjaXR5PSIuNDUiLz48c3RvcCBvZmZzZXQ9IjEiIHN0b3AtY29sb3I9IiMzZjdlYTYiIHN0b3Atb3BhY2l0eT0iMCIvPjwvcmFkaWFsR3JhZGllbnQ+PHJhZGlhbEdyYWRpZW50IGlkPSJoIiBjeD0iLjIiIGN5PSIxIiByPSIuOCI+PHN0b3Agb2Zmc2V0PSIwIiBzdG9wLWNvbG9yPSIjNWZiNGRjIiBzdG9wLW9wYWNpdHk9Ii4zNSIvPjxzdG9wIG9mZnNldD0iMSIgc3RvcC1jb2xvcj0iIzVmYjRkYyIgc3RvcC1vcGFjaXR5PSIwIi8+PC9yYWRpYWxHcmFkaWVudD48bGluZWFyR3JhZGllbnQgaWQ9InMiIHgxPSIwIiB5MT0iMCIgeDI9IjEiIHkyPSIwIj48c3RvcCBvZmZzZXQ9IjAiIHN0b3AtY29sb3I9IiNiZmU2ZmYiIHN0b3Atb3BhY2l0eT0iMCIvPjxzdG9wIG9mZnNldD0iLjU1IiBzdG9wLWNvbG9yPSIjYmZlNmZmIiBzdG9wLW9wYWNpdHk9Ii41NSIvPjxzdG9wIG9mZnNldD0iMSIgc3RvcC1jb2xvcj0iI2JmZTZmZiIgc3RvcC1vcGFjaXR5PSIuMSIvPjwvbGluZWFyR3JhZGllbnQ+PGZpbHRlciBpZD0iZiI+PGZlR2F1c3NpYW5CbHVyIHN0ZERldmlhdGlvbj0iNiIvPjwvZmlsdGVyPjxmaWx0ZXIgaWQ9ImYyIj48ZmVHYXVzc2lhbkJsdXIgc3RkRGV2aWF0aW9uPSIxLjIiLz48L2ZpbHRlcj48L2RlZnM+PHJlY3Qgd2lkdGg9IjQwMCIgaGVpZ2h0PSI4NjAiIGZpbGw9InVybCgjYikiLz48cmVjdCB3aWR0aD0iNDAwIiBoZWlnaHQ9Ijg2MCIgZmlsbD0idXJsKCNnKSIvPjxyZWN0IHdpZHRoPSI0MDAiIGhlaWdodD0iODYwIiBmaWxsPSJ1cmwoI2gpIi8+PHBhdGggZD0iTS0yMCAzMzBDOTAgMzAwIDIxMCAyNTAgMjgwIDE3MFMzODAgNDAgNDMwIDEwVi0xMEgtMjBaIiBmaWxsPSIjMmM1ZDgyIiBvcGFjaXR5PSIuMjIiLz48cGF0aCBkPSJNLTIwIDMwMEMxMjAgMjgwIDI0MCAyMjAgMzEwIDE0MCIgZmlsbD0ibm9uZSIgc3Ryb2tlPSIjOWZkM2Y1IiBzdHJva2Utd2lkdGg9IjE0IiBvcGFjaXR5PSIuMTIiIGZpbHRlcj0idXJsKCNmKSIvPjxwYXRoIGQ9Ik0tMjAgMzAwQzEyMCAyODAgMjQwIDIyMCAzMTAgMTQwUzQwMCA0MCA0MzAgMjAiIGZpbGw9Im5vbmUiIHN0cm9rZT0idXJsKCNzKSIgc3Ryb2tlLXdpZHRoPSIxLjQiIGZpbHRlcj0idXJsKCNmMikiLz48cGF0aCBkPSJNNjAgMzYwQzE3MCAzMzAgMjgwIDI1MCA0MzAgMjEwIiBmaWxsPSJub25lIiBzdHJva2U9InVybCgjcykiIHN0cm9rZS13aWR0aD0iLjgiIG9wYWNpdHk9Ii42Ii8+PHBhdGggZD0iTS0yMCA4NjBWNjkwQzkwIDY0MCAyMzAgNTYwIDQzMCA0NzBWODYwWiIgZmlsbD0iIzJhNmE4ZiIgb3BhY2l0eT0iLjI4Ii8+PHBhdGggZD0iTS0yMCA3MjBDMTEwIDY2MCAyNTAgNTgwIDQzMCA0ODAiIGZpbGw9Im5vbmUiIHN0cm9rZT0iI2E5ZGNmZiIgc3Ryb2tlLXdpZHRoPSIxNiIgb3BhY2l0eT0iLjE0IiBmaWx0ZXI9InVybCgjZikiLz48cGF0aCBkPSJNLTIwIDcyMEMxMTAgNjYwIDI1MCA1ODAgNDMwIDQ4MCIgZmlsbD0ibm9uZSIgc3Ryb2tlPSJ1cmwoI3MpIiBzdHJva2Utd2lkdGg9IjEuNiIgZmlsdGVyPSJ1cmwoI2YyKSIvPjxwYXRoIGQ9Ik0tMjAgNzgwQzE0MCA3MzAgMjgwIDY4MCA0MzAgNjQwIiBmaWxsPSJub25lIiBzdHJva2U9InVybCgjcykiIHN0cm9rZS13aWR0aD0iMSIgb3BhY2l0eT0iLjciLz48cGF0aCBkPSJNLTIwIDg0MEMxMjAgODAwIDI2MCA3OTAgNDMwIDc2MCIgZmlsbD0ibm9uZSIgc3Ryb2tlPSIjY2RlZWZmIiBzdHJva2Utd2lkdGg9IjIyIiBvcGFjaXR5PSIuMTIiIGZpbHRlcj0idXJsKCNmKSIvPjwvc3ZnPg==') center top/cover scroll no-repeat!important;background-color:#08172a!important}" +
        "body.airport-scene.flight-glass-page::before,body.airport-scene.flight-glass-page::after{content:none!important;background:none!important}" +
        "html.mufc-rs [data-filter=\"all\"]{display:none!important}" +
        "html.mufc-lbs body{background:linear-gradient(180deg,#eef4ff 0%,#e3ecfb 100%)!important}html.mufc-lbs header{background:transparent!important;box-shadow:none!important;border:0!important}html.mufc-lbs .nav-kicker,html.mufc-lbs .sidebar-toggle,html.mufc-lbs .sidebar-action-label{display:none!important}html.mufc-lbs .page-tabs{display:grid!important;grid-template-columns:repeat(3,1fr);gap:4px;overflow:visible!important;margin:6px 12px 0!important;padding:8px 6px!important;border:1px solid #ffffffe6;border-radius:20px;background:linear-gradient(180deg,#ffffffd9,#f1f5fdc7);box-shadow:inset 0 1px #fff,0 8px 22px #3a5a9a1f}html.mufc-lbs .page-tabs>.page-tab:not(#open-cases-tab):not(#worldtracer-tab):not(#add-baggage-tab){display:none!important}html.mufc-lbs .page-tab{display:flex!important;flex-direction:column;align-items:center;justify-content:center;gap:4px;min-width:0!important;width:auto!important;height:auto!important;margin:0!important;padding:4px 2px 8px!important;border:0!important;border-radius:0!important;background:none!important;box-shadow:none!important;color:#14254a!important;font-weight:700!important;position:relative}html.mufc-lbs .page-tab .page-tab-icon{width:34px!important;height:34px!important;margin:0!important;background:none!important;box-shadow:none!important;border:0!important}html.mufc-lbs .page-tab .page-tab-icon img{width:32px!important;height:32px!important}html.mufc-lbs .page-tab .page-tab-label{font-size:15px!important;line-height:1.1;white-space:nowrap;display:block!important}html.mufc-lbs .page-tab .zh{display:none!important}html.mufc-lbs .page-tab.is-active{color:#1f63d8!important}html.mufc-lbs .page-tab.is-active:after{content:'';position:absolute;left:18%;right:18%;bottom:0;height:3px;border-radius:3px;background:#2a6ee0}html.mufc-lbs main.wrap{padding:12px 12px 110px!important}html.mufc-lbs main.wrap>.card{border-radius:24px!important;border:1px solid #ffffffe6!important;background:linear-gradient(180deg,#ffffffe0,#f3f7fee0)!important;box-shadow:inset 0 1px #fff,0 10px 26px #3a5a9a1c!important;padding:18px 14px 20px!important}html.mufc-lbs .case-dashboard-head{display:block!important}html.mufc-lbs .case-dashboard-head h1,html.mufc-lbs main.wrap>.card>h1{font-size:30px!important;font-weight:800!important;color:#0f1f44!important;margin:0 0 14px!important}html.mufc-lbs .case-dashboard-head h1 .zh{display:none!important}html.mufc-lbs .case-search-wrap{display:block!important;width:100%!important}html.mufc-lbs .case-search-wrap input{width:100%!important;height:46px!important;border-radius:14px!important;font-size:16px!important}html.mufc-lbs .case-summary-cards{display:grid!important;grid-template-columns:repeat(3,1fr)!important;gap:10px!important;margin:16px 0 8px!important}html.mufc-lbs .case-stat-card{display:flex!important;flex-direction:column!important;align-items:center!important;justify-content:center!important;gap:6px!important;min-height:0!important;height:auto!important;padding:16px 6px 14px!important;border:1px solid #ffffffe6!important;border-radius:18px!important;background:linear-gradient(180deg,#fff,#f2f6fd)!important;box-shadow:inset 0 1px #fff,0 6px 16px #3a5a9a1a!important;text-align:center!important}html.mufc-lbs .case-stat-card.is-active{border:2px solid #2f79e6!important;background:linear-gradient(180deg,#f3f8ff,#d9e8ff)!important;box-shadow:0 8px 20px #2f79e62e!important}html.mufc-lbs .case-stat-card .case-stat-icon{position:static!important;margin:0!important;width:38px!important;height:38px!important;background:none!important;box-shadow:none!important}html.mufc-lbs .case-stat-card .case-stat-heading,html.mufc-lbs .case-stat-card .case-stat-subtitle{position:static!important;display:block!important;font-size:15px!important;font-weight:800!important;color:#0f1f44!important;text-align:center!important;margin:0!important;line-height:1.15}html.mufc-lbs .case-stat-card .case-stat-count{position:static!important;font-size:34px!important;font-weight:800!important;color:#0f1f44!important;line-height:1!important;margin:0!important}html.mufc-lbs .open-case-group{border:0!important;background:none!important;box-shadow:none!important;padding:0!important;margin-top:8px!important}html.mufc-lbs .open-case-group-head{display:flex!important;align-items:center;gap:8px;padding:10px 2px 12px!important;border-bottom:1px solid #dfe6f3;margin-bottom:14px}html.mufc-lbs .open-case-group-head h2{display:flex!important;align-items:center;gap:8px;font-size:18px!important;font-weight:800!important;color:#0f1f44!important;margin:0!important}html.mufc-lbs .open-case-group-head h2 img{width:28px!important;height:28px!important}html.mufc-lbs .open-case-group-head .case-view-all{margin-left:auto!important;border:0!important;background:none!important;color:#1f63d8!important;font-weight:800!important;font-size:16px!important;box-shadow:none!important;padding:4px!important}html.mufc-lbs .sheet-shell{overflow:visible!important;border:0!important;background:none!important;box-shadow:none!important;max-height:none!important}html.mufc-lbs table.cbs-sheet{display:block!important;width:100%!important;min-width:0!important;border:0!important;background:none!important}html.mufc-lbs table.cbs-sheet colgroup,html.mufc-lbs table.cbs-sheet thead{display:none!important}html.mufc-lbs table.cbs-sheet tbody{display:block!important}html.mufc-lbs tr.case-summary-row{display:flex!important;flex-direction:column;position:relative;margin:0 0 14px;border:1px solid #ffffffe6;border-radius:20px;background:#fff;box-shadow:0 8px 20px #3a5a9a1f;overflow:hidden;-webkit-mask:radial-gradient(circle 11px at 0 94px,#0000 98%,#000) left/51% 100% no-repeat,radial-gradient(circle 11px at 100% 94px,#0000 98%,#000) right/51% 100% no-repeat}html.mufc-lbs tr.case-summary-row>td{display:flex!important;align-items:center;gap:12px;width:auto!important;margin:0 18px;padding:12px 0!important;border:0!important;border-top:1px solid #e8edf6!important;background:none!important;font-size:16px!important;color:#0f1f44!important;text-align:left!important;white-space:normal!important}html.mufc-lbs tr.case-summary-row>td:before{content:attr(data-label);flex:0 0 46%;font-weight:500;color:#26365a}html.mufc-lbs tr.case-summary-row>td{font-weight:800}html.mufc-lbs tr.case-summary-row>td.mufc-tag{order:-1;display:block!important;margin:0;padding:16px 18px 18px 84px!important;border:0!important;border-bottom:2px dashed #9cc0f1!important;background:linear-gradient(120deg,#dceaff,#f4f8ff 70%)!important;font-size:30px!important;letter-spacing:.5px;min-height:88px;position:relative}html.mufc-lbs tr.case-summary-row>td.mufc-tag:before{content:'Bag Tag';display:block;font-size:15px;font-weight:600;color:#26365a;letter-spacing:0;margin-bottom:2px}html.mufc-lbs tr.case-summary-row>td.mufc-tag:after{content:'';position:absolute;left:20px;top:22px;width:46px;height:46px;background:url('/assets/cbs-icons/on-hand.webp') center/contain no-repeat}html.mufc-lbs tr.case-summary-row>td.mufc-tag+td{border-top:0!important}html.mufc-lbs tr.case-summary-row>td.mufc-tag *{font-size:inherit!important;font-weight:800!important;color:#0f1f44!important;background:none!important;border:0!important;padding:0!important}html.mufc-lbs tr.case-summary-row[aria-expanded=true]{border-color:#2f79e6;box-shadow:0 0 0 2px #2f79e6,0 8px 20px #2f79e62e}html.mufc-lbs tr.case-detail-row{display:block!important;margin:-6px 0 18px}html.mufc-lbs tr.case-detail-row[hidden]{display:none!important}html.mufc-lbs tr.case-detail-row>td{display:block!important;padding:0!important;border:0!important;background:none!important}html.mufc-lbs .case-detail-layout{display:flex!important;flex-direction:column!important;gap:14px!important;padding:0!important}html.mufc-lbs .case-progress-column,html.mufc-lbs .case-detail-right{width:auto!important;max-width:none!important;min-width:0!important;position:static!important;height:auto!important;max-height:none!important}html.mufc-lbs .case-detail-right{display:flex!important;flex-direction:column!important;gap:14px!important}html.mufc-lbs .case-detail-right>*{margin:0!important;border-radius:20px!important}html.mufc-lbs .unresolved-update,html.mufc-lbs form.case-update{display:grid!important;grid-template-columns:1fr!important;gap:10px!important;padding:16px!important;background:#fff!important;border:1px solid #e6ecf7!important;box-shadow:0 6px 16px #3a5a9a14!important}html.mufc-lbs .unresolved-update label,html.mufc-lbs .unresolved-update-fields,html.mufc-lbs .unresolved-update-fields label{display:block!important;width:auto!important;grid-column:auto!important}html.mufc-lbs .unresolved-update input,html.mufc-lbs .unresolved-update select,html.mufc-lbs .unresolved-update textarea{width:100%!important;min-height:46px;font-size:16px!important;border-radius:12px!important}html.mufc-lbs .unresolved-update .actions,html.mufc-lbs .unresolved-update .actions button{width:100%!important}html.mufc-lbs .unresolved-update .actions button{min-height:48px;border-radius:14px!important;font-size:17px!important}html.mufc-lbs textarea,html.mufc-lbs input,html.mufc-lbs select{font-size:16px!important}html.mufc-lbs .list-pagination{display:flex!important;justify-content:center;gap:8px;flex-wrap:wrap}html.mufc-lbs .case-stat-card>*{align-self:center!important;justify-self:center!important;text-align:center!important;width:auto!important}html.mufc-lbs .open-case-group-head h2:before{content:'';width:28px;height:28px;flex:none;background:url('/assets/cbs-icons/passenger.webp') center/contain no-repeat}html.mufc-lbs .open-case-group-head h2:has(img):before{display:none}html.mufc-lbs #on-hand-group .open-case-group-head h2:before{background-image:url('/assets/cbs-icons/on-hand.webp')}html.mufc-lbs #bag-room-unload-group .open-case-group-head h2:before{background-image:url('/assets/cbs-icons/bag-room.webp')}html.mufc-lbs [data-case-title-count]{font-size:18px!important;font-weight:800!important;color:#0f1f44!important}html.mufc-lbs #bag-room-unload-group tr.case-summary-row>td.mufc-tag:after{background-image:url('/assets/cbs-icons/bag-room.webp')}html.mufc-lbs #cases-output tr.case-summary-row>td.mufc-tag:after{background-image:url('/assets/cbs-icons/passenger.webp')}html.mufc-lbs tr.case-detail-row,html.mufc-lbs tr.case-detail-row>td{height:auto!important;max-height:none!important;min-height:0!important;overflow:visible!important}html.mufc-lbs tr.case-summary-row>td{height:auto!important;min-height:0!important}html.mufc-lbs .case-progress-column,html.mufc-lbs .tracking-workspace{padding:16px!important;border-radius:20px!important;background:#fff!important;border:1px solid #e6ecf7!important;box-shadow:0 6px 16px #3a5a9a14!important}html.mufc-lbs .case-progress-column .tracking-workspace{padding:0!important;border:0!important;box-shadow:none!important}html.mufc-lbs .on-hand-status{display:flex!important;flex-direction:column;align-items:flex-start;gap:4px}html.mufc-lbs .unresolved-update label,html.mufc-lbs .unresolved-update-fields label{display:flex!important;flex-direction:column!important;align-items:stretch!important;gap:6px!important;margin:0!important}html.mufc-lbs .unresolved-update label>span{text-align:left!important;width:auto!important;font-size:13px!important}html.mufc-lbs .unresolved-update-fields{display:flex!important;flex-direction:column!important;gap:10px!important}html.mufc-lbs .case-progress-column *{overflow-wrap:anywhere;min-width:0}html.mufc-lbs .case-progress-column [class*=tracking-step],html.mufc-lbs .case-progress-column li{max-width:100%!important;box-sizing:border-box}html.mufc-lbs .case-progress-column *{white-space:normal!important;text-overflow:clip!important}html.mufc-report .service-topbar nav,html.mufc-report .flight-switch,html.mufc-report .report-intro .back-home,html.mufc-report .report-intro .eyebrow,html.mufc-report .report-intro p,html.mufc-report a.report-download[href*=\"mufc-report\"],html.mufc-report #report-sales-mode{display:none!important}html.mufc-report .report-intro{padding-bottom:4px!important}html.mufc-report .report-mode-actions{display:grid!important;grid-template-columns:1fr 1fr!important;gap:10px!important;margin:0 0 18px!important}html.mufc-report .report-mode-actions>button{width:100%!important;min-width:0!important;height:56px!important;margin:0!important;padding:0 8px!important;font-size:15px!important;white-space:normal!important;line-height:1.15!important}html.mufc-report form.report-form{display:grid!important;grid-template-columns:1fr 1fr!important;gap:14px 10px!important;align-items:end!important}html.mufc-report form.report-form .report-field{display:flex!important;flex-direction:column!important;gap:6px!important;min-width:0!important;width:auto!important;margin:0!important;grid-column:auto!important;grid-row:auto!important}html.mufc-report form.report-form .report-field>span{margin:0!important;line-height:1.2!important}html.mufc-report form.report-form :is(input,select){box-sizing:border-box!important;width:100%!important;min-width:0!important;max-width:100%!important;height:52px!important;margin:0!important;font-size:16px!important;-webkit-appearance:none;appearance:none;text-align:left!important}html.mufc-report form.report-form input[type=date]::-webkit-date-and-time-value{text-align:left}html.mufc-report form.report-form .report-run{grid-column:1/-1!important;width:100%!important;height:52px!important;margin:4px 0 0!important}html.mufc-report .report-actions-row{display:grid!important;grid-template-columns:1fr 1fr!important;gap:10px!important}html.mufc-report .report-actions-row>button{width:100%!important;min-width:0!important;height:52px!important;margin:0!important}html.mufc-report .report-actions-row>button[hidden]{display:none!important}html.mufc-report .report-shell{padding-bottom:110px!important}html.mufc-report .report-actions-row:has(#report-pdf-download[hidden]) #report-download{grid-column:1/-1}html.mufc-report form.report-form .report-run{font-size:17px!important}html.mufc-report .mufc-range-hidden{display:none!important}html.mufc-report .mufc-range{grid-column:1/-1;display:flex;flex-direction:column;gap:6px;min-width:0}html.mufc-report .mufc-range-label{font-size:13px;font-weight:600;color:#c9d6ee}html.mufc-report .mufc-range-button{display:flex!important;align-items:center!important;justify-content:space-between!important;gap:10px!important;width:100%!important;height:52px!important;padding:0 16px!important;border:1.5px solid #3b7be0!important;border-radius:12px!important;background:#fff!important;color:#123a73!important;font:600 16px -apple-system,system-ui,sans-serif!important;box-shadow:0 0 0 3px #3b7be033!important;text-align:left!important}html.mufc-report .mufc-range-button svg{flex:none!important;color:#2563c9!important}.mufc-cal-scrim{position:fixed!important;inset:0!important;z-index:2147483600!important;display:flex!important;align-items:flex-end!important;justify-content:center!important;background:#0a142866!important;-webkit-backdrop-filter:blur(2px)!important;backdrop-filter:blur(2px)!important}.mufc-cal{width:100%!important;max-width:440px!important;box-sizing:border-box!important;padding:18px 16px calc(env(safe-area-inset-bottom) + 18px)!important;border-radius:24px 24px 0 0!important;background:#fff!important;color:#1b2a44!important;font-family:-apple-system,system-ui,sans-serif!important;box-shadow:0 -10px 40px #0a14284d!important}.mufc-cal-head{display:flex!important;align-items:center!important;justify-content:space-between!important;padding:0 4px 12px!important;border-bottom:1px solid #e8edf5!important}.mufc-cal-head strong{font-size:20px!important;font-weight:800!important;color:#1d5fb4!important}.mufc-cal-head button{width:40px!important;height:40px!important;border:0!important;border-radius:20px!important;background:none!important;font-size:26px!important;color:#5a6b86!important}.mufc-cal-grid{display:grid!important;grid-template-columns:repeat(7,1fr)!important;row-gap:6px!important;padding:12px 0 8px!important}.mufc-cal-dow{text-align:center!important;font-size:13px!important;color:#8692a6!important;padding-bottom:6px!important}.mufc-cal-day{position:relative!important;height:44px!important;border:0!important;background:none!important;padding:0!important;font:500 17px -apple-system,system-ui,sans-serif!important;color:#1b2a44!important}.mufc-cal-day b{position:relative!important;z-index:1!important;display:inline-grid!important;place-items:center!important;width:40px!important;height:40px!important;border-radius:20px!important;font-weight:inherit!important}.mufc-cal-day.in-range{background:#e5efff!important;color:#1d5fb4!important}.mufc-cal-day.is-start:not(.is-end){background:linear-gradient(90deg,transparent 50%,#e5efff 50%)!important}.mufc-cal-day.is-end:not(.is-start){background:linear-gradient(90deg,#e5efff 50%,transparent 50%)!important}.mufc-cal-day.is-start b,.mufc-cal-day.is-end b{background:#1d5fb4!important;color:#fff!important;font-weight:800!important}.mufc-cal-day.is-today b:after{content:''!important;position:absolute!important;bottom:4px!important;left:50%!important;width:4px!important;height:4px!important;margin-left:-2px!important;border-radius:2px!important;background:currentColor!important}.mufc-cal-quick{display:flex!important;gap:18px!important;padding:8px 4px 14px!important;border-top:1px solid #e8edf5!important}.mufc-cal-quick button{border:0!important;background:none!important;padding:6px 0!important;font:500 16px -apple-system,system-ui,sans-serif!important;color:#1d5fb4!important}.mufc-cal-foot{display:grid!important;grid-template-columns:1fr 1fr!important;gap:12px!important}.mufc-cal-foot button{height:50px!important;border-radius:12px!important;font:600 17px -apple-system,system-ui,sans-serif!important}.mufc-cal-cancel{border:1px solid #d9dfe9!important;background:#f2f4f8!important;color:#2b3950!important}.mufc-cal-ok{border:0!important;background:#1d5fb4!important;color:#fff!important}html.mufc-report form.report-form .report-field.mufc-range-hidden{display:none!important}html.mufc-report form.report-form>*{order:5}html.mufc-report form.report-form>.report-field:has(#report-flight){order:1}html.mufc-report form.report-form>.report-keyword-field{order:2}html.mufc-report form.report-form>.mufc-range{order:3}html.mufc-report form.report-form>.report-run{order:6}" +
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
        "body.workspace-glass .home-topbar{grid-template-rows:auto!important;min-height:0!important;row-gap:0!important;padding-bottom:7px!important}"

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
        var tiles = "<a href=\\"/baggage.html\\"><span><svg viewBox=\\"0 0 24 24\\" aria-hidden=\\"true\\"><rect x=\\"5\\" y=\\"7\\" width=\\"14\\" height=\\"13\\" rx=\\"2\\"/><path d=\\"M9 7V3h6v4M9 10v7M15 10v7M8 20v2M16 20v2\\"/></svg></span><b>BAGGAGE</b></a><a href=\\"/report.html\\"><span><svg viewBox=\\"0 0 24 24\\" aria-hidden=\\"true\\"><path d=\\"M6 3h9l4 4v14H6zM15 3v5h4\\"/><path d=\\"M9 17v-3M12 17v-6M15 17v-4\\"/></svg></span><b>REPORT</b></a><a href=\\"https://has-station.com/has-report\\" target=\\"_blank\\" rel=\\"noopener\\"><span><svg viewBox=\\"0 0 24 24\\" aria-hidden=\\"true\\"><circle cx=\\"11\\" cy=\\"4\\" r=\\"2\\"/><path d=\\"M11 7v6h6l2 6M11 10h5\\"/><path d=\\"M8.5 11.5A5 5 0 1 0 15 18\\"/></svg></span><b>DA</b></a><a href=\\"/240.html\\"><span><svg viewBox=\\"0 0 24 24\\" aria-hidden=\\"true\\"><circle cx=\\"12\\" cy=\\"6\\" r=\\"3\\"/><circle cx=\\"4\\" cy=\\"8\\" r=\\"2\\"/><circle cx=\\"20\\" cy=\\"8\\" r=\\"2\\"/><path d=\\"M7 21v-5a5 5 0 0 1 10 0v5M1 21v-5a3 3 0 0 1 4-3M23 21v-5a3 3 0 0 0-4-3M11 15v6M13 15v6\\"/></svg></span><b>240</b></a><a href=\\"/cbs-form.html\\"><span><svg viewBox=\\"0 0 24 24\\" aria-hidden=\\"true\\"><path d=\\"M6 3h9l4 4v14H6zM15 3v5h4M9 12h7M9 16h7\\"/></svg></span><b>CBS FORM</b></a><a href=\\"/contact-form.html\\"><span><svg viewBox=\\"0 0 24 24\\" aria-hidden=\\"true\\"><path d=\\"m3 12 7-2V4l2-2 2 2v6l7 2v2l-7-1v5l2 2H8l2-2v-5l-7 1zM3 3l18 18\\"/></svg></span><b>MISS FLT</b></a>";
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
      (function () {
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
