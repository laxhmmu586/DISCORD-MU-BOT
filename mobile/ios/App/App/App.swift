import SwiftUI
import Capacitor
import LocalAuthentication

@main
struct CapacitorApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var appLock = AppLock()

    var body: some Scene {
        WindowGroup {
            ZStack {
                CapacitorView()
                    .ignoresSafeArea()
                    .onOpenURL { url in
                        SceneDelegateProxy.shared.handle(openURL: url)
                    }
                    .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                        SceneDelegateProxy.shared.handle(userActivity: activity)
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
