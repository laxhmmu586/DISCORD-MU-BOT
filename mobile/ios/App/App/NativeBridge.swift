import SwiftUI
import WebKit
import Security

// MARK: - Native sign-in

/// The signed-in employee for the native pages. Sign-in itself happens on the website's login
/// page; every site page then reports the Firebase session (uid + refresh token) to the app
/// (`captureScript` → `NativeAuthHandler`). The refresh token is kept in this iPhone's
/// Keychain, and the app exchanges it for ID tokens with Firebase's token endpoint, so the
/// native pages call the API directly without any web page underneath.
final class NativeAuth {
    static let shared = NativeAuth()

    /// The site's public Firebase web API key (/__/firebase/init.json).
    private static let apiKey = "AIzaSyAWsXBuQJTBmNKi6gLgnkZUZ4OfK1IRuXo"
    private static let service = "net.mufcapp.app.session"
    private static let account = "firebase-refresh-v1"
    private static let uidKey = "mufc.native.uid"
    private static let scopeKey = "mufc.native.scope"

    private let lock = NSLock()
    private var refreshToken: String?
    private var idToken: String?
    private var expiry = Date.distantPast
    private var pending: Task<String, Error>?

    private init() {
        refreshToken = Self.readKeychain()
    }

    var hasSession: Bool { lock.withLock { refreshToken != nil } }
    var uid: String? { UserDefaults.standard.string(forKey: Self.uidKey) }
    /// The workspace account the person picked on the website (X-Workspace-Account), if any.
    var scope: String? {
        let value = UserDefaults.standard.string(forKey: Self.scopeKey)
        return value?.isEmpty == false ? value : nil
    }

    /// From the site: the signed-in user's uid, refresh token and workspace account.
    func store(uid: String, refreshToken token: String, scope: String?) {
        guard !uid.isEmpty, !token.isEmpty else { return }
        lock.withLock {
            if self.uid != uid || refreshToken != token {
                idToken = nil
                expiry = .distantPast
            }
            refreshToken = token
        }
        UserDefaults.standard.set(uid, forKey: Self.uidKey)
        UserDefaults.standard.set(scope ?? "", forKey: Self.scopeKey)
        Self.writeKeychain(token)
    }

    func clear() {
        lock.withLock {
            refreshToken = nil
            idToken = nil
            expiry = .distantPast
            pending?.cancel()
            pending = nil
        }
        UserDefaults.standard.removeObject(forKey: Self.uidKey)
        UserDefaults.standard.removeObject(forKey: Self.scopeKey)
        Self.deleteKeychain()
    }

    /// A Firebase ID token for the Authorization header, refreshed when it is near expiry.
    func token(forceRefresh: Bool = false) async throws -> String {
        let task: Task<String, Error> = try lock.withLock {
            if !forceRefresh, let token = idToken, expiry.timeIntervalSinceNow > 60 {
                return Task<String, Error> { token }
            }
            if let running = pending { return running }
            guard let refresh = refreshToken else { throw NativeAPI.Failure.signedOut }
            let created = Task { try await self.exchange(refresh) }
            pending = created
            return created
        }
        do {
            let value = try await task.value
            lock.withLock { pending = nil }
            return value
        } catch {
            lock.withLock { pending = nil }
            throw error
        }
    }

    private func exchange(_ refresh: String) async throws -> String {
        var request = URLRequest(url: URL(string: "https://securetoken.googleapis.com/v1/token?key=\(Self.apiKey)")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("https://www.mufcapp.net/", forHTTPHeaderField: "Referer")
        var form = URLComponents()
        form.queryItems = [URLQueryItem(name: "grant_type", value: "refresh_token"),
                           URLQueryItem(name: "refresh_token", value: refresh)]
        request.httpBody = Data((form.percentEncodedQuery ?? "").utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let token = object["id_token"] as? String else {
            let message = ((object["error"] as? [String: Any])?["message"] as? String) ?? ""
            if ["TOKEN_EXPIRED", "USER_DISABLED", "USER_NOT_FOUND", "INVALID_REFRESH_TOKEN"].contains(message) {
                clear()
                throw NativeAPI.Failure.signedOut
            }
            throw NativeAPI.Failure.message(message.isEmpty ? "Unable to refresh sign-in." : message)
        }
        let seconds = Double(object["expires_in"] as? String ?? "") ?? 3600
        lock.withLock {
            idToken = token
            expiry = Date().addingTimeInterval(seconds)
            if let next = object["refresh_token"] as? String, !next.isEmpty, next != refreshToken {
                refreshToken = next
                Self.writeKeychain(next)
            }
        }
        return token
    }

    /// The App Store review account (reviewAccount.js on the server). Its forms are sent with the
    /// sign-in, so the server can answer them without sending or saving anything, and it cannot
    /// change its password. The last answer is kept: a failed refresh must not turn it off.
    func isReviewAccount() async -> Bool {
        let key = "mufc-review-account"
        guard let uid = UserDefaults.standard.string(forKey: Self.uidKey) else { return false }
        guard let value = try? await token() else { return UserDefaults.standard.string(forKey: key) == uid }
        let parts = value.split(separator: ".")
        guard parts.count == 3 else { return false }
        var text = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while text.count % 4 != 0 { text += "=" }
        let claims = Data(base64Encoded: text).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        let review = (claims?["email"] as? String)?.lowercased() == "test@hm.com"
        if review { UserDefaults.standard.set(uid, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        return review
    }

    /// The account menu's Change Password (the website calls updatePassword): Firebase's
    /// accounts:update with the current ID token. Firebase then ends the other sessions, so the
    /// caller signs out afterwards, as the website does.
    func changePassword(_ password: String) async throws {
        if await isReviewAccount() {
            throw NativeAPI.Failure.message("This is a demo account. Its password cannot be changed.")
        }
        let id = try await token()
        var request = URLRequest(url: URL(string: "https://identitytoolkit.googleapis.com/v1/accounts:update?key=\(Self.apiKey)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://www.mufcapp.net/", forHTTPHeaderField: "Referer")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["idToken": id, "password": password, "returnSecureToken": true])
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode != 200 else { return }
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let message = ((object["error"] as? [String: Any])?["message"] as? String) ?? ""
        if message.hasPrefix("CREDENTIAL_TOO_OLD_LOGIN_AGAIN") {
            throw NativeAPI.Failure.message("Please sign in again before changing your password.")
        }
        if message.hasPrefix("WEAK_PASSWORD") {
            throw NativeAPI.Failure.message("Password should be at least 6 characters.")
        }
        throw NativeAPI.Failure.message(message.isEmpty ? "Unable to change the password. Please retry." : message)
    }

    // Keychain: this iPhone only, never synced or backed up.
    private static var identity: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    private static func readKeychain() -> String? {
        var query = identity
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func writeKeychain(_ token: String) {
        SecItemDelete(identity as CFDictionary)
        var add = identity
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        add[kSecValueData as String] = Data(token.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }

    private static func deleteKeychain() {
        SecItemDelete(identity as CFDictionary)
    }

    /// Runs on every mufcapp.net page: once the page's Firebase is ready, reports the signed-in
    /// user (or sign-out) to the app. Pages without Firebase report nothing.
    static let captureScript = """
    (function () {
      if (!/^(www\\.)?mufcapp\\.net$/i.test(location.hostname) || window.__mufcAuthCapture) return;
      window.__mufcAuthCapture = true;
      var tries = 0;
      var timer = setInterval(function () {
        tries++;
        var fb = window.firebase;
        if (fb && fb.apps && fb.apps.length && typeof fb.auth === 'function') {
          clearInterval(timer);
          fb.auth().onIdTokenChanged(function (user) {
            var scope = '';
            try { if (user) scope = sessionStorage.getItem('workspace-account:' + user.uid) || ''; } catch (e) {}
            try {
              window.webkit.messageHandlers.mufcAuth.postMessage(user
                ? { uid: user.uid, refreshToken: user.refreshToken || '', scope: scope }
                : { signedOut: true });
            } catch (e) {}
          });
        } else if (tries > 80) {
          clearInterval(timer);
        }
      }, 250);
    })();
    """
}

/// Receives the session from site pages (main frame, mufcapp.net only).
final class NativeAuthHandler: NSObject, WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, AppScope.isSite(message.frameInfo.request.url ?? message.webView?.url),
              let body = message.body as? [String: Any] else { return }
        if body["signedOut"] != nil {
            NativeAuth.shared.clear()
            Task { @MainActor in WebNavigator.shared.nativeSignedOut() }
            return
        }
        guard let uid = body["uid"] as? String, let token = body["refreshToken"] as? String else { return }
        NativeAuth.shared.store(uid: uid, refreshToken: token, scope: body["scope"] as? String)
        Task { @MainActor in WebNavigator.shared.nativeSessionReady() }
    }
}

// MARK: - API

/// Calls api.mufcapp.net from the app with the same headers the website sends (Firebase ID
/// token, workspace account), signed with the approved-device key like MUFC Desktop
/// (`MUFCDevice`). Native pages use only this; no web page is involved.
enum NativeAPI {
    static let host = "https://api.mufcapp.net"

    enum Failure: LocalizedError {
        case signedOut
        case message(String)
        var errorDescription: String? {
            switch self {
            case .signedOut: return "Please sign in again."
            case .message(let text): return text
            }
        }
    }

    struct Response {
        let status: Int
        let body: Data
        var ok: Bool { (200..<300).contains(status) }
        var json: Any? { try? JSONSerialization.jsonObject(with: body) }
        var object: [String: Any] { json as? [String: Any] ?? [:] }
        var text: String { String(data: body, encoding: .utf8) ?? "" }
        /// The server's `{ error }` message, if any.
        var errorMessage: String? { object["error"] as? String ?? object["message"] as? String }

        /// Throws the server's message unless the status is 2xx.
        @discardableResult
        func check(_ fallback: String = "The server could not complete the request.") throws -> Response {
            guard ok else { throw Failure.message(errorMessage ?? "\(fallback) (\(status))") }
            return self
        }
    }

    /// A part of a multipart form: a plain value, or a file.
    struct FormPart {
        let name: String
        var value: String?
        var filename: String?
        var type: String?
        var data: Data?

        static func value(_ name: String, _ value: String) -> FormPart { FormPart(name: name, value: value) }
        static func file(_ name: String, filename: String, type: String, data: Data) -> FormPart {
            FormPart(name: name, filename: filename, type: type, data: data)
        }
    }

    /// `path` starts with "/" (may include a query string); an absolute https URL to the API
    /// host is accepted too. `auth: false` sends no Authorization (public forms).
    /// GET requests are retried after network errors; writes are sent once.
    static func request(_ path: String,
                        method: String = "GET",
                        json: Any? = nil,
                        form: [FormPart]? = nil,
                        headers: [String: String] = [:],
                        auth: Bool = true,
                        timeout: TimeInterval = 120) async throws -> Response {
        guard let url = URL(string: path.hasPrefix("https://") ? path : host + path) else {
            throw Failure.message("Invalid address \(path)")
        }
        var body = Data()
        var allHeaders = headers
        if let json = json {
            body = try JSONSerialization.data(withJSONObject: json)
            allHeaders["Content-Type"] = "application/json"
        } else if let form = form {
            let boundary = "mufc-" + UUID().uuidString
            body = multipart(form, boundary: boundary)
            allHeaders["Content-Type"] = "multipart/form-data; boundary=\(boundary)"
        }
        let isRead = ["GET", "HEAD"].contains(method.uppercased())
        var refreshed = false
        var attempt = 0
        while true {
            var sent = allHeaders
            if auth {
                sent["Authorization"] = "Bearer " + (try await NativeAuth.shared.token(forceRefresh: refreshed))
                if let scope = NativeAuth.shared.scope { sent["X-Workspace-Account"] = scope }
            }
            do {
                let (response, data) = try await MUFCDevice.shared.send(url: url, method: method.uppercased(), headers: sent, body: body, timeout: timeout)
                if response.statusCode == 401, auth, !refreshed {
                    refreshed = true
                    continue
                }
                return Response(status: response.statusCode, body: data)
            } catch let error as Failure {
                throw error
            } catch {
                attempt += 1
                // iOS's own text for this is just "cancelled".
                if (error as? URLError)?.code == .cancelled { throw Failure.message("The request was interrupted. Please retry.") }
                guard isRead, attempt < 3 else {
                    throw Failure.message(error.localizedDescription)
                }
                try? await Task.sleep(nanoseconds: UInt64(attempt) * 1_000_000_000)
            }
        }
    }

    static func multipart(_ parts: [FormPart], boundary: String) -> Data {
        var data = Data()
        func add(_ text: String) { data.append(Data(text.utf8)) }
        for part in parts {
            add("--\(boundary)\r\n")
            let name = part.name.replacingOccurrences(of: "\"", with: "%22")
            if let file = part.data {
                let filename = (part.filename ?? "file").replacingOccurrences(of: "\"", with: "%22")
                add("Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\n")
                add("Content-Type: \(part.type ?? "application/octet-stream")\r\n\r\n")
                data.append(file)
                add("\r\n")
            } else {
                add("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
                add(part.value ?? "")
                add("\r\n")
            }
        }
        add("--\(boundary)--\r\n")
        return data
    }
}

// MARK: - Routing

/// What the page-load decision (made off the main actor, in AppScopePlugin) needs to know.
enum NativeRoute {
    private static let lock = NSLock()
    private static var _webVersionPath: String?

    /// The page shown as its web version (mirrors WebNavigator.webVersionPath).
    static var webVersionPath: String? {
        get { lock.withLock { _webVersionPath } }
        set { lock.withLock { _webVersionPath = newValue } }
    }

    /// Whether `path` is the page shown as its web version. Compared as pages, not addresses:
    /// the site redirects /schedule.html to /schedule (also briefing, read-sign, profile), and
    /// that redirect must not send the web version back to the native page.
    static func isWebVersion(_ path: String) -> Bool {
        guard let shown = webVersionPath, let page = NativePage(path: path.lowercased()) else { return false }
        return NativePage(path: shown) == page
    }

    /// A site page with a native version, while the app holds a sign-in.
    static func intercepts(_ url: URL) -> Bool {
        guard AppScope.isSite(url) else { return false }
        let target = url.path.lowercased()
        return NativePage(path: target) != nil && !isWebVersion(target) && NativeAuth.shared.hasSession
    }
}

// MARK: - Selected flight

/// The flight picked on the native Flights page (today, LAX). Boarding, BAB and the boarding
/// box calls carry it as flightNo / flightDate, as flight-session.js does on the website. It
/// is also put into the web session so a page opened as its web version knows the flight.
enum NativeSession {
    private static let key = "mufc.native.flight"
    static let flightNumbers = ["MU586", "MU9586", "MU578", "MU9578"]

    /// Today in Los Angeles as the site writes it, e.g. 19DEC26.
    static var today: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "America/Los_Angeles")
        formatter.dateFormat = "ddMMMyy"
        return formatter.string(from: Date()).uppercased()
    }

    /// The selected flight's raw fields (flightNo, flightDate, …), only if it is today's.
    static var flight: [String: Any]? {
        guard let data = UserDefaults.standard.data(forKey: key),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let number = object["flightNo"] as? String, flightNumbers.contains(number),
              object["flightDate"] as? String == today else { return nil }
        return object
    }

    static var flightNo: String? { flight?["flightNo"] as? String }
    static var flightDate: String? { flight?["flightDate"] as? String }

    @MainActor
    static func select(_ flight: [String: Any]?) {
        if var value = flight {
            value["source"] = "current"
            if let data = try? JSONSerialization.data(withJSONObject: value) {
                UserDefaults.standard.set(data, forKey: key)
                WebNavigator.shared.setWebFlight(String(data: data, encoding: .utf8))
            }
        } else {
            UserDefaults.standard.removeObject(forKey: key)
            WebNavigator.shared.setWebFlight(nil)
        }
    }

    /// Adds flightNo / flightDate of the selected flight to a path's query.
    static func withFlight(_ path: String) -> String {
        guard let number = flightNo, let date = flightDate else { return path }
        var parts = URLComponents(string: path) ?? URLComponents()
        var items = parts.queryItems ?? []
        items.removeAll { $0.name == "flightNo" || $0.name == "flightDate" }
        items.append(URLQueryItem(name: "flightNo", value: number))
        items.append(URLQueryItem(name: "flightDate", value: date))
        parts.queryItems = items
        return parts.string ?? path
    }
}

// MARK: - Shared look

extension Color {
    /// A colour from a CSS hex value, with optional alpha (0...1).
    static func css(_ value: UInt32, _ alpha: Double = 1) -> Color {
        Color(red: Double((value >> 16) & 0xff) / 255, green: Double((value >> 8) & 0xff) / 255,
              blue: Double(value & 0xff) / 255, opacity: alpha)
    }
}

/// Title area of a native page. Pages put their own heading inside.
struct NativeTitle<Content: View>: View {
    @ObservedObject var nav: WebNavigator
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
    }
}

/// An error card for native pages, with Try again.
struct NativeErrorCard: View {
    let title: String
    let message: String
    var dark = true
    var retry: (() -> Void)?

    var body: some View {
        VStack(spacing: 12) {
            Text(title)
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(dark ? .white : .css(0x10213f))
            Text(message)
                .font(.system(size: 14))
                .foregroundColor(dark ? .css(0xc8d0e1) : .css(0x4a5a75))
                .multilineTextAlignment(.center)
            HStack(spacing: 18) {
                if let retry = retry { Button("Try again", action: retry) }
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(dark ? .css(0xcee1fb) : .css(0x2563c9))
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(dark ? Color.css(0x070f1f, 0.93) : Color.white))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(dark ? Color.css(0x4c69a2, 0.4) : Color.css(0xd6e0ee)))
    }
}

extension View {
    /// Pull to refresh in a task of its own. The system cancels the pull's task when the page
    /// redraws during it, which stopped the request ("cancelled") and left the old data on screen.
    func pullToRefresh(_ action: @escaping @MainActor () async -> Void) -> some View {
        refreshable { await Task { @MainActor in await action() }.value }
    }
}
