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
    /// The popup only carried a download; it closes when the download ends.
    private var onlyDownloading = false
    /// Opened by a click or by the service itself, not by a third-party iframe: only then
    /// may an about:blank popup hand a foreign page to the default browser.
    private let openedByService: Bool

    init(configuration: WKWebViewConfiguration, features: WKWindowFeatures, session: ServiceSession,
         openedByService: Bool = true) {
        webView = ServiceWebView(frame: .zero, configuration: configuration)
        self.features = features
        self.session = session
        self.openedByService = openedByService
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
            // An open dialog or file panel ends as "Cancel", so that the page gets its answer.
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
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
        // <a download>: save the file (see startedDownload) instead of showing it here.
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download)
            return
        }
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
                    if openedByService || userClick { NSWorkspace.shared.open(url) }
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

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(ServiceSession.policy(for: navigationResponse))
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        startedDownload(download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        startedDownload(download)
    }

    /// The session saves it to ~/Downloads, as for the main page. A popup that was opened
    /// only for the download (no page shown) is hidden, and closed once the download ends
    /// (closing it earlier could cancel the download).
    private func startedDownload(_ download: WKDownload) {
        download.delegate = self
        if webView.backForwardList.currentItem == nil {
            onlyDownloading = true
            window?.orderOut(nil)
        }
    }
}

extension PopupController: WKDownloadDelegate {
    func download(_ download: WKDownload,
                  decideDestinationUsing response: URLResponse,
                  suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        guard let session else {
            completionHandler(nil)
            return
        }
        session.download(download, decideDestinationUsing: response, suggestedFilename: suggestedFilename,
                         completionHandler: completionHandler)
    }

    func downloadDidFinish(_ download: WKDownload) {
        session?.downloadDidFinish(download)
        if onlyDownloading { close() }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        session?.download(download, didFailWithError: error, resumeData: resumeData)
        if onlyDownloading { close() }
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

    // Dialogs and the file picker work as on the service's page, as sheets on the popup's
    // window (modal while the popup is hidden).

    func webView(_ webView: WKWebView,
                 runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        guard let session else {
            completionHandler()
            return
        }
        session.runAlert(message, on: window, completionHandler: completionHandler)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        guard let session else {
            completionHandler(false)
            return
        }
        session.runConfirm(message, on: window, completionHandler: completionHandler)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        guard let session else {
            completionHandler(nil)
            return
        }
        session.runPrompt(prompt, defaultText: defaultText, on: window, completionHandler: completionHandler)
    }

    func webView(_ webView: WKWebView,
                 runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping ([URL]?) -> Void) {
        guard let session else {
            completionHandler(nil)
            return
        }
        session.runOpenPanel(parameters, on: window, completionHandler: completionHandler)
    }
}
