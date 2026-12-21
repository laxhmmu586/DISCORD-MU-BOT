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
    let faceIDName: String? = FaceIDLogin.savedEmail != nil ? FaceIDLogin.biometryName : nil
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
        guard kind == .mufc, faceIDName != nil, !MUFCAuthPlugin.autoPrompted else { return }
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

/// The MUFC sign-in page: deep blue with glowing light arcs, the MUFC logo with its swoosh,
/// rounded glass fields, a light-blue Login pill and an outlined Face ID button.
private struct MUFCLoginScreen: View {
    @ObservedObject var model: NativeLoginModel
    @FocusState private var focus: Int?

    var body: some View {
        ZStack {
            MUFCLoginBackground().ignoresSafeArea()
            GeometryReader { geo in
                ScrollView {
                    form
                        .padding(.horizontal, 28)
                        .frame(maxWidth: 460)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: geo.size.height * 0.92)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private var form: some View {
        VStack(spacing: 0) {
            MUFCLoginLogo()
                .padding(.bottom, 14)
            Text("Internal Access Only")
                .font(.system(size: 17, weight: .medium))
                .tracking(2)
                .foregroundColor(.css(0x9fd3f5))
                .padding(.bottom, 40)
            field(placeholder: "Email", text: $model.email, secure: false, tag: 0)
                .textContentType(.username)
                .keyboardType(.emailAddress)
                .padding(.bottom, 16)
            ZStack(alignment: .trailing) {
                field(placeholder: "Password", text: $model.password, secure: !model.showsPassword, tag: 1)
                    .textContentType(.password)
                Button { model.showsPassword.toggle() } label: {
                    Image(systemName: model.showsPassword ? "eye.slash" : "eye")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundColor(.css(0xe6f2fb))
                        .frame(width: 54, height: 54)
                }
                .accessibilityLabel(model.showsPassword ? "Hide password" : "Show password")
            }
            .padding(.bottom, 22)
            Button(action: { focus = nil; model.submit() }) {
                pillLabel {
                    if model.busy { ProgressView().tint(.css(0x0b2540)) } else { Text("Login") }
                }
                .foregroundColor(.css(0x0b2540))
                .background(LinearGradient(colors: [.css(0xd9f0ff), .css(0x9fd1f4)], startPoint: .top, endPoint: .bottom))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: .css(0x7cc4f2, 0.35), radius: 14)
            }
            .buttonStyle(.plain)
            .disabled(model.busy)
            if let name = model.faceIDName {
                Button(action: { focus = nil; model.faceID() }) {
                    pillLabel {
                        HStack(spacing: 14) {
                            Image(systemName: name == "Touch ID" ? "touchid" : "faceid").font(.system(size: 22, weight: .regular))
                            Text(name == "Touch ID" ? "Sign in with Touch ID" : "Sign in with Face ID")
                        }
                    }
                    .foregroundColor(.white)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.css(0xbfe2f7, 0.35), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(model.busy)
                .padding(.top, 16)
            }
            Text(model.status)
                .font(.system(size: 15))
                .foregroundColor(model.statusIsError ? .css(0xff8a8a) : .css(0xd3e3ef))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 26)
        }
    }

    /// A full-width pill with the label centred and an arrow at the right edge.
    private func pillLabel<Label: View>(@ViewBuilder _ label: () -> Label) -> some View {
        ZStack {
            label()
            HStack {
                Spacer()
                Image(systemName: "arrow.right").font(.system(size: 19, weight: .semibold))
            }
            .padding(.trailing, 22)
        }
        .font(.system(size: 19, weight: .bold))
        .frame(maxWidth: .infinity)
        .frame(height: 54)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func field(placeholder: String, text: Binding<String>, secure: Bool, tag: Int) -> some View {
        Group {
            if secure {
                SecureField("", text: text, prompt: Text(placeholder).foregroundColor(.css(0xc3d4e1)))
            } else {
                TextField("", text: text, prompt: Text(placeholder).foregroundColor(.css(0xc3d4e1)))
            }
        }
        .focused($focus, equals: tag)
        .submitLabel(tag == 0 ? .next : .go)
        .onSubmit { if tag == 0 { focus = 1 } else { focus = nil; model.submit() } }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .font(.system(size: 17))
        .foregroundColor(.white)
        .padding(.leading, 20)
        .padding(.trailing, tag == 1 ? 54 : 20)
        .frame(height: 54)
        .background(Color.css(0x2a4a62, 0.45))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(focus == tag ? Color.css(0x9fd3f5, 0.8) : Color.css(0xa9c6db, 0.3), lineWidth: 1))
    }
}

/// The italic MUFC word mark with the blue swoosh over it.
private struct MUFCLoginLogo: View {
    var body: some View {
        VStack(spacing: -4) {
            MUFCSwoosh()
                .fill(LinearGradient(colors: [.css(0x1f6fd6), .css(0x3fa2ff), .css(0x8fd0ff)], startPoint: .leading, endPoint: .trailing))
                .frame(width: 210, height: 22)
                .offset(x: 20)
                .shadow(color: .css(0x3fa2ff, 0.6), radius: 6)
            Text("MUFC")
                .font(.system(size: 66, weight: .black))
                .italic()
                .foregroundColor(.white)
                .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("MUFC")
    }
}

/// A thin crescent: thick in the middle, pointed at both ends.
private struct MUFCSwoosh: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.maxY * 0.55), control: CGPoint(x: r.width * 0.45, y: r.minY - r.height * 0.35))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY), control: CGPoint(x: r.width * 0.45, y: r.minY + r.height * 0.35))
        p.closeSubpath()
        return p
    }
}

/// Deep blue with glowing light arcs at the top, the right side and the bottom.
private struct MUFCLoginBackground: View {
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                LinearGradient(stops: [.init(color: .css(0x0a2135), location: 0), .init(color: .css(0x0c2f47), location: 0.45),
                                       .init(color: .css(0x0b3550), location: 0.8), .init(color: .css(0x0d4a6c), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [.css(0x48c6f5, 0.55), .clear], center: UnitPoint(x: 0.5, y: 1.02), startRadius: 0, endRadius: h * 0.32)
                // Top arc: dips from the left edge and sweeps up to the top right.
                glow(Path { p in
                    p.move(to: CGPoint(x: -w * 0.1, y: h * 0.1))
                    p.addQuadCurve(to: CGPoint(x: w * 1.05, y: h * 0.13), control: CGPoint(x: w * 0.35, y: h * 0.37))
                }, width: 2, color: .css(0x7fd6ff))
                // Faint curve down the right side.
                glow(Path { p in
                    p.move(to: CGPoint(x: w * 1.05, y: h * 0.2))
                    p.addQuadCurve(to: CGPoint(x: w * 0.72, y: h * 0.6), control: CGPoint(x: w * 0.98, y: h * 0.42))
                }, width: 1.2, color: .css(0x5fb8e8, 0.55))
                // Bottom: two arcs rising from the lower left to the right.
                glow(Path { p in
                    p.move(to: CGPoint(x: -w * 0.05, y: h * 0.93))
                    p.addQuadCurve(to: CGPoint(x: w * 1.05, y: h * 0.74), control: CGPoint(x: w * 0.45, y: h * 0.78))
                }, width: 1.6, color: .css(0x8fe0ff))
                glow(Path { p in
                    p.move(to: CGPoint(x: -w * 0.05, y: h * 0.97))
                    p.addQuadCurve(to: CGPoint(x: w * 1.05, y: h * 0.87), control: CGPoint(x: w * 0.5, y: h * 0.8))
                }, width: 1.2, color: .css(0x6fcff7, 0.8))
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .allowsHitTesting(false)
    }

    private func glow(_ path: Path, width: CGFloat, color: Color) -> some View {
        ZStack {
            path.stroke(color.opacity(0.35), lineWidth: width * 14).blur(radius: 18)
            path.stroke(color.opacity(0.6), lineWidth: width * 4).blur(radius: 5)
            path.stroke(color, lineWidth: width)
        }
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
