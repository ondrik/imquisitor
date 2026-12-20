import XCTest
@testable import IMquisitor

final class ReleaseNotesTests: XCTestCase {
    func testBlocks() {
        let notes = """
        ### New
        - **Find in page**: `⌘F` searches.
        - Update check:
          - Homebrew installs: it copies the command;
          - other installs: installs in place.
        - A bullet that is
          wrapped over two lines.

        Some text
        on two lines.

        ```sh
        brew upgrade --cask ondrik/tap/imquisitor
        ```
        **Full Changelog**: https://github.com/ondrik/imquisitor/compare/v0.2.4...v0.2.5
        """
        XCTAssertEqual(ReleaseNotesMarkdown.blocks(notes), [
            .heading("New"),
            .bullet(level: 0, text: "**Find in page**: `⌘F` searches."),
            .bullet(level: 0, text: "Update check:"),
            .bullet(level: 1, text: "Homebrew installs: it copies the command;"),
            .bullet(level: 1, text: "other installs: installs in place."),
            .bullet(level: 0, text: "A bullet that is wrapped over two lines."),
            .paragraph("Some text on two lines."),
            .code("brew upgrade --cask ondrik/tap/imquisitor"),
            .paragraph("**Full Changelog**: https://github.com/ondrik/imquisitor/compare/v0.2.4...v0.2.5"),
        ])
    }

    func testInlineLinks() {
        let bare = ReleaseNotesMarkdown.inline("See https://example.com/x now")
        XCTAssertEqual(String(bare.characters), "See https://example.com/x now")
        XCTAssertEqual(bare.runs.compactMap { $0.link }.first, URL(string: "https://example.com/x"))

        let md = ReleaseNotesMarkdown.inline("A [link](https://example.com/y) and **bold**")
        XCTAssertEqual(String(md.characters), "A link and bold")
        XCTAssertEqual(md.runs.compactMap { $0.link }, [URL(string: "https://example.com/y")!])
    }

    func testDecode() throws {
        let json = """
        [{"tag_name":"v0.3.1","body":"### Changed\\n- x","html_url":"https://github.com/ondrik/imquisitor/releases/tag/v0.3.1",
          "published_at":"2026-12-20T15:23:05Z","draft":false,"prerelease":false},
         {"tag_name":"v0.3.2","body":null,"html_url":"https://github.com/x","published_at":null,"draft":true,"prerelease":false}]
        """
        let releases = try ReleaseNotesLoader.decode(Data(json.utf8))
        XCTAssertEqual(releases.count, 1)
        XCTAssertEqual(releases[0].version, "0.3.1")
        XCTAssertNotNil(releases[0].date)
        XCTAssertEqual(releases[0].body, "### Changed\n- x")
    }
}
