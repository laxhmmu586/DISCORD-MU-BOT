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

private struct MUFCLoginScreen: View {
    @ObservedObject var model: NativeLoginModel
    @FocusState private var focus: Int?

    var body: some View {
        ZStack {
            LinearGradient(stops: [.init(color: .css(0x01050b), location: 0), .init(color: .css(0x061939), location: 0.65),
                                   .init(color: .css(0x031127), location: 1)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            GeometryReader { geo in
                AsyncImage(url: URL(string: AppScope.site + "/assets/flights-griffith-stone-terrace.webp")) { image in
                    image.resizable().scaledToFill()
                } placeholder: { Color.clear }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
                .overlay(LinearGradient(colors: [.css(0x01050b, 0.72), .css(0x061939, 0.45), .css(0x031127, 0.8)],
                                        startPoint: .top, endPoint: .bottom))
            }
            .ignoresSafeArea()
            ScrollView {
                card
                    .padding(.horizontal, 24)
                    .padding(.top, 80)
                    .padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .environment(\.colorScheme, .dark)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "airplane")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundColor(.css(0x3e9fff))
                Text("MUFC")
                    .font(.system(size: 30, weight: .bold))
                    .tracking(4)
                    .foregroundColor(.css(0xf3f7fb))
            }
            Text("Internal Access Only")
                .font(.system(size: 12, weight: .heavy))
                .tracking(1)
                .foregroundColor(.css(0xa2b9d3))
                .padding(.top, 12)
                .padding(.bottom, 30)
            field(placeholder: "Email", text: $model.email, secure: false, tag: 0)
                .textContentType(.username)
                .keyboardType(.emailAddress)
                .padding(.bottom, 14)
            ZStack(alignment: .trailing) {
                field(placeholder: "Password", text: $model.password, secure: !model.showsPassword, tag: 1)
                    .textContentType(.password)
                Button { model.showsPassword.toggle() } label: {
                    Image(systemName: model.showsPassword ? "eye.slash" : "eye")
                        .font(.system(size: 15))
                        .foregroundColor(.css(0x91a7bd))
                        .frame(width: 44, height: 46)
                }
                .accessibilityLabel(model.showsPassword ? "Hide password" : "Show password")
            }
            .padding(.bottom, 22)
            Button(action: { focus = nil; model.submit() }) {
                HStack {
                    Spacer().frame(width: 20)
                    Spacer()
                    if model.busy { ProgressView().tint(.white) } else { Text("Login") }
                    Spacer()
                    Image(systemName: "arrow.right").font(.system(size: 15, weight: .bold)).frame(width: 20)
                }
                .font(.system(size: 13, weight: .black))
                .foregroundColor(.white)
                .padding(.horizontal, 18)
                .frame(height: 46)
                .background(LinearGradient(colors: [.css(0x3376ff), .css(0x245fe6)], startPoint: .top, endPoint: .bottom))
                .clipShape(RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)
            .disabled(model.busy)
            if let name = model.faceIDName {
                Button(action: { focus = nil; model.faceID() }) {
                    HStack(spacing: 10) {
                        Image(systemName: name == "Touch ID" ? "touchid" : "faceid").font(.system(size: 20))
                        Text(name == "Touch ID" ? "Sign in with Touch ID" : "Sign in with Face ID")
                    }
                    .font(.system(size: 13, weight: .black))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(LinearGradient(colors: [.css(0x3376ff), .css(0x245fe6)], startPoint: .top, endPoint: .bottom))
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .disabled(model.busy)
                .padding(.top, 12)
            }
            Text(model.status)
                .font(.system(size: 12))
                .foregroundColor(model.statusIsError ? .css(0xff8a8a) : .css(0x98a8b8))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 18)
            Rectangle().fill(Color.css(0x74b5e7, 0.18)).frame(height: 1).padding(.top, 34)
            HStack(alignment: .center, spacing: 16) {
                Text("MUFC").font(.system(size: 28, weight: .bold)).tracking(2).foregroundColor(.css(0x28496c))
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(["OPERATION", "SAFETY", "EFFICIENCY", "TEAMWORK"], id: \.self) {
                        Text($0).font(.system(size: 8, weight: .semibold)).tracking(1.5).foregroundColor(.css(0x52728f))
                    }
                }
            }
            .padding(.top, 24)
            .accessibilityHidden(true)
        }
        .padding(EdgeInsets(top: 48, leading: 28, bottom: 40, trailing: 28))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [.css(0x031127, 0.8), .css(0x05172d, 0.66)], startPoint: .topLeading, endPoint: .bottomTrailing)
                .background(.ultraThinMaterial)
        )
        .overlay(alignment: .leading) {
            // The glowing accent line down the card's left side.
            LinearGradient(colors: [.css(0x3e9fff, 0), .css(0x3e9fff), .css(0x3e9fff, 0)], startPoint: .top, endPoint: .bottom)
                .frame(width: 2)
                .shadow(color: .css(0x318cff, 0.6), radius: 6)
                .padding(.vertical, 24)
                .padding(.leading, 6)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.css(0x74b5e7, 0.27), lineWidth: 1))
        .shadow(color: .black.opacity(0.4), radius: 45, x: 25, y: 0)
    }

    @ViewBuilder
    private func field(placeholder: String, text: Binding<String>, secure: Bool, tag: Int) -> some View {
        Group {
            if secure {
                SecureField("", text: text, prompt: Text(placeholder).foregroundColor(.css(0x91a7bd)))
            } else {
                TextField("", text: text, prompt: Text(placeholder).foregroundColor(.css(0x91a7bd)))
            }
        }
        .focused($focus, equals: tag)
        .submitLabel(tag == 0 ? .next : .go)
        .onSubmit { if tag == 0 { focus = 1 } else { focus = nil; model.submit() } }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .font(.system(size: 12))
        .foregroundColor(.css(0xf1f8ff))
        .padding(.leading, 14)
        .padding(.trailing, tag == 1 ? 44 : 14)
        .frame(height: 46)
        .background(LinearGradient(colors: [.css(0x10304c, 0.63), .css(0x142946, 0.63)], startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5)
            .stroke(focus == tag ? Color.css(0x4daaff) : Color.css(0x6b9bc4, 0.25), lineWidth: 1))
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
