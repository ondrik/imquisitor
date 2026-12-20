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
}
