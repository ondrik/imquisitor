import AppKit
import WebKit

/// A window opened by a service page (e.g. a sign-in popup). A popup created for
/// about:blank stays hidden until the page navigates it; it is then either shown
/// (service host) or handed to the default browser (anything else).
@MainActor
final class PopupController: NSObject {
    let webView: WKWebView
    private weak var session: ServiceSession?
    private let features: WKWindowFeatures
    private var window: NSWindow?
    private var finished = false

    init(configuration: WKWebViewConfiguration, features: WKWindowFeatures, session: ServiceSession) {
        webView = ServiceWebView(frame: .zero, configuration: configuration)
        self.features = features
        self.session = session
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isInspectable = true
    }

    func show() {
        guard window == nil, !finished else { return }
        let width = max(CGFloat(features.width?.doubleValue ?? 520), 320)
        let height = max(CGFloat(features.height?.doubleValue ?? 680), 240)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = webView
        w.title = session?.config.name ?? ""
        w.delegate = self
        w.center()
        w.makeKeyAndOrderFront(nil)
        window = w
    }

    func close() {
        if let window {
            window.close() // -> windowWillClose -> finish()
        } else {
            finish()
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        session?.popupFinished(self)
    }
}

extension PopupController: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        window = nil
        finish()
    }
}

extension PopupController: WKNavigationDelegate {
    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let session, let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        let userClick = navigationAction.navigationType == .linkActivated

        switch scheme {
        case "about", "javascript":
            decisionHandler(.allow)
        case "blob", "data":
            show()
            decisionHandler(.allow)
        case "http", "https":
            if window == nil {
                if session.isInternal(url) || session.isSignInURL(url) {
                    show()
                    decisionHandler(.allow)
                } else {
                    NSWorkspace.shared.open(url)
                    decisionHandler(.cancel)
                    close()
                }
            } else if userClick, navigationAction.targetFrame?.isMainFrame == true, !session.isInternal(url),
                      !session.isSignInURL(url) {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        default:
            if userClick { NSWorkspace.shared.open(url) }
            decisionHandler(.cancel)
            if window == nil { close() }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let title = webView.title, !title.isEmpty { window?.title = title }
    }
}

extension PopupController: WKUIDelegate {
    func webViewDidClose(_ webView: WKWebView) {
        close()
    }

    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        session?.createWebView(configuration: configuration, navigationAction: navigationAction, features: windowFeatures)
    }
}
