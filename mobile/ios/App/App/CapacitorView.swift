import SwiftUI
import WebKit
import Capacitor

public struct CapacitorView: UIViewControllerRepresentable {
    public func makeUIViewController(context: Context) -> CAPBridgeViewController {
        MUFCBridgeViewController()
    }

    public func updateUIViewController(_ vc: CAPBridgeViewController, context: Context) {}
}

/// Pages of mufcapp.net that are not part of the iOS app.
/// Web-only: LBS (Lake Baggage System, /cbs.html), the flight preparation
/// dashboard (/index.html, Operations Overview), Report (/report.html,
/// /mufc-report.html), and the desktop-only DA and Notes pages.
enum AppScope {
    static let excludedPaths = try! NSRegularExpression(
        pattern: "^/(?:public/)*(?:cbs|lbs|index|reports?|mufc-report|notes|da|da-report)(?:\\.html)?/?$",
        options: [.caseInsensitive]
    )

    /// Where the app goes instead of an excluded page.
    static let homeURL = URL(string: "https://www.mufcapp.net/flights.html")!

    static func isExcluded(_ url: URL?) -> Bool {
        guard let url = url, let host = url.host?.lowercased(),
              host == "www.mufcapp.net" || host == "mufcapp.net" else { return false }
        let path = url.path.isEmpty ? "/" : url.path
        return excludedPaths.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)) != nil
    }

    /// Hides every link to an excluded page before the page is drawn.
    static let hideLinksScript = """
    (function () {
      var css = 'a[href$="cbs.html"],a[href*="cbs.html?"],a[href*="cbs.html#"],a[href="/cbs"],a[href="cbs"],' +
                'a[href$="lbs.html"],a[href$="/index.html"],a[href="index.html"],a[href*="index.html#"],a[href*="index.html?"],' +
                'a[href^="/report.html"],a[href^="report.html"],a[href^="/mufc-report.html"],a[href^="/notes"],a[href^="/da-report"],' +
                '#cbs-nav-link,#mobile-cbs-nav-link,#report-nav-link,#mobile-report-nav-link{display:none!important}';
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

final class MUFCBridgeViewController: CAPBridgeViewController {
    override func capacitorDidLoad() {
        bridge?.registerPluginInstance(AppScopePlugin())
        let script = WKUserScript(source: AppScope.hideLinksScript,
                                  injectionTime: .atDocumentStart,
                                  forMainFrameOnly: false)
        webView?.configuration.userContentController.addUserScript(script)
    }
}

/// Cancels any navigation to a page that is not part of the app
/// (typed URL, link, redirect or window.location change).
@objc(AppScopePlugin)
final class AppScopePlugin: CAPPlugin, CAPBridgedPlugin {
    let identifier = "AppScopePlugin"
    let jsName = "AppScope"
    let pluginMethods: [CAPPluginMethod] = []

    override func shouldOverrideLoad(_ navigationAction: WKNavigationAction) -> NSNumber? {
        guard AppScope.isExcluded(navigationAction.request.url) else { return nil }
        // A blocked page load (not a link inside a frame) would leave the user
        // on a half-finished screen, so go to flight selection instead.
        if navigationAction.targetFrame?.isMainFrame ?? true {
            DispatchQueue.main.async { [weak self] in
                self?.bridge?.webView?.load(URLRequest(url: AppScope.homeURL))
            }
        }
        return true
    }
}
