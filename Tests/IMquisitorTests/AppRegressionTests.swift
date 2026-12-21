import AppKit
import Combine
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

// MARK: - AppModel tests on the real services.json

/// AppModel reads and writes the real services.json and the selected service. Call the
/// returned closure (in a `defer`) to put both back as they were before the test.
private func preserveServicesFile() -> () -> Void {
    let file = Storage.servicesFile
    let original = try? Data(contentsOf: file)
    let selectedKey = "selectedService"
    let originalSelected = UserDefaults.standard.string(forKey: selectedKey)
    return {
        if let original {
            try? original.write(to: file, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: file)
        }
        UserDefaults.standard.set(originalSelected, forKey: selectedKey)
    }
}

/// A disabled service (no web view is created for it), added to the model and selected.
@MainActor
private func addTestService(to model: AppModel, name: String, zoom: Double? = nil) throws -> ServiceConfig {
    let url = try XCTUnwrap(URL(string: "http://127.0.0.1:9/imq-test"))
    let config = ServiceConfig(kind: .custom, name: name, url: url, notifications: true,
                               zoom: zoom, autofill: false, enabled: false)
    model.add(config)
    guard model.selectedService?.id == config.id else {
        throw XCTSkip("could not select the test service")
    }
    return config
}

// MARK: - Zoom at its limits (#39)

@MainActor
final class ZoomLimitRegressionTests: XCTestCase {
    private func checkNoOpZoom(startZoom: Double, factor: Double) throws {
        _ = NSApplication.shared
        let restore = preserveServicesFile()
        defer { restore() }
        let model = AppModel()
        _ = try addTestService(to: model, name: "Zoom limit test", zoom: startZoom)
        XCTAssertEqual(model.selectedService?.zoom, startZoom)

        // Watch for writes and for republished service lists.
        let file = Storage.servicesFile
        try? FileManager.default.removeItem(at: file)
        var published = 0
        let sink = model.$services.dropFirst().sink { _ in published += 1 }
        defer { sink.cancel() }

        for _ in 0..<5 { model.zoom(by: factor) }

        XCTAssertEqual(model.selectedService?.zoom, startZoom, "zoom moved past its limit")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path),
                       "zoom steps that change nothing (already at \(Int(startZoom * 100))%) rewrote services.json")
        XCTAssertEqual(published, 0,
                       "zoom steps that change nothing republished the service list \(published) times")
    }

    func testZoomInAtMaximumDoesNotSaveOrPublish() throws {
        try checkNoOpZoom(startZoom: 3.0, factor: 1.1)
    }

    func testZoomOutAtMinimumDoesNotSaveOrPublish() throws {
        try checkNoOpZoom(startZoom: 0.5, factor: 1 / 1.1)
    }

    func testActualSizeWithoutZoomDoesNotSave() throws {
        _ = NSApplication.shared
        let restore = preserveServicesFile()
        defer { restore() }
        let model = AppModel()
        _ = try addTestService(to: model, name: "Zoom reset test")
        let file = Storage.servicesFile
        try? FileManager.default.removeItem(at: file)
        model.zoom(by: nil)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "Actual Size at 100% rewrote services.json")
    }

    /// Control: a zoom step that changes the value is still applied and saved.
    func testZoomStepIsSaved() throws {
        _ = NSApplication.shared
        let restore = preserveServicesFile()
        defer { restore() }
        let model = AppModel()
        _ = try addTestService(to: model, name: "Zoom step test", zoom: 1.0)
        let file = Storage.servicesFile
        try? FileManager.default.removeItem(at: file)
        model.zoom(by: 1.1)
        XCTAssertEqual(model.selectedService?.zoom ?? 0, 1.1, accuracy: 0.0001)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }
}

// MARK: - Automatic restart with the editor open (#41)

@MainActor
final class OpenEditorBusyRegressionTests: XCTestCase {
    func testOpenEditorCountsAsBusyForAutomaticRestart() {
        _ = NSApplication.shared
        let model = AppModel()
        // No call and no editor: a restart would lose nothing.
        XCTAssertFalse(model.updates.isBusy(), "precondition: idle model reported busy")

        // The user opens "Add service" and starts typing.
        model.editorRequest = EditorRequest(existing: nil)
        XCTAssertTrue(model.updates.isBusy(),
                      "an open Add/Edit form is not treated as busy, so an automatic restart discards it")

        // Closing the editor makes the app idle again, so the 30 s check can restart later.
        model.editorRequest = nil
        XCTAssertFalse(model.updates.isBusy(), "closing the editor should make the model idle again")
    }
}

// MARK: - Automatic restart in the background (#33)

/// The automatic restart after an update happens only while IMquisitor is in the background,
/// so the new instance must not come to the front. Whether the new instance then keeps its
/// window in the background (AppDelegate.applicationDidFinishLaunching) can only be checked on
/// a Mac by hand.
final class BackgroundRelaunchRegressionTests: XCTestCase {
    func testAutomaticRestartRelaunchesInBackground() {
        let script = Relaunch.script(waitingFor: 4242, inBackground: true)
        XCTAssertTrue(script.contains("/usr/bin/open -g \"$0\""),
                      "the relaunch after an automatic restart activates the new instance: \(script)")
        XCTAssertTrue(script.contains("--args \(Relaunch.backgroundArgument)"),
                      "the new instance is not told that it was restarted in the background: \(script)")
        XCTAssertTrue(script.hasPrefix("while /bin/kill -0 4242 2>/dev/null; do"), script)
    }

    /// "Restart Now" and "Install and Restart" are clicked in IMquisitor: it comes back in front.
    func testRestartByTheUserRelaunchesInFront() {
        let script = Relaunch.script(waitingFor: 4242, inBackground: false)
        XCTAssertTrue(script.hasSuffix("/usr/bin/open \"$0\""), script)
        XCTAssertFalse(script.contains(Relaunch.backgroundArgument), script)
    }

    func testThisProcessIsNotABackgroundRelaunch() {
        XCTAssertFalse(Relaunch.isBackgroundRelaunch)
    }

    /// UpdateWatcher.restartIfIdle can't be run in a test (it terminates the process), so check
    /// in the source that it restarts in the background.
    func testRestartIfIdleRestartsInBackground() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = root.appendingPathComponent("Sources/IMquisitor/UpdateWatcher.swift")
        guard let source = try? String(contentsOf: url, encoding: .utf8) else {
            throw XCTSkip("cannot read \(url.path)")
        }
        XCTAssertTrue(source.contains("self.restart(inBackground: true)"),
                      "restartIfIdle does not restart in the background")
    }
}

// MARK: - Notifications while Settings or the editor covers the service (#38)

/// AppModel.postNotification drops a notification when isShowingPage is true. The real values
/// of NSApp.isActive and the key window need a running app; they are passed in here.
@MainActor
final class NotificationVisibilityRegressionTests: XCTestCase {
    func testNotificationsAreDroppedOnlyWhileTheServicePageIsShown() throws {
        _ = NSApplication.shared
        let restore = preserveServicesFile()
        defer { restore() }
        let model = AppModel()
        let config = try addTestService(to: model, name: "Notification test")
        let other = UUID()

        // Control: the main window is key and shows the service.
        XCTAssertTrue(model.isShowingPage(of: config.id, appActive: true, mainWindowKey: true))
        XCTAssertFalse(model.isShowingPage(of: other, appActive: true, mainWindowKey: true))
        XCTAssertFalse(model.isShowingPage(of: config.id, appActive: false, mainWindowKey: true))

        // A popup or call window of another service is key, not the main window.
        XCTAssertFalse(model.isShowingPage(of: config.id, appActive: true, mainWindowKey: false),
                       "notifications are dropped while another IMquisitor window is key")

        // Settings covers the service's page.
        model.openSettings()
        XCTAssertFalse(model.isShowingPage(of: config.id, appActive: true, mainWindowKey: true),
                       "notifications are dropped while Settings covers the service")
        model.closeSettings()

        // The edit page covers it.
        model.requestEditor(model.selectedService)
        XCTAssertFalse(model.isShowingPage(of: config.id, appActive: true, mainWindowKey: true),
                       "notifications are dropped while the editor covers the service")
        model.editorRequest = nil
        XCTAssertTrue(model.isShowingPage(of: config.id, appActive: true, mainWindowKey: true))
    }
}

// MARK: - Settings state after the add/edit page (#40)

/// The add/edit page replaces SettingsView in ContentOverlay, which drops the view's own state.
/// The tab, the Services selection and the release notes therefore live in AppModel; this checks
/// that opening and closing the editor from Settings keeps them. (Driving the SwiftUI TabView
/// itself from a test did not work on CI: the harness could not find its NSTabView.)
@MainActor
final class SettingsStateRegressionTests: XCTestCase {
    func testClosingEditorOpenedFromSettingsKeepsTabAndSelection() throws {
        _ = NSApplication.shared
        let restore = preserveServicesFile()
        defer { restore() }
        let model = AppModel()
        let config = try addTestService(to: model, name: "Settings state test")
        let releaseNotes = model.releaseNotes

        model.openSettings()
        model.settingsTab = .services
        model.settingsSelection = config.id

        // "Edit…" in Settings → Services, then Cancel.
        model.requestEditor(config)
        XCTAssertTrue(model.showingSettings, "requestEditor should keep Settings open underneath")
        model.editorRequest = nil
        XCTAssertEqual(model.settingsTab, .services, "Settings went back to another tab after the editor")
        XCTAssertEqual(model.settingsSelection, config.id, "the selected service was lost after the editor")

        // "+" in Settings → Services, then Cancel.
        model.requestEditor(nil)
        model.editorRequest = nil
        XCTAssertTrue(model.showingSettings)
        XCTAssertEqual(model.settingsTab, .services)
        XCTAssertEqual(model.settingsSelection, config.id)

        XCTAssertTrue(model.releaseNotes === releaseNotes, "the release notes would be downloaded again")
    }
}

// MARK: - Editor reads icons and the keychain once (#43)

/// ServiceEditor is rebuilt on every AppModel change and its body on every keystroke, so the
/// icons and the saved username are read once, by EditorRequest. Counting the reads inside the
/// SwiftUI view isn't possible from a test; this checks that the request holds what it read,
/// so the view no longer needs the files.
final class EditorRequestRegressionTests: XCTestCase {
    private func image() throws -> NSImage {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8,
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                 isPlanar: false, colorSpaceName: .deviceRGB,
                                                 bytesPerRow: 0, bitsPerPixel: 0))
        let image = NSImage(size: NSSize(width: 8, height: 8))
        image.addRepresentation(rep)
        return image
    }

    func testRequestLoadsIconsOnce() throws {
        let url = try XCTUnwrap(URL(string: "https://chat.example.com"))
        let config = ServiceConfig(kind: .custom, name: "Icon test", url: url, customIcon: true)
        defer { Storage.deleteIcon(config.id) }
        Storage.saveIcon(try image(), for: config.id)
        let stored = Storage.saveCustomIcon(try image(), for: config.id)
        guard stored != nil, Storage.loadIcon(config.id) != nil, Storage.loadCustomIcon(config.id) != nil else {
            throw XCTSkip("the test icons could not be stored")
        }

        let request = EditorRequest(existing: config)
        // The files go away (or change) while the editor is open: the request keeps what it read.
        Storage.deleteIcon(config.id)
        XCTAssertNotNil(request.websiteIcon)
        XCTAssertNotNil(request.customIcon)
        XCTAssertNil(request.savedUsername)
    }

    func testNewServiceRequestReadsNothing() {
        let request = EditorRequest(existing: nil)
        XCTAssertNil(request.websiteIcon)
        XCTAssertNil(request.customIcon)
        XCTAssertNil(request.savedUsername)
    }
}

// MARK: - "Forget Saved Login" (#44)

/// ServiceEditor.saveLogin applies ServiceEditor.loginChange to the keychain; the button and the
/// keychain itself can't be driven from a test.
@MainActor
final class ForgetLoginRegressionTests: XCTestCase {
    private func change(username: String, password: String = "", forgotten: Bool,
                        passwordRead: inout Bool) -> ServiceEditor.LoginChange {
        var read = false
        let result = ServiceEditor.loginChange(username: username, password: password, savedUsername: "alice",
                                               forgotten: forgotten, storedPassword: { read = true; return "secret" })
        passwordRead = read
        return result
    }

    func testForgottenPasswordIsNotSavedForANewUsername() {
        var read = false
        let result = change(username: "bob", forgotten: true, passwordRead: &read)
        XCTAssertEqual(result, .save(Credential(username: "bob", password: "")),
                       "after Forget Saved Login, the forgotten password was saved for the new username")
        XCTAssertFalse(read, "the forgotten password was read from the keychain")
    }

    func testForgottenLoginIsReplacedWhenTheSameUsernameIsTypedAgain() {
        var read = false
        XCTAssertEqual(change(username: "alice", forgotten: true, passwordRead: &read),
                       .save(Credential(username: "alice", password: "")),
                       "after Forget Saved Login, typing the old username kept the old login")
        XCTAssertFalse(read)
    }

    func testForgottenLoginWithEmptyFieldsIsDeleted() {
        var read = false
        XCTAssertEqual(change(username: " ", forgotten: true, passwordRead: &read), .delete)
    }

    func testForgottenLoginWithANewPassword() {
        var read = false
        XCTAssertEqual(change(username: "bob", password: "hunter2", forgotten: true, passwordRead: &read),
                       .save(Credential(username: "bob", password: "hunter2")))
        XCTAssertFalse(read)
    }

    /// Without Forget, a new username keeps the saved password, and an unchanged login stays.
    func testWithoutForgetThePasswordIsKept() {
        var read = false
        XCTAssertEqual(change(username: "bob", forgotten: false, passwordRead: &read),
                       .save(Credential(username: "bob", password: "secret")))
        XCTAssertTrue(read)
        XCTAssertEqual(change(username: "alice", forgotten: false, passwordRead: &read), .keep)
        XCTAssertEqual(ServiceEditor.loginChange(username: "", password: "", savedUsername: nil,
                                                 forgotten: false, storedPassword: { nil }), .keep)
        XCTAssertEqual(ServiceEditor.loginChange(username: "carol", password: "", savedUsername: nil,
                                                 forgotten: false, storedPassword: { nil }),
                       .save(Credential(username: "carol", password: "")))
    }
}
