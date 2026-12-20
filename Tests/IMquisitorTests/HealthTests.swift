import Carbon.HIToolbox
import XCTest
@testable import IMquisitor

final class HealthTests: XCTestCase {
    func testCrashLogStopsAfterRepeatedCrashes() {
        var log = CrashLog()
        let start = Date()
        XCTAssertTrue(log.record(at: start))
        XCTAssertTrue(log.record(at: start.addingTimeInterval(10)))
        XCTAssertTrue(log.record(at: start.addingTimeInterval(20)))
        XCTAssertFalse(log.record(at: start.addingTimeInterval(30)))
        // Long after, a crash is a fresh start again.
        XCTAssertTrue(log.record(at: start.addingTimeInterval(30 + 6 * 60)))
    }

    func testHangPolicy() {
        XCTAssertEqual(HangPolicy.action(silence: 0, visible: false), .none)
        XCTAssertEqual(HangPolicy.action(silence: 10, visible: true), .none)
        XCTAssertEqual(HangPolicy.action(silence: 30, visible: false), .mark)
        // The service you look at is never restarted without asking.
        XCTAssertEqual(HangPolicy.action(silence: 600, visible: true), .mark)
        XCTAssertEqual(HangPolicy.action(silence: 130, visible: false), .restart)
    }

    func testMemoryFormat() {
        XCTAssertEqual(ProcessMemory.format(0), "0 MB")
        XCTAssertEqual(ProcessMemory.format(85 * 1_048_576), "85 MB")
        XCTAssertEqual(ProcessMemory.format(1536 * 1_048_576), "1.5 GB")
    }

    func testFootprintOfOwnProcess() {
        let bytes = ProcessMemory.footprint(of: getpid())
        XCTAssertNotNil(bytes)
        XCTAssertGreaterThan(bytes ?? 0, 1_000_000)
    }
}

final class HotKeyTests: XCTestCase {
    func testDisplay() {
        let all = UInt32(controlKey | optionKey | cmdKey)
        XCTAssertEqual(HotKeyShortcut(keyCode: UInt32(kVK_ANSI_I), modifiers: all, keyLabel: "i").display, "⌃⌥⌘I")
        // Stored without its character: the US layout name.
        XCTAssertEqual(HotKeyShortcut(keyCode: UInt32(kVK_ANSI_I), modifiers: UInt32(cmdKey)).display, "⌘I")
        // The recorded character wins (e.g. a Czech keyboard).
        XCTAssertEqual(HotKeyShortcut(keyCode: UInt32(kVK_ANSI_2), modifiers: UInt32(optionKey), keyLabel: "ě").display, "⌥Ě")
        XCTAssertEqual(HotKeyShortcut(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey), keyLabel: " ").display, "⌃Space")
        XCTAssertEqual(HotKeyShortcut(keyCode: UInt32(kVK_F5), modifiers: UInt32(cmdKey | shiftKey)).display, "⇧⌘F5")
    }

    func testUsable() {
        XCTAssertFalse(HotKeyShortcut(keyCode: UInt32(kVK_ANSI_A), modifiers: 0).isUsable)
        XCTAssertFalse(HotKeyShortcut(keyCode: UInt32(kVK_ANSI_A), modifiers: UInt32(shiftKey)).isUsable)
        XCTAssertTrue(HotKeyShortcut(keyCode: UInt32(kVK_ANSI_A), modifiers: UInt32(optionKey)).isUsable)
    }

    func testCarbonModifiers() {
        XCTAssertEqual(HotKeyShortcut.carbonModifiers([.command, .shift]), UInt32(cmdKey | shiftKey))
        XCTAssertEqual(HotKeyShortcut.carbonModifiers([]), 0)
    }
}

@MainActor
final class EditorLabelTests: XCTestCase {
    func testLabels() {
        XCTAssertEqual(ServiceEditor.checkLabel(0), "Never")
        XCTAssertEqual(ServiceEditor.checkLabel(1440), "Once a day")
        XCTAssertEqual(ServiceEditor.checkLabel(60), "Every 1 hour")
        XCTAssertEqual(ServiceEditor.checkLabel(5), "Every 5 minutes")
        XCTAssertEqual(ServiceEditor.sleepLabel(120), "2 hours")
        XCTAssertEqual(ServiceEditor.sleepLabel(90), "90 minutes")
    }

    func testChoicesKeepAHandSetValue() {
        XCTAssertTrue(ServiceEditor.checkChoices(including: 7).contains(7))
        XCTAssertEqual(ServiceEditor.checkChoices(including: 60).filter { $0 == 60 }.count, 1)
    }
}
