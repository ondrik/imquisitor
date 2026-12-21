import AppKit
import Darwin
import Foundation
import Network
import ObjectiveC
import WebKit
import XCTest
@testable import IMquisitor

// Regression tests that need the main actor: the helper port check and real ServiceSessions
// in WebKit, served by a tiny local HTTP server. See RegressionTests.swift for the
// XCTExpectFailure convention.

// MARK: - A tiny HTTP server for the WebKit tests

final class RegressionHTTPServer {
    struct Response {
        var contentType: String
        var extraHeaders: String
        var body: Data

        static func html(_ text: String) -> Response {
            Response(contentType: "text/html; charset=utf-8", extraHeaders: "", body: Data(text.utf8))
        }
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "imq.regression.http")
    private let lock = NSLock()
    private var routes: [String: Response] = [:]
    private var requested: [String] = []

    init() throws {
        listener = try NWListener(using: .tcp, on: .any)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready, .failed, .cancelled: ready.signal()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }
        listener.start(queue: queue)
        _ = ready.wait(timeout: .now() + 10)
        guard listener.port != nil else { throw XCTSkip("HTTP listener did not start") }
    }

    var port: UInt16 { listener.port?.rawValue ?? 0 }

    func set(_ path: String, _ response: Response) {
        lock.lock()
        routes[path] = response
        lock.unlock()
    }

    func paths() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return requested
    }

    func stop() { listener.cancel() }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, _ in
            guard let self else {
                connection.cancel()
                return
            }
            let text = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
            let requestLine = text.components(separatedBy: "\r\n").first ?? ""
            let parts = requestLine.split(separator: " ")
            let path = parts.count > 1 ? String(parts[1]) : "/"
            self.lock.lock()
            self.requested.append(path)
            let route = self.routes[path]
            self.lock.unlock()
            var head: String
            let body: Data
            if let route {
                head = "HTTP/1.1 200 OK\r\nContent-Type: \(route.contentType)\r\n" + route.extraHeaders
                body = route.body
            } else {
                head = "HTTP/1.1 404 Not Found\r\nContent-Type: text/plain\r\n"
                body = Data("not found".utf8)
            }
            head += "Content-Length: \(body.count)\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n"
            var out = Data(head.utf8)
            out.append(body)
            connection.send(content: out, completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}

/// URLs passed to NSWorkspace while `-[NSWorkspace openURL:]` is replaced by a recorder.
final class OpenedURLRecorder {
    private let lock = NSLock()
    private var urls: [URL] = []

    func add(_ url: URL) {
        lock.lock()
        urls.append(url)
        lock.unlock()
    }

    var all: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return urls
    }
}

// MARK: - Main-actor tests: port check and real WebKit sessions

@MainActor
final class WebKitRegressionTests: XCTestCase {
    private func spin(timeout: TimeInterval, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        return condition()
    }

    // MARK: Port check

    /// A listening TCP socket on 127.0.0.1 or (IPv6 only) ::1, like Node's listen(port, 'localhost') on macOS.
    private func listenOnLoopback(ipv6: Bool) throws -> (fd: Int32, port: UInt16) {
        let fd = Darwin.socket(ipv6 ? AF_INET6 : AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw XCTSkip("socket() failed, errno \(errno)") }
        var bound: Int32 = -1
        if ipv6 {
            var one: Int32 = 1
            _ = Darwin.setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &one, socklen_t(MemoryLayout<Int32>.size))
            var addr = sockaddr_in6()
            addr.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            addr.sin6_family = sa_family_t(AF_INET6)
            addr.sin6_port = 0
            _ = inet_pton(AF_INET6, "::1", &addr.sin6_addr)
            bound = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
                }
            }
        } else {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = 0
            addr.sin_addr.s_addr = inet_addr("127.0.0.1")
            bound = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        guard bound == 0, Darwin.listen(fd, 16) == 0 else {
            Darwin.close(fd)
            throw XCTSkip("bind/listen failed, errno \(errno)")
        }
        var storage = sockaddr_storage()
        var length = socklen_t(MemoryLayout<sockaddr_storage>.size)
        let got = withUnsafeMutablePointer(to: &storage) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.getsockname(fd, $0, &length) }
        }
        guard got == 0 else {
            Darwin.close(fd)
            throw XCTSkip("getsockname failed, errno \(errno)")
        }
        let port: UInt16
        if ipv6 {
            port = withUnsafePointer(to: &storage) {
                $0.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { UInt16(bigEndian: $0.pointee.sin6_port) }
            }
        } else {
            port = withUnsafePointer(to: &storage) {
                $0.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt16(bigEndian: $0.pointee.sin_port) }
            }
        }
        return (fd, port)
    }

    private func portAnswers(_ port: UInt16) -> Bool? {
        var answer: Bool?
        LocalHelpers.portAnswers(port) { answer = $0 }
        _ = spin(timeout: 5, until: { answer != nil })
        return answer
    }

    /// Control: checks the harness.
    func testPortCheck_IPv4LoopbackAnswers() throws {
        let (fd, port) = try listenOnLoopback(ipv6: false)
        defer { Darwin.close(fd) }
        XCTAssertEqual(portAnswers(port), true)
    }

    func testPortCheck_nothingListeningIsReportedAsDown() throws {
        let (fd, port) = try listenOnLoopback(ipv6: false)
        Darwin.close(fd) // the port is free again
        XCTAssertEqual(portAnswers(port), false)
    }

    /// Node's listen(port, 'localhost') on macOS listens on ::1 only.
    func testPortCheck_helperOnIPv6LoopbackOnlyAnswers() throws {
        let (fd, port) = try listenOnLoopback(ipv6: true)
        defer { Darwin.close(fd) }
        // A "localhost" URL is treated as a helper URL, so this probe decides whether it is ready.
        XCTAssertEqual(LocalHelpers.loopbackPort(URL(string: "http://localhost:\(port)/")!), port)
        let answer = portAnswers(port)
        XCTAssertEqual(answer, true, "a helper listening on [::1]:\(port) is reported as not answering")
    }

    // MARK: Popup windows (#32)

    private static let dialogSelectors = [
        "webView:runJavaScriptAlertPanelWithMessage:initiatedByFrame:completionHandler:",
        "webView:runJavaScriptConfirmPanelWithMessage:initiatedByFrame:completionHandler:",
        "webView:runJavaScriptTextInputPanelWithPrompt:defaultText:initiatedByFrame:completionHandler:",
        "webView:runOpenPanelWithParameters:initiatedByFrame:completionHandler:",
    ]

    /// Control: the service's page shows alert/confirm/prompt and the file picker.
    func testDialogs_serviceSessionHandlesDialogsAndFilePicker() {
        for name in Self.dialogSelectors {
            XCTAssertTrue(ServiceSession.instancesRespond(to: NSSelectorFromString(name)),
                          "ServiceSession does not implement \(name)")
        }
    }

    /// Without these, WebKit's defaults apply in popups: alert() shows nothing, confirm()
    /// is false, prompt() is null and file inputs do nothing.
    func testDialogs_popupHandlesDialogsAndFilePicker() {
        for name in Self.dialogSelectors {
            XCTAssertTrue(PopupController.instancesRespond(to: NSSelectorFromString(name)),
                          "PopupController does not implement \(name)")
        }
    }

    // MARK: Real ServiceSession in WebKit

    private struct Harness {
        let model: AppModel
        let session: ServiceSession
        let window: NSWindow
        let id: UUID
    }

    private func makeSession(_ url: URL) -> Harness {
        _ = NSApplication.shared
        let model = AppModel()
        // notifications: false, so nothing reaches UNUserNotificationCenter in the test process.
        let config = ServiceConfig(kind: .custom, name: "Regression test", url: url, notifications: false, autofill: false)
        let session = ServiceSession(config: config, model: model)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = session.webView
        window.orderFront(nil)
        return Harness(model: model, session: session, window: window, id: config.id)
    }

    private func finish(_ harness: Harness) {
        harness.session.teardown()
        harness.window.close()
        WKWebsiteDataStore.remove(forIdentifier: harness.id) { _ in }
    }

    /// Popups get the opener's configuration (and WKUserContentController): the unread
    /// counter then runs in the popup and its count replaces the service's.
    func testPopupUnread_popupDoesNotOverwriteServiceUnreadCount() throws {
        let server = try RegressionHTTPServer()
        defer { server.stop() }
        server.set("/main", .html("""
            <html><head><title>(5) Main</title></head><body>main
            <script>setTimeout(function () { window.open('/popup'); }, 1500);</script></body></html>
            """))
        server.set("/popup", .html("<html><head><title>Popup page</title></head><body>popup</body></html>"))
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(server.port)/main"))
        let h = makeSession(url)
        defer { finish(h) }
        guard spin(timeout: 20, until: { h.model.unread[h.id] == Unread(direct: 5) }) else {
            throw XCTSkip("the main page never reported (5); unread \(String(describing: h.model.unread[h.id])), requests \(server.paths())")
        }
        guard spin(timeout: 15, until: { server.paths().contains("/popup") }) else {
            throw XCTSkip("the popup was never loaded; requests \(server.paths())")
        }
        // The popup's counter posts once when its page has loaded.
        _ = spin(timeout: 6, until: { h.model.unread[h.id] != Unread(direct: 5) })
        let unread = h.model.unread[h.id]
        XCTAssertEqual(unread, Unread(direct: 5), "the popup's unread counter replaced the service's count")
    }

    /// The "imq" handler is in the page world, so every frame can post to it.
    func testIframeUnread_crossOriginIframeCannotSetUnreadCount() throws {
        let server = try RegressionHTTPServer()
        defer { server.stop() }
        // localhost and 127.0.0.1 are different origins.
        server.set("/main", .html("""
            <html><head><title>(5) Main</title></head><body>main
            <iframe src='http://localhost:\(server.port)/frame'></iframe></body></html>
            """))
        server.set("/frame", .html("""
            <html><body>frame<script>
            function post() {
              try { window.webkit.messageHandlers.imq.postMessage({ type: 'unread', direct: 42, indirect: false }); } catch (e) {}
            }
            post(); setInterval(post, 500);
            </script></body></html>
            """))
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(server.port)/main"))
        let h = makeSession(url)
        defer { finish(h) }
        guard spin(timeout: 20, until: { server.paths().contains("/frame") }) else {
            throw XCTSkip("the iframe was never loaded; requests \(server.paths())")
        }
        _ = spin(timeout: 10, until: { h.model.unread[h.id] == Unread(direct: 42) })
        let unread = h.model.unread[h.id]
        // #7/#8: only the main frame of the service's own web view sets the count. (Notifications
        // from third-party iframes are covered by ModelTests.testNotificationFrames.)
        XCTAssertNotEqual(unread, Unread(direct: 42), "a cross-origin iframe set the service's unread count")
    }

    private func button(titled title: String, in view: NSView?) -> NSButton? {
        guard let view else { return nil }
        if let candidate = view as? NSButton, candidate.title == title { return candidate }
        for subview in view.subviews {
            if let found = button(titled: title, in: subview) { return found }
        }
        return nil
    }

    /// #32: confirm() in a popup shows a sheet on the popup's window and returns the answer.
    func testDialogs_confirmInPopupIsShownAndAnswered() throws {
        let server = try RegressionHTTPServer()
        defer { server.stop() }
        server.set("/main", .html("""
            <html><head><title>Main</title></head><body>main
            <script>setTimeout(function () { window.open('/popup'); }, 1000);</script></body></html>
            """))
        server.set("/popup", .html("""
            <html><head><title>Popup</title></head><body>popup
            <script>setTimeout(function () { var r = confirm('Sure?'); new Image().src = '/answer-' + r; }, 500);</script>
            </body></html>
            """))
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(server.port)/main"))
        let h = makeSession(url)
        defer { finish(h) }
        guard spin(timeout: 20, until: { server.paths().contains("/popup") }) else {
            throw XCTSkip("the popup was never loaded; requests \(server.paths())")
        }
        var sheet: NSWindow?
        _ = spin(timeout: 15, until: {
            sheet = NSApp.windows.compactMap { $0.attachedSheet }.first
            return sheet != nil || server.paths().contains("/answer-false")
        })
        XCTAssertFalse(server.paths().contains("/answer-false"), "confirm() in a popup returned false without asking")
        guard let shownSheet = sheet else { throw XCTSkip("no sheet appeared; requests \(server.paths())") }
        let ok = try XCTUnwrap(button(titled: "OK", in: shownSheet.contentView), "the sheet has no OK button")
        ok.performClick(nil)
        XCTAssertTrue(spin(timeout: 10, until: { server.paths().contains("/answer-true") }),
                      "confirm() did not return true after OK; requests \(server.paths())")
    }

    /// #34: without a click, a third-party iframe must not open pages in the default browser,
    /// neither with window.open(url) nor by navigating an about:blank window. (NSWorkspace's
    /// openURL: is replaced by a recorder, so nothing really opens.)
    func testWindowOpen_crossOriginIframeDoesNotOpenBrowser() throws {
        let selector = NSSelectorFromString("openURL:")
        guard let method = class_getInstanceMethod(NSWorkspace.self, selector) else {
            throw XCTSkip("NSWorkspace has no -openURL:")
        }
        let opened = OpenedURLRecorder()
        let block: @convention(block) (AnyObject, NSURL) -> Bool = { _, url in
            opened.add(url as URL)
            return true
        }
        let original = method_setImplementation(method, imp_implementationWithBlock(block))
        defer { method_setImplementation(method, original) }

        let server = try RegressionHTTPServer()
        defer { server.stop() }
        // localhost and 127.0.0.1 are different origins. The main frame's window.open is the
        // control: the service's own script-opened windows still reach the browser.
        server.set("/main", .html("""
            <html><head><title>Main</title></head><body>main
            <iframe src='http://localhost:\(server.port)/frame'></iframe>
            <script>setTimeout(function () { window.open('https://example.org/from-main-frame'); }, 2000);</script>
            </body></html>
            """))
        server.set("/frame", .html("""
            <html><body>frame<script>
            window.open('https://example.org/from-third-party-iframe');
            try { var w = window.open(''); if (w) w.location.href = 'https://example.org/from-iframe-blank'; } catch (e) {}
            new Image().src = '/frame-ran';
            </script></body></html>
            """))
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(server.port)/main"))
        let h = makeSession(url)
        defer { finish(h) }
        guard spin(timeout: 20, until: { server.paths().contains("/frame-ran") }) else {
            throw XCTSkip("the iframe's script never ran; requests \(server.paths())")
        }
        guard spin(timeout: 15, until: { opened.all.contains { $0.path == "/from-main-frame" } }) else {
            throw XCTSkip("window.open from the main frame never reached the browser; opened \(opened.all)")
        }
        _ = spin(timeout: 2, until: { opened.all.contains { $0.path.hasPrefix("/from-") && $0.path != "/from-main-frame" } })
        let fromIframe = opened.all.filter { $0.path != "/from-main-frame" }
        XCTAssertTrue(fromIframe.isEmpty, "a third-party iframe opened \(fromIframe) in the default browser without a click")
    }

    private func downloadsFile(_ name: String) -> URL {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        return downloads.appendingPathComponent(name)
    }

    private func attachment(_ name: String) -> RegressionHTTPServer.Response {
        RegressionHTTPServer.Response(contentType: "application/zip",
                                      extraHeaders: "Content-Disposition: attachment; filename=\"\(name)\"\r\n",
                                      body: Data(repeating: 0x50, count: 2048))
    }

    /// Control: the same download in the main web view works (checks the harness).
    func testDownload_attachmentInMainViewIsDownloaded() throws {
        let name = "imq-regression-main-\(UUID().uuidString).zip"
        let file = downloadsFile(name)
        defer { try? FileManager.default.removeItem(at: file) }
        let server = try RegressionHTTPServer()
        defer { server.stop() }
        server.set("/main", .html("""
            <html><head><title>Main</title></head><body>main
            <script>setTimeout(function () { location.href = '/file.zip'; }, 1000);</script></body></html>
            """))
        server.set("/file.zip", attachment(name))
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(server.port)/main"))
        let h = makeSession(url)
        defer { finish(h) }
        guard spin(timeout: 20, until: { server.paths().contains("/file.zip") }) else {
            throw XCTSkip("the file was never requested; requests \(server.paths())")
        }
        XCTAssertTrue(spin(timeout: 15, until: { FileManager.default.fileExists(atPath: file.path) }),
                      "no \(file.path)")
    }

    /// #9: popups download attachments like the main page.
    func testDownload_attachmentOpenedInPopupIsDownloaded() throws {
        let name = "imq-regression-popup-\(UUID().uuidString).zip"
        let file = downloadsFile(name)
        defer { try? FileManager.default.removeItem(at: file) }
        let server = try RegressionHTTPServer()
        defer { server.stop() }
        server.set("/main", .html("""
            <html><head><title>Main</title></head><body>main
            <script>setTimeout(function () { window.open('/file.zip'); }, 1000);</script></body></html>
            """))
        server.set("/file.zip", attachment(name))
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(server.port)/main"))
        let h = makeSession(url)
        defer { finish(h) }
        guard spin(timeout: 20, until: { server.paths().contains("/file.zip") }) else {
            throw XCTSkip("the popup never requested the file; requests \(server.paths())")
        }
        let saved = spin(timeout: 15, until: { FileManager.default.fileExists(atPath: file.path) })
        XCTAssertTrue(saved, "the attachment opened in a popup was not saved to \(file.path)")
    }

    private func downloadLinkPage(_ name: String, title: String) -> RegressionHTTPServer.Response {
        .html("""
            <html><head><title>\(title)</title></head><body>\(title)
            <a id="dl" download="\(name)" href="/file.txt">Save</a>
            <script>setTimeout(function () { document.getElementById('dl').click(); }, 1000);</script>
            </body></html>
            """)
    }

    private var textFile: RegressionHTTPServer.Response {
        RegressionHTTPServer.Response(contentType: "text/plain; charset=utf-8", extraHeaders: "",
                                      body: Data("hello from the server\n".utf8))
    }

    /// Control: in the service's own web view an <a download> link is saved under its name.
    func testDownload_downloadAttributeInMainViewSavesFile() throws {
        let name = "imq-regression-dl-main-\(UUID().uuidString).txt"
        let file = downloadsFile(name)
        defer { try? FileManager.default.removeItem(at: file) }
        let server = try RegressionHTTPServer()
        defer { server.stop() }
        server.set("/main", downloadLinkPage(name, title: "Main"))
        server.set("/file.txt", textFile)
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(server.port)/main"))
        let h = makeSession(url)
        defer { finish(h) }
        guard spin(timeout: 20, until: { server.paths().contains("/file.txt") }) else {
            throw XCTSkip("the file was never requested; requests \(server.paths())")
        }
        XCTAssertTrue(spin(timeout: 15, until: { FileManager.default.fileExists(atPath: file.path) }),
                      "the download link in the main view was not saved to \(file.path)")
    }

    /// #35: the same link in a script-opened popup on the service's own host.
    func testDownload_downloadAttributeInPopupSavesFile() throws {
        let name = "imq-regression-dl-popup-\(UUID().uuidString).txt"
        let file = downloadsFile(name)
        defer { try? FileManager.default.removeItem(at: file) }
        let server = try RegressionHTTPServer()
        defer { server.stop() }
        server.set("/main", .html("""
            <html><head><title>Main</title></head><body>main
            <script>setTimeout(function () { window.open('/popup'); }, 1000);</script></body></html>
            """))
        server.set("/popup", downloadLinkPage(name, title: "Popup"))
        server.set("/file.txt", textFile)
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(server.port)/main"))
        let h = makeSession(url)
        defer { finish(h) }
        guard spin(timeout: 20, until: { server.paths().contains("/popup") }) else {
            throw XCTSkip("the popup was never loaded; requests \(server.paths())")
        }
        guard spin(timeout: 20, until: { server.paths().contains("/file.txt") }) else {
            throw XCTSkip("the popup never requested the file; requests \(server.paths())")
        }
        XCTAssertTrue(spin(timeout: 15, until: { FileManager.default.fileExists(atPath: file.path) }),
                      "the <a download> link in a popup was not saved to \(file.path) (the popup showed the file instead)")
    }
}
