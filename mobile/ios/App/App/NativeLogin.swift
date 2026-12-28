import SwiftUI
import UIKit

/// The two sign-in pages, drawn natively over the loaded web login page. Signing in still
/// runs in that page (Firebase keeps its web session there, and the app's own requests take
/// their sign-in from it), so the native form fills the page's fields and submits its form.
enum LoginKind: Equatable {
    case mufc, has

    init?(path: String) {
        switch path {
        case "/login.html", "/login": self = .mufc
        case "/has-login.html", "/has-login": self = .has
        default: return nil
        }
    }

    fileprivate var emailField: String { self == .mufc ? "email" : "has-login-email" }
    fileprivate var passwordField: String { self == .mufc ? "password" : "has-login-password" }
    fileprivate var formID: String { self == .mufc ? "login-form" : "has-login-form" }
    fileprivate var statusSelector: String { self == .mufc ? ".login-status" : "#has-login-status" }
}

@MainActor
final class NativeLoginModel: ObservableObject {
    let kind: LoginKind
    @Published var email = ""
    @Published var password = ""
    @Published var showsPassword = false
    @Published var status = ""
    @Published var statusIsError = false
    @Published var busy = false
    /// The page opened its own dialog (account choice after sign-in): show the web page.
    @Published var webDialogOpen = false
    let faceIDName: String? = ProcessInfo.processInfo.environment["MUFC_SHOT"] == "login" ? "Face ID" : FaceIDLogin.savedEmail != nil ? FaceIDLogin.biometryName : nil
    private weak var nav: WebNavigator?
    private var watch: Task<Void, Never>?

    init(kind: LoginKind, nav: WebNavigator) {
        self.kind = kind
        self.nav = nav
        status = kind == .mufc ? "Ready to sign in." : ""
    }

    private static func js(_ text: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [text])) ?? Data("[\"\"]".utf8)
        let array = String(data: data, encoding: .utf8) ?? "[\"\"]"
        return String(array.dropFirst().dropLast())
    }

    func submit() {
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy else { return }
        guard !address.isEmpty, !password.isEmpty else {
            show(kind == .mufc ? "Enter your email and password." : "Enter your email and password.", error: true)
            return
        }
        signIn(email: address, password: password)
    }

    func faceID() {
        guard !busy else { return }
        busy = true
        Task.detached(priority: .userInitiated) {
            let result = FaceIDLogin.read()
            await MainActor.run {
                self.busy = false
                switch result {
                case .success(let email, let password):
                    self.email = email
                    self.password = password
                    self.signIn(email: email, password: password)
                case .cancelled: break
                case .missing: self.show("Saved login was removed. Please sign in with your password.", error: true)
                case .failed: self.show("Face ID login failed. Please sign in with your password.", error: true)
                }
            }
        }
    }

    /// The automatic Face ID prompt, once per app launch, as the web page used to do.
    func autoPrompt() {
        guard ProcessInfo.processInfo.environment["MUFC_SHOT"] == nil, kind == .mufc, faceIDName != nil, !MUFCAuthPlugin.autoPrompted else { return }
        MUFCAuthPlugin.autoPrompted = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self = self, UIApplication.shared.applicationState == .active else { return }
            self.faceID()
        }
    }

    private func show(_ text: String, error: Bool) {
        status = text
        statusIsError = error
    }

    private func signIn(email: String, password: String) {
        guard let nav = nav else { return }
        busy = true
        show("Signing in...", error: false)
        let source = """
        (function(){
          var f=document.getElementById(\(Self.js(kind.formID))),e=document.getElementById(\(Self.js(kind.emailField))),p=document.getElementById(\(Self.js(kind.passwordField)));
          if(!f||!e||!p)return 'missing';
          e.value=\(Self.js(email));p.value=\(Self.js(password));
          e.dispatchEvent(new Event('input',{bubbles:true}));p.dispatchEvent(new Event('input',{bubbles:true}));
          var s=f.querySelector('button[type="submit"]');if(s&&s.disabled)return 'busy';
          if(f.requestSubmit)f.requestSubmit();else f.submit();return 'ok';
        })()
        """
        Task {
            let result = await nav.evaluateOnPage(source) as? String
            if result != "ok" {
                busy = false
                show(result == "busy" ? "Still connecting. Please try again in a moment." : "The sign-in page is still loading. Please try again.", error: true)
                return
            }
            follow()
        }
    }

    /// Shows the page's own status line while it signs in; the app leaves this page by itself
    /// when sign-in succeeds.
    private func follow() {
        watch?.cancel()
        let selector = Self.js(kind.statusSelector)
        watch = Task { [weak self] in
            var settled = 0
            for _ in 0..<120 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self = self, !Task.isCancelled, let nav = self.nav else { return }
                let source = "(function(){var s=document.querySelector(\(selector));var d=document.querySelector('dialog[open]');var b=document.querySelector('button[type=\"submit\"]');return JSON.stringify({t:s?s.textContent.trim():'',info:s?s.classList.contains('is-info'):true,err:s?/error|danger|invalid/i.test(s.className):false,dialog:!!d,busy:!!(b&&b.disabled)});})()"
                guard let json = await nav.evaluateOnPage(source) as? String,
                      let object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else { continue }
                let text = object["t"] as? String ?? ""
                let failed = self.kind == .mufc ? !(object["info"] as? Bool ?? true) : (object["err"] as? Bool ?? false)
                self.webDialogOpen = object["dialog"] as? Bool ?? false
                if !text.isEmpty { self.show(text, error: failed) }
                if self.webDialogOpen { self.busy = false; continue }
                if failed { self.busy = false; return }
                if !(object["busy"] as? Bool ?? false) { settled += 1 } else { settled = 0 }
                if settled >= 8 { self.busy = false; return }
            }
            self?.busy = false
        }
    }
}

struct NativeLoginView: View {
    @StateObject private var model: NativeLoginModel

    init(kind: LoginKind, nav: WebNavigator) {
        _model = StateObject(wrappedValue: NativeLoginModel(kind: kind, nav: nav))
    }

    var body: some View {
        Group {
            if model.kind == .mufc { MUFCLoginScreen(model: model) } else { HASLoginScreen(model: model) }
        }
        .opacity(model.webDialogOpen ? 0 : 1)
        .allowsHitTesting(!model.webDialogOpen)
        .onAppear { model.autoPrompt() }
    }
}

// MARK: - MUFC login (login.html)

/// The MUFC sign-in page over a sea of clouds: the MUFC logo with its swoosh, glass fields,
/// a light-blue Login button and a glass Face ID button.
private struct MUFCLoginScreen: View {
    @ObservedObject var model: NativeLoginModel
    @FocusState private var focus: Int?
    /// The whole screen, which stays the same when the keyboard opens.
    @State private var screen: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            // The design is 851 × 1848: sizes follow the width of the screen, and the logo starts
            // at the same part of its height.
            let scale = min(geo.size.width, 460) / 851
            ScrollView {
                form(scale)
                    .frame(width: 741 * scale)
                    .frame(maxWidth: .infinity)
                    .padding(.top, max(20, screen.height * 438 / 1848 - geo.safeAreaInsets.top))
                    .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(
            GeometryReader { g in
                MUFCLoginBackground()
                    .onAppear { screen = g.size; if ProcessInfo.processInfo.environment["MUFC_SHOT"] == "login-typing" { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { focus = 1 } } }
                    .onChange(of: g.size) { screen = $0 }
            }
            .ignoresSafeArea()
        )
        .environment(\.colorScheme, .dark)
    }

    private func form(_ scale: CGFloat) -> some View {
        let height = max(48, 105 * scale)
        return VStack(spacing: 0) {
            MUFCLoginLogo(scale: scale)
            Text("Internal Access Only")
                .font(.system(size: 31 * scale, weight: .medium))
                .tracking(5 * scale)
                .foregroundColor(.css(0xa0c8ef))
                .lineLimit(1)
                .frame(height: 40 * scale)
                .padding(.top, 48 * scale)
                .padding(.bottom, 87 * scale)
            field("Email", text: $model.email, secure: false, tag: 0, scale: scale)
                .textContentType(.username)
                .keyboardType(.emailAddress)
                .frame(height: height)
                .background(LoginGlass(sweepTop: 0.93, sweepBottom: 0.66, focused: focus == 0))
                .padding(.bottom, 31 * scale)
            ZStack(alignment: .trailing) {
                field("Password", text: $model.password, secure: !model.showsPassword, tag: 1, scale: scale)
                    .textContentType(.password)
                Button { model.showsPassword.toggle() } label: {
                    Image(systemName: model.showsPassword ? "eye.slash" : "eye")
                        .font(.system(size: 35 * scale, weight: .semibold))
                        .foregroundColor(.css(0xf3f9ff))
                        .frame(width: 108 * scale, height: height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.showsPassword ? "Hide password" : "Show password")
            }
            .frame(height: height)
            .background(LoginGlass(sweepTop: 0.885, sweepBottom: 0.62, focused: focus == 1))
            .padding(.bottom, 41 * scale)
            Button(action: { focus = nil; model.submit() }) {
                ZStack {
                    if model.busy { ProgressView().tint(.css(0x061a3a)) } else { Text("Login") }
                    Image(systemName: "arrow.right")
                        .font(.system(size: 37 * scale, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.trailing, 47 * scale)
                }
                .font(.system(size: 37 * scale, weight: .bold))
                .foregroundColor(.css(0x061a3a))
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .background(LoginButtonGlass())
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.busy)
            if let name = model.faceIDName {
                Button(action: { focus = nil; model.faceID() }) {
                    HStack(spacing: 38 * scale) {
                        Image(systemName: name == "Touch ID" ? "touchid" : "faceid")
                            .font(.system(size: 45 * scale, weight: .medium))
                        Text(name == "Touch ID" ? "Sign in with Touch ID" : "Sign in with Face ID")
                            .font(.system(size: 35 * scale, weight: .bold))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: height)
                    .background(LoginGlass(sweepTop: 1.04, sweepBottom: 0.72, focused: false))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.busy)
                .padding(.top, 31 * scale)
            }
            Text(model.status)
                .font(.system(size: max(14, 29 * scale)))
                .foregroundColor(model.statusIsError ? .css(0xff9a9a) : .css(0xb9d0e6))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 45 * scale)
        }
    }

    @ViewBuilder
    private func field(_ placeholder: String, text: Binding<String>, secure: Bool, tag: Int, scale: CGFloat) -> some View {
        let prompt = Text(placeholder).foregroundColor(.css(0xb4cfe6))
        Group {
            if secure {
                SecureField("", text: text, prompt: prompt)
            } else {
                TextField("", text: text, prompt: prompt)
            }
        }
        .focused($focus, equals: tag)
        .submitLabel(tag == 0 ? .next : .go)
        .onSubmit { if tag == 0 { focus = 1 } else { focus = nil; model.submit() } }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .font(.system(size: max(16, 32 * scale), weight: .medium))
        .foregroundColor(.white)
        .padding(.leading, 39 * scale)
        .padding(.trailing, tag == 1 ? 108 * scale : 39 * scale)
        .frame(maxHeight: .infinity)
    }
}

/// The part of a glass plate left of a light sweep, which runs from the top edge at `top` down
/// and to the left to the bottom edge at `bottom` (parts of the width).
private struct LoginSweep: Shape {
    let top: CGFloat
    let bottom: CGFloat

    func path(in r: CGRect) -> Path {
        var path = Path()
        path.move(to: .zero)
        path.addLine(to: CGPoint(x: top * r.width, y: 0))
        path.addCurve(to: CGPoint(x: bottom * r.width, y: r.height),
                      control1: CGPoint(x: (top - 0.07) * r.width, y: r.height * 0.42),
                      control2: CGPoint(x: (bottom + 0.1) * r.width, y: r.height * 0.7))
        path.addLine(to: CGPoint(x: 0, y: r.height))
        path.closeSubpath()
        return path
    }
}

/// The dark glass of the fields and the Face ID button. The clouds show through it.
private struct LoginGlass: View {
    let sweepTop: CGFloat
    let sweepBottom: CGFloat
    let focused: Bool

    var body: some View {
        GeometryReader { g in
            let shape = RoundedRectangle(cornerRadius: g.size.height * 0.31, style: .continuous)
            ZStack {
                LinearGradient(stops: [
                    .init(color: .css(0x8fc0e0, 0.24), location: 0), .init(color: .css(0x6da3c8, 0.15), location: 0.3),
                    .init(color: .css(0x6da3c8, 0.14), location: 0.7), .init(color: .css(0x86b8da, 0.2), location: 1)
                ], startPoint: .top, endPoint: .bottom)
                // Light in the top left corner.
                RadialGradient(colors: [.css(0xc4e2f5, 0.22), .css(0xc4e2f5, 0)], center: .topLeading,
                               startRadius: 0, endRadius: g.size.height * 1.3)
                LoginSweep(top: sweepTop, bottom: sweepBottom)
                    .fill(RadialGradient(stops: [
                        .init(color: .css(0xc9e8fa, 0.42), location: 0), .init(color: .css(0x9fd0ee, 0.2), location: 0.4),
                        .init(color: .css(0x9fd0ee, 0), location: 1)
                    ], center: UnitPoint(x: min(sweepTop, 0.98), y: 0), startRadius: 0, endRadius: g.size.width * 0.5))
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(LinearGradient(stops: [
                .init(color: .css(0xc6e2f3, focused ? 1 : 0.62), location: 0), .init(color: .css(0x9cc4de, focused ? 0.95 : 0.36), location: 0.5),
                .init(color: .css(0xa9d0ea, focused ? 1 : 0.46), location: 1)
            ], startPoint: .top, endPoint: .bottom), lineWidth: focused ? 1.4 : 1))
        }
        .allowsHitTesting(false)
    }
}

/// The light-blue glass of the Login button, with its glow.
private struct LoginButtonGlass: View {
    var body: some View {
        GeometryReader { g in
            let shape = RoundedRectangle(cornerRadius: g.size.height * 0.31, style: .continuous)
            ZStack {
                LinearGradient(stops: [
                    .init(color: .css(0xb8e8fd), location: 0), .init(color: .css(0x98d2f2), location: 0.3),
                    .init(color: .css(0x7dbfe8), location: 0.65), .init(color: .css(0x74b8e4), location: 1)
                ], startPoint: .top, endPoint: .bottom)
                // The sheen over the left end.
                Path { path in
                    path.move(to: .zero)
                    path.addLine(to: CGPoint(x: g.size.width * 0.36, y: 0))
                    path.addCurve(to: CGPoint(x: 0, y: g.size.height * 0.78),
                                  control1: CGPoint(x: g.size.width * 0.24, y: g.size.height * 0.26),
                                  control2: CGPoint(x: g.size.width * 0.08, y: g.size.height * 0.44))
                    path.closeSubpath()
                }
                .fill(LinearGradient(colors: [.css(0xe4ffff, 0.62), .css(0xc4eeff, 0.2)], startPoint: .top, endPoint: .bottom))
                RadialGradient(colors: [.css(0xf0ffff, 0.85), .css(0xd8faff, 0)], center: UnitPoint(x: 0.86, y: 0),
                               startRadius: 0, endRadius: g.size.width * 0.24)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(LinearGradient(colors: [.css(0xeafcff), .css(0xb4e6fc, 0.9)],
                                                       startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .shadow(color: .css(0x4fa9e0, 0.45), radius: 12)
        }
        .allowsHitTesting(false)
    }
}

/// The italic MUFC word mark with the blue swoosh over it.
private struct MUFCLoginLogo: View {
    let scale: CGFloat

    var body: some View {
        ZStack(alignment: .top) {
            Image("LoginSwoosh")
                .resizable()
                .aspectRatio(1626.0 / 221.0, contentMode: .fit)
                .frame(width: 278 * scale)
                .offset(x: 31 * scale)
            Text("MUFC")
                .font(.system(size: 109 * scale, weight: .black))
                .italic()
                .foregroundColor(.white)
                .fixedSize()
                .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                .frame(height: 77 * scale)
                .offset(y: 60 * scale)
        }
        .frame(height: 137 * scale, alignment: .top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("MUFC")
    }
}

/// The login background picture (sunlight over a sea of clouds), filling the screen.
private struct MUFCLoginBackground: View {
    var body: some View {
        GeometryReader { g in
            ZStack {
                Color.css(0x001d3a)
                Image("LoginBackground")
                    .resizable()
                    .scaledToFill()
                    .frame(width: g.size.width, height: g.size.height)
            }
            .frame(width: g.size.width, height: g.size.height)
            .clipped()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - HAS login (has-login.html)

private struct HASLoginScreen: View {
    @ObservedObject var model: NativeLoginModel
    @FocusState private var focus: Int?
    private let ink = Color.css(0x16233d)
    private let muted = Color.css(0x516180)

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                HStack {
                    AsyncImage(url: URL(string: AppScope.site + "/assets/hallmark-company-login.jpg")) { image in
                        image.resizable().scaledToFit()
                    } placeholder: { Color.clear }
                    .frame(height: 62)
                    .accessibilityLabel("Hallmark Aviation Services")
                    Spacer()
                    Text("EMPLOYEE PORTAL").font(.system(size: 8, weight: .bold)).tracking(0.64).foregroundColor(muted)
                }
                .padding(.horizontal, 20)
                .frame(height: 95)
                .overlay(alignment: .bottom) { Rectangle().fill(Color.css(0xe9ebf0)).frame(height: 1) }
                VStack(alignment: .leading, spacing: 18) {
                    AsyncImage(url: URL(string: AppScope.site + "/assets/has-login-ground-staff-3d.png")) { image in
                        image.resizable().scaledToFit()
                    } placeholder: { Color.clear.frame(height: 220) }
                    .frame(maxWidth: .infinity)
                    .frame(height: 230)
                    .accessibilityLabel("Two welcoming 3D ground handling employees wearing company uniforms")
                    Text("Providing Peace of Mind.")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundColor(ink)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 22)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LinearGradient(colors: [.white, .css(0xf5f7fa)], startPoint: .topLeading, endPoint: .bottomTrailing))
                form
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.white.ignoresSafeArea())
        .environment(\.colorScheme, .light)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("WELCOME TO HALLMARK").font(.system(size: 10, weight: .bold)).tracking(1.9).foregroundColor(muted)
            Text("Sign in").font(.system(size: 30, weight: .semibold)).foregroundColor(ink).padding(.top, 10).padding(.bottom, 22)
            label("Email address")
            input("Enter your sign-in email", text: $model.email, secure: false, tag: 0)
                .textContentType(.username)
                .keyboardType(.emailAddress)
                .padding(.bottom, 18)
            label("Password")
            ZStack(alignment: .trailing) {
                input("Enter your password", text: $model.password, secure: !model.showsPassword, tag: 1)
                    .textContentType(.password)
                Button(model.showsPassword ? "Hide" : "Show") { model.showsPassword.toggle() }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(ink)
                    .padding(.trailing, 16)
                    .accessibilityLabel(model.showsPassword ? "Hide password" : "Show password")
            }
            .padding(.bottom, 24)
            Button(action: { focus = nil; model.submit() }) {
                HStack {
                    if model.busy { ProgressView().tint(.white) } else { Text("Sign in") }
                    Spacer()
                    Image(systemName: "arrow.right").font(.system(size: 14, weight: .semibold))
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 20)
                .frame(height: 53)
                .background(Color.css(0x11244b))
                .clipShape(RoundedRectangle(cornerRadius: 9))
            }
            .buttonStyle(.plain)
            .disabled(model.busy)
            if !model.status.isEmpty {
                Text(model.status)
                    .font(.system(size: 12))
                    .foregroundColor(model.statusIsError ? .css(0xc0392b) : .css(0x4e5d7a))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 28)
        .padding(.bottom, 40)
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .semibold)).foregroundColor(ink).padding(.bottom, 8)
    }

    @ViewBuilder
    private func input(_ placeholder: String, text: Binding<String>, secure: Bool, tag: Int) -> some View {
        Group {
            if secure {
                SecureField("", text: text, prompt: Text(placeholder).foregroundColor(.css(0x8a94a6)))
            } else {
                TextField("", text: text, prompt: Text(placeholder).foregroundColor(.css(0x8a94a6)))
            }
        }
        .focused($focus, equals: tag)
        .submitLabel(tag == 0 ? .next : .go)
        .onSubmit { if tag == 0 { focus = 1 } else { focus = nil; model.submit() } }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .font(.system(size: 14))
        .foregroundColor(ink)
        .padding(.leading, 16)
        .padding(.trailing, tag == 1 ? 64 : 16)
        .frame(height: 52)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(focus == tag ? Color.css(0x11244b) : Color.css(0xdadee5), lineWidth: 1))
    }
}
