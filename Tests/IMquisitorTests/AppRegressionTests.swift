import AppKit
import Foundation
import XCTest
@testable import IMquisitor

// Regression tests for bugs in the app model, the editor and the release workflow found in the
// second review (December 2026). See RegressionTests.swift for the conventions.

// MARK: - Icon from link (#45)

final class IconLinkRegressionTests: XCTestCase {
    func testHostWithPortWithoutSchemeIsAccepted() {
        // A plain host without a port gets https:// added.
        XCTAssertEqual(Storage.imageURL(from: "example.com/logo.png")?.absoluteString,
                       "https://example.com/logo.png")

        let local = Storage.imageURL(from: "localhost:8080/logo.png")
        XCTAssertNotNil(local, "host:port without a scheme should be treated like any other scheme-less address")
        XCTAssertEqual(local?.scheme, "https")
        XCTAssertEqual(local?.host, "localhost")
        XCTAssertEqual(local?.port, 8080)

        let remote = Storage.imageURL(from: "chat.example.com:8443/logo.png")
        XCTAssertNotNil(remote)
        XCTAssertEqual(remote?.scheme, "https")
        XCTAssertEqual(remote?.host, "chat.example.com")
        XCTAssertEqual(remote?.port, 8443)
    }

    func testExplicitSchemesStillWork() {
        XCTAssertEqual(Storage.imageURL(from: "http://localhost:8080/logo.png")?.scheme, "http")
        XCTAssertEqual(Storage.imageURL(from: "data:image/png;base64,iVBORw0KGgo=")?.scheme, "data")
        XCTAssertEqual(Storage.imageURL(from: "file:///tmp/logo.png")?.scheme, "file")
        XCTAssertNil(Storage.imageURL(from: "ftp://example.com/logo.png"))
        XCTAssertNil(Storage.imageURL(from: "  "))
    }
}
