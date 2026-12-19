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
/// LBS (Lake Baggage System, /cbs.html) is web-only.
enum AppScope {
    static let excludedPaths = try! NSRegularExpression(
        pattern: "^/(?:public/)*(?:cbs|lbs)(?:\\.html)?/?$",
        options: [.caseInsensitive]
    )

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
                'a[href$="lbs.html"],#cbs-nav-link,#mobile-cbs-nav-link{display:none!important}';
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
        AppScope.isExcluded(navigationAction.request.url) ? true : nil
    }
}
