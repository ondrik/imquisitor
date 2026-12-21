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

// MARK: - Release workflow (#42)

final class ReleaseWorkflowRegressionTests: XCTestCase {
    /// .github/workflows/release.yml, found from this file's location (Tests/IMquisitorTests/<file>).
    private func releaseWorkflow() throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = root.appendingPathComponent(".github/workflows/release.yml")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw XCTSkip("release.yml not found at \(url.path)")
        }
        return text
    }

    /// A tag must not publish a release (and push the Homebrew cask) without the tests passing.
    func testReleaseWorkflowRunsTestsBeforePublishing() throws {
        let workflow = try releaseWorkflow()
        let test = try XCTUnwrap(workflow.range(of: "swift test"),
                                 "release.yml builds, publishes and bumps the cask without running `swift test`")
        let publish = try XCTUnwrap(workflow.range(of: "gh release create"))
        XCTAssertLessThan(test.lowerBound, publish.lowerBound, "the tests run after the release is published")
    }

    /// make-app.sh stamps the version only for tags like v1.2.3; others (v0.4.0-rc1) would ship
    /// an app that reports the placeholder version and keeps offering itself as an update.
    func testReleaseWorkflowOnlyAcceptsVersionTags() throws {
        let workflow = try releaseWorkflow()
        for anyTag in ["tags: ['v*']", "tags: [\"v*\"]", "- 'v*'", "- \"v*\"", "- v*"] {
            XCTAssertFalse(workflow.contains(anyTag), "release.yml publishes any v* tag (\(anyTag))")
        }
        XCTAssertTrue(workflow.contains("v[0-9]+.[0-9]+.[0-9]+"), "release.yml does not restrict tags to vX.Y.Z")
    }
}
