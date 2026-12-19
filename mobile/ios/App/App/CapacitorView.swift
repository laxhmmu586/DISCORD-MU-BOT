import SwiftUI
import WebKit
import CryptoKit
import Security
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
    /// (/index.html, Operations Overview) and the desktop-only Notes and DA pages.
    static let excludedPaths = try! NSRegularExpression(
        pattern: "^/(?:public/)*(?:index|notes|da|da-report)(?:\\.html)?/?$",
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
                'a[href^="/notes"],a[href^="/da-report"]{display:none!important}';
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
        let controller = webView?.configuration.userContentController
        controller?.addUserScript(WKUserScript(source: AppScope.hideLinksScript,
                                               injectionTime: .atDocumentStart, forMainFrameOnly: false))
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
        return read.then(function (buffer) {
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
