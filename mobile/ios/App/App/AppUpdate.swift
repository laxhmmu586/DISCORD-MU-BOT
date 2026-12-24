import UIKit

/// When the app is opened and the App Store has a newer version, says so and offers to open the
/// App Store page. The version comes from Apple's public lookup, so a new release needs no change
/// here or on the server; Apple can take some hours to list it there. Later: asked again after a day.
@MainActor
final class AppUpdate {
    static let shared = AppUpdate()

    private struct Lookup: Decodable {
        struct Item: Decodable {
            let trackId: Int
            let version: String
            let minimumOsVersion: String?
        }
        let results: [Item]
    }

    private static let laterKey = "mufc.update.later"
    private static let askEvery: TimeInterval = 24 * 3600
    private static let checkEvery: TimeInterval = 3600

    private var checking = false
    private var checkedAt: Date?

    /// Safe to call often: each time the app comes to the front and when a first page is shown.
    func check() {
        guard !checking, NativeAuth.shared.hasSession,
              checkedAt.map({ Date().timeIntervalSince($0) >= Self.checkEvery }) ?? true,
              UserDefaults.standard.object(forKey: Self.laterKey).flatMap({ $0 as? Date })
                .map({ Date().timeIntervalSince($0) >= Self.askEvery }) ?? true else { return }
        checking = true
        Task {
            defer { checking = false }
            guard let item = await latest() else { return }
            guard Self.isNewer(item.version, than: Self.installed), Self.runsHere(item) else {
                checkedAt = Date()
                return
            }
            guard await NativePushCenter.shared.readyToAsk(), offer(item) else { return }
            checkedAt = Date()
        }
    }

    private static var installed: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    private static func isNewer(_ version: String, than other: String) -> Bool {
        // Part by part, so 1.0 and 1.0.0 are the same version.
        let new = version.split(separator: ".").map { Int($0) ?? 0 }
        let old = other.split(separator: ".").map { Int($0) ?? 0 }
        guard !old.isEmpty else { return false }
        for index in 0..<max(new.count, old.count) {
            let a = index < new.count ? new[index] : 0, b = index < old.count ? old[index] : 0
            if a != b { return a > b }
        }
        return false
    }

    private static func runsHere(_ item: Lookup.Item) -> Bool {
        guard let minimum = item.minimumOsVersion else { return true }
        return !isNewer(minimum, than: UIDevice.current.systemVersion)
    }

    private func latest() async -> Lookup.Item? {
        guard let bundle = Bundle.main.bundleIdentifier,
              let url = URL(string: "https://itunes.apple.com/lookup?country=us&bundleId=\(bundle)") else { return nil }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(Lookup.self, from: data).results.first
    }

    /// True once the question is on screen.
    private func offer(_ item: Lookup.Item) -> Bool {
        guard let top = WebNavigator.topViewController() else { return false }
        // In the iPhone's own language: Chinese, or English for every other one.
        let chinese = Locale.preferredLanguages.first?.hasPrefix("zh") ?? false
        let alert = UIAlertController(title: chinese ? "有新版本" : "Update Available",
                                      message: chinese
                                        ? "MUFC \(item.version) 已发布，你现在用的是 \(Self.installed)。"
                                        : "MUFC \(item.version) is out. You have \(Self.installed).",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: chinese ? "以后再说" : "Later", style: .cancel) { _ in
            UserDefaults.standard.set(Date(), forKey: Self.laterKey)
        })
        let update = UIAlertAction(title: chinese ? "去更新" : "Update", style: .default) { _ in
            guard let url = URL(string: "https://apps.apple.com/app/id\(item.trackId)") else { return }
            UIApplication.shared.open(url)
        }
        alert.addAction(update)
        alert.preferredAction = update
        top.present(alert, animated: true)
        return alert.presentingViewController != nil
    }
}
