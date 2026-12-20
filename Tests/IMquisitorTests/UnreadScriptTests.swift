import JavaScriptCore
import XCTest
@testable import IMquisitor

/// The unread detection runs in the page; these tests run its pure parts in JavaScriptCore.
final class UnreadScriptTests: XCTestCase {
    private func context() throws -> JSContext {
        let context = try XCTUnwrap(JSContext())
        var error: String?
        context.exceptionHandler = { _, exception in error = exception?.toString() }
        context.evaluateScript(UserScripts.titleParser)
        context.evaluateScript(UserScripts.domCounters)
        XCTAssertNil(error)
        return context
    }

    private func unread(_ value: JSValue?) -> Unread {
        Unread(direct: Int(value?.objectForKeyedSubscript("direct").toInt32() ?? -1),
               indirect: value?.objectForKeyedSubscript("indirect").toBool() ?? false)
    }

    private func title(_ text: String) throws -> Unread {
        unread(try context().objectForKeyedSubscript("imqParseTitle").call(withArguments: [text]))
    }

    func testTitleCounts() throws {
        XCTAssertEqual(try title("(3) Discord"), Unread(direct: 3))
        XCTAssertEqual(try title("(99+) X"), Unread(direct: 99))
        XCTAssertEqual(try title("Inbox (12) - someone@example.com - Gmail"), Unread(direct: 12))
        XCTAssertEqual(try title("Element [5]"), Unread(direct: 5))
        XCTAssertEqual(try title("4 unread - Chat"), Unread(direct: 4))
    }

    // Issue #1: long numbers in a title are not unread counts.
    func testTitleIgnoresHugeNumbers() throws {
        XCTAssertEqual(try title("Order (99999999999999999999) - Shop"), Unread())
        XCTAssertEqual(try title("Ticket [123456]"), Unread())
        XCTAssertEqual(try title("123456 unread"), Unread())
        XCTAssertEqual(try title("(12345) Inbox"), Unread(direct: 12345))
    }

    func testTitleDots() throws {
        XCTAssertEqual(try title("• Discord"), Unread(indirect: true))
        XCTAssertEqual(try title("* Town Square - Mattermost"), Unread(indirect: true))
        XCTAssertEqual(try title("(*) Reddit"), Unread(indirect: true))
    }

    func testTitleNothing() throws {
        XCTAssertEqual(try title("Discord"), Unread())
        XCTAssertEqual(try title(""), Unread())
    }

    func testMergePrefersThePageCount() throws {
        let merge = try context().objectForKeyedSubscript("imqMerge")
        XCTAssertEqual(unread(merge?.call(withArguments: [["direct": 2, "indirect": false],
                                                          ["direct": 7, "indirect": false]])), Unread(direct: 2))
        // Nothing counted on the page: the title's count stays.
        XCTAssertEqual(unread(merge?.call(withArguments: [["direct": 0, "indirect": true],
                                                          ["direct": 7, "indirect": false]])),
                       Unread(direct: 7, indirect: true))
        XCTAssertEqual(unread(merge?.call(withArguments: [NSNull(), ["direct": 1, "indirect": false]])),
                       Unread(direct: 1))
    }

    /// A stand-in for `document` that answers querySelectorAll from a table.
    private static let fakeDocument = """
    function fakeDocument(table) {
      function el(text, attrs) {
        return { textContent: text, dataset: attrs || {},
                 getAttribute: function (name) { return (attrs || {})[name] || null; },
                 querySelector: function (sel) { return (attrs || {})[sel] || null; } };
      }
      var doc = {
        querySelectorAll: function (sel) { return (table[sel] || []).map(function (t) { return typeof t === 'string' ? el(t) : t; }); },
        querySelector: function (sel) { return doc.querySelectorAll(sel)[0] || null; }
      };
      doc.el = el;
      return doc;
    }
    """

    func testUserSelectorAddsUpNumbers() throws {
        let context = try self.context()
        context.evaluateScript(Self.fakeDocument)
        let result = context.evaluateScript("""
            imqCounters(fakeDocument({ '.badge': ['3', ' 12 ', '1,000', ''] }), { pathname: '/' }).selector('.badge')
            """)
        XCTAssertEqual(unread(result), Unread(direct: 1015, indirect: true))
        let none = context.evaluateScript("""
            imqCounters(fakeDocument({}), { pathname: '/' }).selector('.badge')
            """)
        XCTAssertTrue(none?.isNull ?? false)
    }

    func testTelegramWebKSeparatesGroups() throws {
        let context = try self.context()
        context.evaluateScript(Self.fakeDocument)
        let result = context.evaluateScript("""
            (function () {
              var d = fakeDocument({});
              var person = d.el('', { peerId: '42', '.dialog-subtitle-badge': d.el('2') });
              var group = d.el('', { peerId: '-7', '.dialog-subtitle-badge': d.el('5') });
              var doc = fakeDocument({ '.rp:not(.is-muted)': [person, group] });
              return imqCounters(doc, { pathname: '/k/' }).telegram();
            })()
            """)
        XCTAssertEqual(unread(result), Unread(direct: 2, indirect: true))
    }

    /// Every injected script must at least parse.
    func testScriptsAreValidJavaScript() throws {
        var scripts = [UserScripts.notificationShim, UserScripts.autofill, UserScripts.iconFinder]
        for kind in ServiceKind.allCases {
            scripts.append(UserScripts.unreadCounter(kind: kind, selector: nil))
        }
        scripts.append(UserScripts.unreadCounter(kind: .custom, selector: #"a[title="it's \ odd"] .count"#))
        for script in scripts {
            let context = try XCTUnwrap(JSContext())
            var error: String?
            context.exceptionHandler = { _, exception in error = exception?.toString() }
            // Compiles without running (no window or document here).
            context.objectForKeyedSubscript("Function").construct(withArguments: [script])
            XCTAssertNil(error, String(script.prefix(120)))
            XCTAssertFalse(script.contains("__IMQ_SETTINGS__"))
        }
    }
}
