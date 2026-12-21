import AppKit
import WebKit

/// Forwards script messages without retaining the target
/// (WKUserContentController keeps its handlers alive).
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(_ target: WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

/// One running service: its web view, its isolated data store, and the glue
/// between the web page and macOS (notifications, badges, downloads, popups).
@MainActor
final class ServiceSession: NSObject {
    /// Appended to WebKit's default user agent so that sites see a regular Safari.
    /// Without it, some sites (notably Google sign-in) treat the view as an embedded browser.
    static let safariSuffix = "Version/18.0 Safari/605.1.15"

    /// Isolated JS world for login autofill, unreachable from the page's own scripts.
    static let autofillWorld = WKContentWorld.world(name: "IMquisitorAutofill")

    private(set) var config: ServiceConfig
    let webView: WKWebView
    weak var model: AppModel?

    private var popups: [PopupController] = []
    private var downloadDestinations: [ObjectIdentifier: URL] = [:]
    private var notificationFrames: [String: WKFrameInfo] = [:]
    private var notificationOrder: [String] = []
    private var iconFetched = false
    /// Reloads after the local helper could not be reached (see didFailProvisionalNavigation).
    private var helperRetries = 0
    /// When the pending responsiveness check was sent (see checkResponsive).
    private var pingSent: Date?
    /// Recent crashes of the page's process; reloading stops when it keeps crashing.
    private var crashes = CrashLog()
    /// JavaScript alerts, confirms and prompts waiting for an answer (see present).
    private var openDialogs = 0

    init(config: ServiceConfig, model: AppModel) {
        self.config = config
        self.model = model

        let configuration = WKWebViewConfiguration()
        // A separate persistent store per service: separate cookies, so several
        // accounts of the same service can be signed in at once.
        configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: config.id)
        configuration.applicationNameForUserAgent = Self.safariSuffix
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.mediaTypesRequiringUserActionForPlayback = []

        let contentController = WKUserContentController()
        Self.installUserScripts(in: contentController, for: config)
        configuration.userContentController = contentController

        webView = ServiceWebView(frame: .zero, configuration: configuration)
        super.init()

        contentController.add(WeakScriptHandler(self), name: "imq")
        contentController.add(WeakScriptHandler(self), contentWorld: Self.autofillWorld, name: "imqAutofill")
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.isInspectable = true
        webView.autoresizingMask = [.width, .height]

        apply(config, reloadIfURLChanged: false)
        // A service served by a local helper waits until the helper answers.
        model.helpers.whenReady(config) { [weak self] in self?.goHome() }
    }

    private static func installUserScripts(in controller: WKUserContentController, for config: ServiceConfig) {
        controller.removeAllUserScripts()
        controller.addUserScript(WKUserScript(source: UserScripts.notificationShim,
                                              injectionTime: .atDocumentStart,
                                              forMainFrameOnly: false))
        controller.addUserScript(WKUserScript(source: UserScripts.unreadCounter(kind: config.kind,
                                                                                selector: config.unreadSelector),
                                              injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: true))
        controller.addUserScript(WKUserScript(source: UserScripts.autofill,
                                              injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: false,
                                              in: autofillWorld))
    }

    func apply(_ new: ServiceConfig, reloadIfURLChanged: Bool) {
        let urlChanged = new.url != config.url
        let selectorChanged = new.unreadSelector != config.unreadSelector
        config = new
        if selectorChanged {
            // The unread counter is injected when a page loads: reload with the new one.
            Self.installUserScripts(in: webView.configuration.userContentController, for: new)
            if !urlChanged { reload() }
        }
        if let ua = new.customUserAgent, !ua.isEmpty {
            webView.customUserAgent = ua
        } else {
            webView.customUserAgent = nil
        }
        webView.pageZoom = CGFloat(new.zoom ?? 1.0)
        if reloadIfURLChanged && urlChanged {
            iconFetched = false
            goHome()
        }
    }

    func reload() {
        if webView.url == nil { goHome() } else { webView.reload() }
    }

    func goHome() {
        webView.load(URLRequest(url: config.url))
    }

    /// A call is running: the page or one of its popups uses the microphone or camera
    /// (also while muted: the capture state is then .muted, not .none).
    var isInCall: Bool {
        ([webView] + popups.map(\.webView)).contains {
            $0.microphoneCaptureState != .none || $0.cameraCaptureState != .none
        }
    }

    func teardown() {
        for popup in popups { popup.close() }
        popups.removeAll()
        webView.stopLoading()
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.removeFromSuperview()
    }

    // MARK: Links

    func isInternal(_ url: URL) -> Bool { config.isInternal(url) }
    func isInternalHost(_ host: String) -> Bool { config.isInternalHost(host) }
    func isAuthURL(_ url: URL) -> Bool { config.isAuthURL(url) }
    func isSignInURL(_ url: URL) -> Bool { config.isSignInURL(url) }

    // MARK: Health

    /// Asks the page for a trivial answer. Returns for how many seconds the previous
    /// question has been waiting for one (0 when it was answered and a new one was sent).
    /// A page that does not answer for long is hung, e.g. in an endless script.
    func checkResponsive(now: Date = Date()) -> TimeInterval {
        // An alert, e.g. a sheet on a popup (which shares the page's process), holds the
        // page until it is answered. That is not a hang.
        if openDialogs > 0 {
            pingSent = nil
            return 0
        }
        if let sent = pingSent { return now.timeIntervalSince(sent) }
        pingSent = now
        webView.evaluateJavaScript("1") { [weak self] _, _ in
            Task { @MainActor in self?.pingAnswered() }
        }
        return 0
    }

    /// Forget a pending check, e.g. after the Mac slept (the page could not answer then).
    func resetResponsiveCheck() {
        pingSent = nil
    }

    private func pingAnswered() {
        pingSent = nil
        model?.serviceResponded(config.id)
    }

    /// The process that runs the page (WebKit SPI; nil if unavailable).
    var processID: pid_t? {
        let selector = NSSelectorFromString("_webProcessIdentifier")
        guard webView.responds(to: selector),
              let pid = (webView.value(forKey: "_webProcessIdentifier") as? NSNumber)?.int32Value,
              pid > 0 else { return nil }
        return pid
    }

    /// Ends the page's process right away (WebKit SPI), for a page that hangs.
    /// Call after teardown, so that the termination is not reported as a crash.
    func killProcess() {
        let selector = NSSelectorFromString("_killWebContentProcess")
        if webView.responds(to: selector) { webView.perform(selector) }
    }

    /// Decides what to do with a request for a new window (target=_blank or window.open).
    func createWebView(configuration: WKWebViewConfiguration,
                       navigationAction: WKNavigationAction,
                       features: WKWindowFeatures) -> WKWebView? {
        let url = navigationAction.request.url
        let scheme = url?.scheme?.lowercased() ?? ""
        let userClick = navigationAction.navigationType == .linkActivated

        if let url, scheme == "http" || scheme == "https" {
            // "Sign in" links that want a new tab: sign in right here instead.
            if userClick && isAuthURL(url) {
                webView.load(navigationAction.request)
                return nil
            }
            // Google's account menu opens another account of the service in a new tab:
            // switch accounts in this view instead of going to the browser (not during a call).
            if userClick && !isInCall && config.isAccountSwitchURL(url, from: webView.url) {
                webView.load(navigationAction.request)
                return nil
            }
            // Clicked links and foreign sites go to the default browser; script-opened
            // windows on the service's own hosts (typically sign-in popups) stay in the app.
            // Without a click, only the service itself may open the browser: not a
            // third-party iframe (ad, widget), which could do it again and again.
            let signIn = isSignInURL(url)
            if !signIn && (userClick || !isInternal(url)) {
                if userClick || isServiceFrame(Self.sourceFrame(of: navigationAction)) {
                    NSWorkspace.shared.open(url)
                }
                return nil
            }
            let popup = PopupController(configuration: configuration, features: features, session: self)
            popups.append(popup)
            popup.show()
            return popup.webView
        }

        if let url, !["", "about", "blob", "data"].contains(scheme) {
            if userClick { NSWorkspace.shared.open(url) }
            return nil
        }

        // about:blank: the page will navigate the window later; the popup decides then.
        let popup = PopupController(configuration: configuration, features: features, session: self,
                                    openedByService: userClick || isServiceFrame(Self.sourceFrame(of: navigationAction)))
        popups.append(popup)
        return popup.webView
    }

    /// The frame that asked for a navigation or a window. The SDK declares it non-null, but
    /// WebKit can leave it nil, so it is read as an optional.
    static func sourceFrame(of action: WKNavigationAction) -> WKFrameInfo? {
        action.value(forKey: "sourceFrame") as? WKFrameInfo
    }

    /// A frame of the service itself: the main frame, or an iframe on one of the service's
    /// own hosts. Third-party embeds (ads, widgets) are not (as for notifications).
    func isServiceFrame(_ frame: WKFrameInfo?) -> Bool {
        guard let frame else { return false }
        return config.acceptsNotification(fromMainFrame: frame.isMainFrame, host: frame.securityOrigin.host)
    }

    func popupFinished(_ popup: PopupController) {
        popups.removeAll { $0 === popup }
    }

    // MARK: JavaScript dialogs and the file picker (the page and its popups)

    /// Shows the alert as a sheet on `window`, or as a modal alert when there is none.
    /// Until it is answered the page's process waits, so health checks pause meanwhile.
    private func present(_ alert: NSAlert, on window: NSWindow?,
                         completionHandler: @escaping (NSApplication.ModalResponse) -> Void) {
        openDialogs += 1
        let done: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            self?.openDialogs -= 1
            completionHandler(response)
        }
        if let window {
            alert.beginSheetModal(for: window, completionHandler: done)
        } else {
            done(alert.runModal())
        }
    }

    private func dialog(_ text: String) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = config.name
        alert.informativeText = text
        alert.addButton(withTitle: "OK")
        return alert
    }

    func runAlert(_ message: String, on window: NSWindow?, completionHandler: @escaping () -> Void) {
        present(dialog(message), on: window) { _ in completionHandler() }
    }

    func runConfirm(_ message: String, on window: NSWindow?, completionHandler: @escaping (Bool) -> Void) {
        let alert = dialog(message)
        alert.addButton(withTitle: "Cancel")
        present(alert, on: window) { completionHandler($0 == .alertFirstButtonReturn) }
    }

    func runPrompt(_ prompt: String, defaultText: String?, on window: NSWindow?,
                   completionHandler: @escaping (String?) -> Void) {
        let alert = dialog(prompt)
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultText ?? ""
        alert.accessoryView = field
        present(alert, on: window) { completionHandler($0 == .alertFirstButtonReturn ? field.stringValue : nil) }
    }

    func runOpenPanel(_ parameters: WKOpenPanelParameters, on window: NSWindow?,
                      completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        if let window {
            panel.beginSheetModal(for: window) { response in
                completionHandler(response == .OK ? panel.urls : nil)
            }
        } else {
            completionHandler(panel.runModal() == .OK ? panel.urls : nil)
        }
    }

    // MARK: Notifications

    func notificationClicked(id: String) {
        let safeID = id.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        let js = "window.__imqNotificationClicked && window.__imqNotificationClicked('\(safeID)')"
        let frame = notificationFrames[id]
        webView.evaluateJavaScript(js, in: frame, in: .page) { [weak self] result in
            if case .failure = result, frame != nil {
                self?.webView.evaluateJavaScript(js, in: nil, in: .page) { _ in }
            }
        }
    }

    private func remember(frame: WKFrameInfo, for id: String) {
        notificationFrames[id] = frame
        notificationOrder.append(id)
        if notificationOrder.count > 200 {
            let old = notificationOrder.removeFirst()
            notificationFrames[old] = nil
        }
    }

    // MARK: Login autofill

    /// Asks the page (main frame) to report its login form; answered in `fillLogin`.
    func requestFill() {
        guard Keychain.username(for: config.id) != nil else {
            NSSound.beep()
            return
        }
        webView.evaluateJavaScript("window.__imqRequestFill && window.__imqRequestFill()",
                                   in: nil, in: Self.autofillWorld) { _ in }
    }

    private func fillLogin(for message: WKScriptMessage, force: Bool) {
        guard force || config.autofill else { return }
        let origin = message.frameInfo.securityOrigin
        // Never hand credentials to a foreign or unencrypted page.
        guard origin.protocol == "https", isInternalHost(origin.host) else { return }
        guard let credential = Keychain.load(config.id) else { return }
        let originString = origin.port == 0 ? "https://\(origin.host)" : "https://\(origin.host):\(origin.port)"
        let args: [String: Any] = ["origin": originString, "username": credential.username,
                                   "password": credential.password, "force": force]
        guard let data = try? JSONSerialization.data(withJSONObject: args),
              let json = String(data: data, encoding: .utf8) else { return }
        let target = message.webView ?? webView
        target.evaluateJavaScript("window.__imqFill && window.__imqFill(\(json))",
                                  in: message.frameInfo, in: Self.autofillWorld) { _ in }
    }

    // MARK: Icon

    private func fetchIconIfNeeded() {
        guard !iconFetched else { return }
        iconFetched = true
        let id = config.id
        let fallback = config.kind.catalogIconURL
        webView.evaluateJavaScript(UserScripts.iconFinder) { [weak self] result, _ in
            let pageIcon = (result as? String).flatMap(URL.init(string:))
                .flatMap { $0.scheme == "https" || $0.scheme == "http" ? $0 : nil }
            Task { @MainActor [weak self] in
                // The site's icon first, then the catalog icon (e.g. Discord's /favicon.ico is a 404).
                for url in [pageIcon, fallback].compactMap({ $0 }) {
                    if let image = await Self.loadIcon(url) {
                        self?.model?.setIcon(image, for: id)
                        return
                    }
                }
            }
        }
    }

    private static func loadIcon(_ url: URL) async -> NSImage? {
        guard let (data, response) = try? await URLSession.shared.data(from: url) else { return nil }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return nil }
        guard let image = NSImage(data: data), image.isValid, image.size.width > 0 else { return nil }
        return image
    }

    // MARK: Downloads

    private static func uniqueURL(in directory: URL, name: String) -> URL {
        var clean = name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        if clean.isEmpty { clean = "download" }
        let base = (clean as NSString).deletingPathExtension
        let ext = (clean as NSString).pathExtension
        var candidate = directory.appendingPathComponent(clean)
        var n = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            n += 1
            let numbered = ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)"
            candidate = directory.appendingPathComponent(numbered)
        }
        return candidate
    }
}

// MARK: - WKScriptMessageHandler

extension ServiceSession: WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let payload = message.body as? [String: Any],
              let type = payload["type"] as? String else { return }
        if message.name == "imqAutofill" {
            if type == "loginForm" {
                fillLogin(for: message, force: (payload["force"] as? NSNumber)?.boolValue ?? false)
            }
            return
        }
        switch type {
        case "unread":
            // Only the service's own page counts. Popups (sign-in, "open in new window") share
            // this content controller and would replace the count with their own (usually 0);
            // iframes could post anything.
            guard message.webView === webView, message.frameInfo.isMainFrame else { break }
            let direct = Unread.count(fromPage: payload["direct"])
            let indirect = (payload["indirect"] as? NSNumber)?.boolValue ?? false
            model?.setUnread(Unread(direct: direct, indirect: indirect), for: config.id)
        case "notification":
            // Only the service's own page (and its own iframes); not popups, whose frames the
            // click handler couldn't reach, and not third-party iframes.
            guard message.webView === webView,
                  config.acceptsNotification(fromMainFrame: message.frameInfo.isMainFrame,
                                             host: message.frameInfo.securityOrigin.host) else { break }
            let id = payload["id"] as? String ?? UUID().uuidString
            remember(frame: message.frameInfo, for: id)
            model?.postNotification(serviceID: config.id,
                                    notificationID: id,
                                    title: payload["title"] as? String ?? "",
                                    body: payload["body"] as? String ?? "",
                                    tag: payload["tag"] as? String ?? "",
                                    silent: (payload["silent"] as? NSNumber)?.boolValue ?? false)
        default:
            break
        }
    }
}

// MARK: - WKNavigationDelegate

extension ServiceSession: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        // The local helper may be (re)starting, e.g. after an upgrade: try again for a minute.
        let code = (error as NSError).code
        guard model?.helpers.isHelperService(config.id) == true,
              code == NSURLErrorCannotConnectToHost || code == NSURLErrorNetworkConnectionLost,
              helperRetries < 20 else { return }
        helperRetries += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            MainActor.assumeIsolated { self?.goHome() }
        }
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download)
            return
        }
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        let userClick = navigationAction.navigationType == .linkActivated
        switch url.scheme?.lowercased() ?? "" {
        case "http", "https":
            if userClick, navigationAction.targetFrame?.isMainFrame == true, !isInternal(url), !isSignInURL(url) {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        case "about", "blob", "data", "javascript":
            decisionHandler(.allow)
        case "file":
            decisionHandler(.cancel)
        default:
            // mailto:, zoommtg:, … — hand over to macOS, but only when the user clicked.
            if userClick { NSWorkspace.shared.open(url) }
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(Self.policy(for: navigationResponse))
    }

    /// Attachments and content WebKit can't show are downloaded (used for popups too).
    static func policy(for navigationResponse: WKNavigationResponse) -> WKNavigationResponsePolicy {
        guard navigationResponse.isForMainFrame else { return .allow }
        if let http = navigationResponse.response as? HTTPURLResponse,
           let disposition = http.value(forHTTPHeaderField: "Content-Disposition"),
           disposition.lowercased().hasPrefix("attachment") {
            return .download
        }
        return navigationResponse.canShowMIMEType ? .allow : .download
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        helperRetries = 0
        fetchIconIfNeeded()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        pingSent = nil
        if crashes.record() {
            NSLog("IMquisitor: web content process of \(config.kind.rawValue) terminated, reloading")
            reload()
        } else {
            NSLog("IMquisitor: web content process of \(config.kind.rawValue) keeps terminating, not reloading")
            model?.setTrouble(.crashing, for: config.id)
        }
    }
}

// MARK: - WKUIDelegate

extension ServiceSession: WKUIDelegate {
    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        createWebView(configuration: configuration, navigationAction: navigationAction, features: windowFeatures)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        runAlert(message, on: nil, completionHandler: completionHandler)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        runConfirm(message, on: nil, completionHandler: completionHandler)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        runPrompt(prompt, defaultText: defaultText, on: nil, completionHandler: completionHandler)
    }

    func webView(_ webView: WKWebView,
                 runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping ([URL]?) -> Void) {
        runOpenPanel(parameters, on: webView.window, completionHandler: completionHandler)
    }

    func webView(_ webView: WKWebView,
                 requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        // Camera/microphone for voice & video calls. macOS still asks once per app.
        decisionHandler(isInternalHost(origin.host) ? .grant : .prompt)
    }
}

// MARK: - WKDownloadDelegate

extension ServiceSession: WKDownloadDelegate {
    func download(_ download: WKDownload,
                  decideDestinationUsing response: URLResponse,
                  suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        let destination = Self.uniqueURL(in: downloads, name: suggestedFilename)
        downloadDestinations[ObjectIdentifier(download)] = destination
        completionHandler(destination)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let destination = downloadDestinations.removeValue(forKey: ObjectIdentifier(download)) else { return }
        // Makes the Downloads stack in the Dock bounce.
        DistributedNotificationCenter.default().post(name: .init("com.apple.DownloadFileFinished"),
                                                     object: destination.path)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloadDestinations[ObjectIdentifier(download)] = nil
        NSLog("IMquisitor: download failed: \(error.localizedDescription)")
    }
}
