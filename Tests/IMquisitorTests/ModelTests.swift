import XCTest
@testable import IMquisitor

final class ModelTests: XCTestCase {
    private func decode(_ json: String) throws -> ServiceConfig {
        try JSONDecoder().decode(ServiceConfig.self, from: Data(json.utf8))
    }

    func testOldMinimalConfigLoads() throws {
        let config = try decode(#"{"id":"0F6A5E0C-3C3B-4F5B-9E36-2B1D9A3F7E11","name":"Chat","url":"https://chat.example.com"}"#)
        XCTAssertEqual(config.kind, .custom)
        XCTAssertTrue(config.notifications)
        XCTAssertTrue(config.enabled)
        XCTAssertTrue(config.autofill)
        XCTAssertNil(config.sleepAfterMinutes)
        XCTAssertNil(config.unreadSelector)
    }

    func testUnknownKindBecomesCustom() throws {
        let config = try decode(#"{"id":"0F6A5E0C-3C3B-4F5B-9E36-2B1D9A3F7E11","kind":"fromTheFuture","name":"X","url":"https://x.example"}"#)
        XCTAssertEqual(config.kind, .custom)
    }

    func testRoundTrip() throws {
        let config = ServiceConfig(kind: .zulip, name: "Zulip", url: URL(string: "https://chat.zulip.org")!,
                                   zoom: 1.2, sleepAfterMinutes: 30, checkWhileAsleepMinutes: 1440,
                                   helperCommand: "server --port 1", unreadSelector: ".count")
        let data = try JSONEncoder().encode(config)
        XCTAssertEqual(try JSONDecoder().decode(ServiceConfig.self, from: data), config)
    }

    func testBadgeText() {
        XCTAssertNil(AppModel.badgeText(for: []))
        XCTAssertNil(AppModel.badgeText(for: [Unread(), Unread()]))
        XCTAssertEqual(AppModel.badgeText(for: [Unread(direct: 3), Unread(indirect: true)]), "3")
        XCTAssertEqual(AppModel.badgeText(for: [Unread(indirect: true)]), "•")
        XCTAssertEqual(AppModel.badgeText(for: [Unread(direct: 60), Unread(direct: 60)]), "99+")
    }

    // Issue #1: counts from pages are clamped, and the sum can't overflow.
    func testBadgeTextSaturates() {
        XCTAssertEqual(AppModel.badgeText(for: [Unread(direct: .max), Unread(direct: 1)]), "99+")
        XCTAssertEqual(AppModel.badgeText(for: [Unread(direct: .min), Unread(direct: 2)]), "2")
    }

    func testCountFromPage() {
        XCTAssertEqual(Unread.count(fromPage: NSNumber(value: 7)), 7)
        XCTAssertEqual(Unread.count(fromPage: NSNumber(value: 1e20)), Unread.maxCount)
        XCTAssertEqual(Unread.count(fromPage: NSNumber(value: -5)), 0)
        XCTAssertEqual(Unread.count(fromPage: NSNumber(value: Double.nan)), 0)
        XCTAssertEqual(Unread.count(fromPage: NSNumber(value: Double.infinity)), 0)
        XCTAssertEqual(Unread.count(fromPage: "12"), 0)
        XCTAssertEqual(Unread.count(fromPage: nil), 0)
    }

    // Issue #2: one unreadable entry doesn't discard the others, and the file is kept.
    func testLoadServicesSkipsUnreadableEntries() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("services.json")
        let json = """
        [{"id":"0F6A5E0C-3C3B-4F5B-9E36-2B1D9A3F7E11","name":"Good","url":"https://chat.example.com"},
         {"id":"0F6A5E0C-3C3B-4F5B-9E36-2B1D9A3F7E12","url":"https://broken.example.com"},
         {"id":"0F6A5E0C-3C3B-4F5B-9E36-2B1D9A3F7E13","name":"Also good","url":"https://x.example"}]
        """
        try Data(json.utf8).write(to: file)
        XCTAssertEqual(Storage.loadServices(from: file).map(\.name), ["Good", "Also good"])
        let copy = file.appendingPathExtension("broken")
        XCTAssertEqual(try Data(contentsOf: copy), Data(json.utf8))
    }

    func testLoadServicesKeepsACopyOfAnUnreadableFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("services.json")
        try Data("{not json".utf8).write(to: file)
        XCTAssertEqual(Storage.loadServices(from: file), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.appendingPathExtension("broken").path))
    }

    func testLoadServicesWithoutAFile() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertEqual(Storage.loadServices(from: file), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.appendingPathExtension("broken").path))
    }
}

final class LinkTests: XCTestCase {
    private let discord = ServiceConfig(kind: .discord, name: "Discord", url: URL(string: "https://discord.com/app")!)
    private let teams = ServiceConfig(kind: .teams, name: "Teams", url: URL(string: "https://teams.microsoft.com/")!)

    func testInternalHosts() {
        XCTAssertTrue(discord.isInternal(URL(string: "https://discord.com/channels/1")!))
        XCTAssertTrue(discord.isInternal(URL(string: "https://cdn.DISCORD.com/x.png")!))
        XCTAssertFalse(discord.isInternal(URL(string: "https://notdiscord.com/")!))
        XCTAssertFalse(discord.isInternal(URL(string: "https://example.com/")!))
        // No host (e.g. a relative or about: URL) counts as internal.
        XCTAssertTrue(discord.isInternal(URL(string: "about:blank")!))
    }

    func testSignInPagesStayInTheApp() {
        XCTAssertTrue(discord.isSignInURL(URL(string: "https://accounts.google.com/o/oauth2/auth")!))
        XCTAssertTrue(discord.isSignInURL(URL(string: "https://appleid.apple.com/auth/authorize")!))
        XCTAssertTrue(discord.isSignInURL(URL(string: "https://github.com/login/oauth/authorize")!))
        XCTAssertFalse(discord.isSignInURL(URL(string: "https://github.com/ondrik/imquisitor")!))
        XCTAssertTrue(discord.isSignInURL(URL(string: "https://www.facebook.com/dialog/oauth?x=1")!))
        XCTAssertFalse(discord.isSignInURL(URL(string: "https://www.facebook.com/somebody")!))
    }

    func testGoogleAccountSwitchStaysInTheApp() {
        let meet = ServiceConfig(kind: .googleMeet, name: "Meet", url: URL(string: "https://meet.google.com/")!)
        let gmail = ServiceConfig(kind: .gmail, name: "Gmail", url: URL(string: "https://mail.google.com/mail/u/0/")!)
        XCTAssertTrue(meet.isAccountSwitchURL(URL(string: "https://meet.google.com/?authuser=1")!))
        XCTAssertTrue(meet.isAccountSwitchURL(URL(string: "https://meet.google.com/landing?hl=en&authuser=2")!))
        XCTAssertTrue(meet.isAccountSwitchURL(URL(string: "https://accounts.google.com/AccountChooser?continue=x&authuser=1")!))
        XCTAssertTrue(gmail.isAccountSwitchURL(URL(string: "https://mail.google.com/mail/u/1/")!))
        // Other links, and other services' pages for another account, still go to the browser.
        XCTAssertFalse(meet.isAccountSwitchURL(URL(string: "https://meet.google.com/abc-defg-hij")!))
        XCTAssertFalse(meet.isAccountSwitchURL(URL(string: "https://mail.google.com/mail/u/1/")!))
        XCTAssertFalse(meet.isAccountSwitchURL(URL(string: "https://support.google.com/meet?authuser=1")!))
        XCTAssertFalse(gmail.isAccountSwitchURL(URL(string: "https://mail.google.com/mail/u/me/")!))
        let reddit = ServiceConfig(kind: .reddit, name: "Reddit", url: URL(string: "https://www.reddit.com/")!)
        XCTAssertFalse(reddit.isAccountSwitchURL(URL(string: "https://www.reddit.com/u/123/")!))
    }

    func testAuthHosts() {
        XCTAssertTrue(teams.isAuthURL(URL(string: "https://login.microsoftonline.com/common")!))
        XCTAssertFalse(discord.isAuthURL(URL(string: "https://login.microsoftonline.com/common")!))
    }
}

final class CatalogTests: XCTestCase {
    func testNamesAreUnique() {
        let names = ServiceKind.allCases.map(\.displayName)
        XCTAssertEqual(Set(names).count, names.count)
    }

    func testDefaultURLsAreHTTPS() {
        for kind in ServiceKind.allCases where !kind.defaultURL.isEmpty {
            let url = URL(string: kind.defaultURL)
            XCTAssertEqual(url?.scheme, "https", kind.rawValue)
            XCTAssertNotNil(url?.host, kind.rawValue)
        }
    }

    /// Kinds without a default address are self-hosted: the form must say what to enter.
    func testSelfHostedKindsHaveAPlaceholder() {
        for kind in ServiceKind.allCases where kind.defaultURL.isEmpty && kind != .custom {
            XCTAssertNotEqual(kind.urlPlaceholder, "https://…", kind.rawValue)
        }
    }

    func testHostListsAreBareLowercaseHosts() {
        for kind in ServiceKind.allCases {
            for host in kind.extraInternalHosts + kind.authHosts {
                XCTAssertEqual(host, host.lowercased(), kind.rawValue)
                XCTAssertFalse(host.contains("/") || host.contains(":"), "\(kind.rawValue): \(host)")
            }
        }
    }

    func testCatalogIconsAreHTTPS() {
        for kind in ServiceKind.allCases {
            if let url = kind.catalogIconURL { XCTAssertEqual(url.scheme, "https", kind.rawValue) }
        }
    }

    // Issue #8: third-party iframes may not post notifications as the service.
    func testNotificationFrames() {
        let gmail = ServiceConfig(kind: .custom, name: "Mail", url: URL(string: "https://mail.example.com/")!)
        XCTAssertTrue(gmail.acceptsNotification(fromMainFrame: true, host: "mail.example.com"))
        XCTAssertTrue(gmail.acceptsNotification(fromMainFrame: true, host: ""))
        XCTAssertTrue(gmail.acceptsNotification(fromMainFrame: false, host: "chat.mail.example.com"))
        XCTAssertFalse(gmail.acceptsNotification(fromMainFrame: false, host: "ads.example.net"))
        XCTAssertFalse(gmail.acceptsNotification(fromMainFrame: false, host: ""))
    }

    // Issue #12: saving the editor keeps changes made elsewhere while it was open.
    func testEditsKeepChangesMadeWhileTheEditorWasOpen() {
        var current = ServiceConfig(kind: .zulip, name: "Old", url: URL(string: "https://a.example")!,
                                    zoom: 1.0, customIcon: false, enabled: true)
        // Changed from the sidebar while the editor was open:
        current.customIcon = true
        current.zoom = 1.5
        current.enabled = false
        let edits = ServiceEdits(name: "New", url: URL(string: "https://b.example")!, notifications: false,
                                 customUserAgent: "UA", autofill: false, enabled: nil,
                                 sleepAfterMinutes: 30, checkWhileAsleepMinutes: 60,
                                 helperCommand: "server", unreadSelector: ".badge")
        let saved = edits.applied(to: current)
        XCTAssertEqual(saved.name, "New")
        XCTAssertEqual(saved.url.absoluteString, "https://b.example")
        XCTAssertFalse(saved.notifications)
        XCTAssertEqual(saved.customUserAgent, "UA")
        XCTAssertFalse(saved.autofill)
        XCTAssertEqual(saved.sleepAfterMinutes, 30)
        XCTAssertEqual(saved.checkWhileAsleepMinutes, 60)
        XCTAssertEqual(saved.helperCommand, "server")
        XCTAssertEqual(saved.unreadSelector, ".badge")
        // Kept:
        XCTAssertTrue(saved.customIcon)
        XCTAssertEqual(saved.zoom, 1.5)
        XCTAssertFalse(saved.enabled)
        XCTAssertEqual(saved.id, current.id)
        XCTAssertEqual(saved.kind, .zulip)

        var toggled = edits
        toggled.enabled = true
        XCTAssertTrue(toggled.applied(to: current).enabled)
    }
}
