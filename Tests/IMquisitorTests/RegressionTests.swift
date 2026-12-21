import AppKit
import Foundation
import JavaScriptCore
import XCTest
@testable import IMquisitor

// Regression tests for bugs found in a code review (December 2026).
//
// Each test states the correct behaviour. While a bug is open, its failing assertion is wrapped
// in `XCTExpectFailure(knownBug(N))`: the failure is reported as expected and CI stays green.
// Expected failures are strict, so once the bug is fixed the test fails with "expected failure
// but none recorded". Then remove the `XCTExpectFailure` wrapper (keep the assertion).
//
// XCTSkip means the test could not set up the situation (the message says why); it is not a
// verdict either way.

/// The reason string for `XCTExpectFailure` of an open bug.
func knownBug(_ number: Int) -> String {
    "known bug #\(number): https://github.com/ondrik/imquisitor/issues/\(number)"
}

final class RegressionTests: XCTestCase {

    // MARK: Unread counts from page titles (#1)

    /// imqParseTitle must not turn a long number in brackets into a huge count: ServiceSession
    /// converts it with NSNumber.intValue (no range check).
    func testTitleParser_hugeBracketCountIsBounded() throws {
        let context = try XCTUnwrap(JSContext())
        context.evaluateScript(UserScripts.titleParser)
        let result = context.objectForKeyedSubscript("imqParseTitle")
            .call(withArguments: ["Order (99999999999999999999) - Shop"])
        let direct = result?.objectForKeyedSubscript("direct").toDouble() ?? 0
        // The same conversion ServiceSession's "unread" handler applies to payload["direct"].
        let asInt = NSNumber(value: direct).intValue
        XCTAssertLessThanOrEqual(direct, 99_999,
                                 "imqParseTitle returned \(direct); ServiceSession would store \(asInt)")
    }

    // MARK: Numbers in Gmail's message titles (#36)

    private func titleCount(_ title: String) throws -> Int {
        let context = try XCTUnwrap(JSContext())
        var error: String?
        context.exceptionHandler = { _, exception in error = exception?.toString() }
        context.evaluateScript(UserScripts.titleParser)
        if let error { throw XCTSkip("titleParser did not load: \(error)") }
        let result = try XCTUnwrap(context.objectForKeyedSubscript("imqParseTitle").call(withArguments: [title]))
        return Int(result.objectForKeyedSubscript("direct").toInt32())
    }

    /// Control: Gmail's folder titles still give the count, also for localized inbox names.
    func testTitleParser_gmailInboxCount() throws {
        XCTAssertEqual(try titleCount("Inbox (3) - me@example.com - Gmail"), 3)
        XCTAssertEqual(try titleCount("Posteingang (4) - me@example.com - Gmail"), 4)
        XCTAssertEqual(try titleCount("Doručená pošta (7) - me@example.com - Gmail"), 7)
    }

    /// Gmail has no DOM counter; while a message is open its title is
    /// "<subject> - <account> - Gmail", and numbers in the subject are not unread counts.
    func testTitleParser_numbersInMessageSubjectAreNotUnreadCounts() throws {
        XCTAssertNotEqual(try titleCount("Tax return (2024) - me@example.com - Gmail"), 2024)
        XCTAssertNotEqual(try titleCount("Re: [4521] Server down - me@example.com - Gmail"), 4521)
        XCTAssertNotEqual(try titleCount("Fwd: 3 unread invoices - me@example.com - Gmail"), 3)
    }

    // MARK: Google account switching (#37)

    /// A Gmail thread link posted in a Google Chat message is not an account switch of the
    /// Chat service: a click must go to the browser, not replace the Chat view with Gmail.
    func testAccountSwitch_gmailThreadLinkInGoogleChatIsNotAnAccountSwitch() {
        let chat = ServiceConfig(kind: .googleChat, name: "Google Chat", url: URL(string: "https://chat.google.com/")!)
        XCTAssertFalse(chat.isAccountSwitchURL(URL(string: "https://mail.google.com/mail/u/0/#inbox/FMfcgzQXJWDsKmHq")!))
        XCTAssertFalse(chat.isAccountSwitchURL(URL(string: "https://mail.google.com/mail/u/1/#inbox/FMfcgzQXJWDsKmHq")!))
        // Chat's own account menu still switches in place.
        XCTAssertTrue(chat.isAccountSwitchURL(URL(string: "https://chat.google.com/u/1/")!))
        XCTAssertTrue(chat.isAccountSwitchURL(URL(string: "https://chat.google.com/?authuser=1")!))
    }

    /// A link to the account already shown is not a switch either (e.g. a Gmail thread link
    /// in a message, or a Meet link with ?authuser=0 during a call on account 0).
    func testAccountSwitch_sameAccountIsNotASwitch() {
        let gmail = ServiceConfig(kind: .gmail, name: "Gmail", url: URL(string: "https://mail.google.com/mail/u/0/")!)
        let shown = URL(string: "https://mail.google.com/mail/u/0/#inbox")!
        XCTAssertFalse(gmail.isAccountSwitchURL(URL(string: "https://mail.google.com/mail/u/0/#inbox/FMfcgzQXJWDsKmHq")!,
                                                from: shown))
        XCTAssertTrue(gmail.isAccountSwitchURL(URL(string: "https://mail.google.com/mail/u/1/")!, from: shown))
        let meet = ServiceConfig(kind: .googleMeet, name: "Meet", url: URL(string: "https://meet.google.com/")!)
        XCTAssertFalse(meet.isAccountSwitchURL(URL(string: "https://meet.google.com/abc-defg-hij?authuser=0")!,
                                               from: URL(string: "https://meet.google.com/xyz-abcd-efg?authuser=0")!))
        XCTAssertTrue(meet.isAccountSwitchURL(URL(string: "https://meet.google.com/?authuser=1")!,
                                              from: URL(string: "https://meet.google.com/?authuser=0")!))
        // The page doesn't say which account it shows: a link naming one may be a switch.
        XCTAssertTrue(meet.isAccountSwitchURL(URL(string: "https://meet.google.com/?authuser=1")!,
                                              from: URL(string: "https://meet.google.com/landing")!))
    }

    // MARK: services.json with one bad entry (#2)

    func testLoadServices_oneBadEntryKeepsTheOthers() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("services.json")
        // The second entry has no "name".
        let json = """
        [{"id":"0F6A5E0C-3C3B-4F5B-9E36-2B1D9A3F7E11","name":"Good","url":"https://chat.example.com"},
         {"id":"0F6A5E0C-3C3B-4F5B-9E36-2B1D9A3F7E12","url":"https://broken.example.com"}]
        """
        try Data(json.utf8).write(to: file)
        let loaded = Storage.loadServices(from: file)
        XCTAssertEqual(loaded.map(\.name), ["Good"], "one bad entry dropped the whole list")
    }

    // MARK: Release notes (#5, #6)

    /// The layout of the published v0.2.4 notes: a second paragraph of a list item.
    func testReleaseNotes_indentedParagraphAfterBlankLineIsNotJoinedToNestedBullet() {
        let notes = "- **Restart**:\n  - in the background;\n  - while you're using it, instead.\n\n"
            + "  Automatic restarting can be turned off.\n\nThe first upgrade."
        let blocks = ReleaseNotesMarkdown.blocks(notes)
        XCTAssertTrue(blocks.contains(.bullet(level: 1, text: "while you're using it, instead.")),
                      "blocks: \(blocks)")
        XCTAssertFalse(blocks.contains(.bullet(level: 1,
                                               text: "while you're using it, instead. Automatic restarting can be turned off.")),
                       "blocks: \(blocks)")
        XCTAssertTrue(blocks.contains(.paragraph("Automatic restarting can be turned off.")), "blocks: \(blocks)")
    }

    func testAutolink_trailingPeriodIsNotPartOfTheLink() {
        let text = ReleaseNotesMarkdown.inline("See https://example.com/foo.")
        XCTAssertEqual(String(text.characters), "See https://example.com/foo.")
        XCTAssertEqual(text.runs.compactMap { $0.link }, [URL(string: "https://example.com/foo")!])
    }

    func testAutolink_urlInCodeSpanIsLeftAlone() {
        let text = ReleaseNotesMarkdown.inline("Run `curl -L https://example.com/x | sh`")
        XCTAssertEqual(String(text.characters), "Run curl -L https://example.com/x | sh")
        XCTAssertTrue(text.runs.compactMap { $0.link }.isEmpty)
    }

    func testAutolink_keepsOtherLinksAndCode() {
        XCTAssertEqual(ReleaseNotesMarkdown.autolink("See https://x.y/a, then `b` and [c](https://c.d) or <https://e.f>."),
                       "See [https://x.y/a](https://x.y/a), then `b` and [c](https://c.d) or <https://e.f>.")
        XCTAssertEqual(ReleaseNotesMarkdown.autolink("compare/v0.2.4...v0.2.5: https://g.h/compare/v0.2.4...v0.2.5"),
                       "compare/v0.2.4...v0.2.5: [https://g.h/compare/v0.2.4...v0.2.5](https://g.h/compare/v0.2.4...v0.2.5)")
        XCTAssertEqual(ReleaseNotesMarkdown.autolink("no links"), "no links")
    }

    func testAutolink_urlInLinkTextIsNotNested() {
        let text = ReleaseNotesMarkdown.inline("[see https://a.b/c](https://a.b/c)")
        XCTAssertEqual(String(text.characters), "see https://a.b/c")
        XCTAssertEqual(text.runs.compactMap { $0.link }, [URL(string: "https://a.b/c")!])
    }

    // MARK: Helper command ("Run with IMquisitor", #3)

    /// Runs a command the way LocalHelpers.launch does: /bin/sh with LocalHelpers.shellArguments.
    private func runAsHelper(_ command: String) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = LocalHelpers.shellArguments(for: command)
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    private var shellName: String {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: "/private/var/select/sh")) ?? "unknown"
    }

    /// Control: checks the harness.
    func testHelperCommand_plainCommandStarts() throws {
        let run = try runAsHelper("echo HELPER-STARTED")
        XCTAssertTrue(run.output.contains("HELPER-STARTED"), "status \(run.status), output: \(run.output)")
    }

    func testHelperCommand_envAssignmentPrefixStarts() throws {
        let run = try runAsHelper("IMQ_TEST=1 echo HELPER-STARTED")
        XCTAssertTrue(run.output.contains("HELPER-STARTED"),
                      "/bin/sh -> \(shellName): status \(run.status), output: \(run.output)")
    }

    func testHelperCommand_cdThenCommandStarts() throws {
        let run = try runAsHelper("cd /tmp && echo HELPER-STARTED")
        XCTAssertTrue(run.output.contains("HELPER-STARTED"),
                      "/bin/sh -> \(shellName): status \(run.status), output: \(run.output)")
    }

    func testHelperCommand_envAssignmentReachesTheProgram() throws {
        let run = try runAsHelper("IMQ_TEST=works /usr/bin/printenv IMQ_TEST")
        XCTAssertEqual(run.output.trimmingCharacters(in: .whitespacesAndNewlines), "works", "status \(run.status)")
    }

    func testHelperShellArguments() {
        XCTAssertEqual(LocalHelpers.shellArguments(for: "imquisitor-line serve"), ["-c", "exec imquisitor-line serve"])
        XCTAssertEqual(LocalHelpers.shellArguments(for: "FOO=1 BAR=2 server -p 1"),
                       ["-c", "exec /usr/bin/env FOO=1 BAR=2 server -p 1"])
        XCTAssertEqual(LocalHelpers.shellArguments(for: "cd ~/x && ./server"), ["-c", "cd ~/x && ./server"])
        XCTAssertEqual(LocalHelpers.shellArguments(for: "server > log.txt"), ["-c", "server > log.txt"])
    }

    func testHelperBackoff() {
        XCTAssertEqual(LocalHelpers.backoff(afterFailures: 1), 15)
        XCTAssertEqual(LocalHelpers.backoff(afterFailures: 2), 30)
        XCTAssertEqual(LocalHelpers.backoff(afterFailures: 4), 120)
        XCTAssertEqual(LocalHelpers.backoff(afterFailures: 20), 600)
    }

    // MARK: Site icons from .ico files

    private static func append16(_ value: Int, to data: inout Data) {
        data.append(UInt8(value & 0xff))
        data.append(UInt8((value >> 8) & 0xff))
    }

    private static func append32(_ value: Int, to data: inout Data) {
        for shift in [0, 8, 16, 24] { data.append(UInt8((value >> shift) & 0xff)) }
    }

    private static func png(side: Int) throws -> Data {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                 isPlanar: false, colorSpaceName: .deviceRGB,
                                                 bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.red.setFill()
        NSRect(x: 0, y: 0, width: side, height: side).fill()
        NSGraphicsContext.restoreGraphicsState()
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    /// An .ico file with PNG entries in the given order (favicons usually list 16 px first).
    private static func ico(sides: [Int]) throws -> Data {
        let images = try sides.map { try png(side: $0) }
        var data = Data()
        append16(0, to: &data)
        append16(1, to: &data)
        append16(images.count, to: &data)
        var offset = 6 + 16 * images.count
        for (side, image) in zip(sides, images) {
            data.append(UInt8(side >= 256 ? 0 : side))
            data.append(UInt8(side >= 256 ? 0 : side))
            data.append(0)
            data.append(0)
            append16(1, to: &data)
            append16(32, to: &data)
            append32(image.count, to: &data)
            append32(offset, to: &data)
            offset += image.count
        }
        for image in images { data.append(image) }
        return data
    }

    /// Storage.saveIcon keeps the largest image of a multi-size .ico (checked: not a bug).
    func testSiteIcon_multiSizeIcoIsSavedAtLargestSize() throws {
        // ServiceSession.loadIcon reads downloaded icons with NSImage(data:), as here.
        let image = try XCTUnwrap(NSImage(data: try Self.ico(sides: [16, 32, 48])),
                                  "the ICO could not be read")
        let inputSizes = image.representations.map { $0.pixelsWide }
        guard inputSizes.max() == 48 else { throw XCTSkip("ICO decoded as \(inputSizes)") }
        let id = UUID()
        defer { Storage.deleteIcon(id) }
        Storage.saveIcon(image, for: id)
        let saved = try XCTUnwrap(Storage.loadIcon(id), "saveIcon wrote nothing")
        let savedSize = saved.representations.map { $0.pixelsWide }.max() ?? 0
        XCTAssertGreaterThanOrEqual(savedSize, 48,
                                    "ICO with \(inputSizes) px images was saved as a \(savedSize) px PNG")
    }
}

// MARK: - Badge overflow (#1; runs in a child process, because the bug is a crash)

final class BadgeOverflowRegressionTests: XCTestCase {
    private static let childKey = "IMQ_REGRESSION_CHILD"
    private static let marker = "IMQ_REGRESSION_CHILD_RESULT="

    /// Only does something in the child process started by the test below.
    func testBadgeTextOverflow_childBody() {
        guard ProcessInfo.processInfo.environment[Self.childKey] == "badgeText" else { return }
        let text = AppModel.badgeText(for: [Unread(direct: Int.max), Unread(direct: 1)])
        print(Self.marker + (text ?? "nil"))
        fflush(stdout)
    }

    /// AppModel.badgeText adds the counts with a checked `+`: Int.max (what a huge page
    /// count becomes) plus any other count traps. The child process must not crash.
    func testBadgeText_hugeUnreadCountDoesNotCrash() throws {
        let bundle = Bundle(for: BadgeOverflowRegressionTests.self).bundlePath
        guard bundle.hasSuffix(".xctest") else { throw XCTSkip("test bundle path is \(bundle)") }
        let spec = "IMquisitorTests.BadgeOverflowRegressionTests/testBadgeTextOverflow_childBody"
        let argv0 = ProcessInfo.processInfo.arguments.first ?? ""
        let process = Process()
        if argv0.hasPrefix("/"), argv0.hasSuffix("xctest") {
            process.executableURL = URL(fileURLWithPath: argv0)
            process.arguments = ["-XCTest", spec, bundle]
        } else {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
            process.arguments = ["xctest", "-XCTest", spec, bundle]
        }
        var environment = ProcessInfo.processInfo.environment
        environment[Self.childKey] = "badgeText"
        process.environment = environment
        let log = FileManager.default.temporaryDirectory
            .appendingPathComponent("imq-regression-child-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: log) }
        let handle = try FileHandle(forWritingTo: log)
        process.standardOutput = handle
        process.standardError = handle
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let deadline = Date().addingTimeInterval(180)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.1) }
        if process.isRunning {
            process.terminate()
            throw XCTSkip("child process timed out")
        }
        try? handle.close()
        let output = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        let finished = output.contains(Self.marker)
        let crashed = process.terminationReason == .uncaughtSignal
            || output.contains("overflow") || output.contains("crash") || output.contains("signal")
        if !finished && !crashed {
            throw XCTSkip("child did not run the test: status \(process.terminationStatus)\n\(output.suffix(2000))")
        }
        XCTAssertTrue(finished,
                      "badgeText([Int.max, 1]) crashed the process: reason \(process.terminationReason.rawValue), "
                      + "status \(process.terminationStatus)\n\(output.suffix(2000))")
    }
}
