import SwiftUI

/// The "What's New" tab of Settings: release notes of recent versions, loaded
/// from GitHub when the tab is opened.
@MainActor
final class ReleaseNotesLoader: ObservableObject {
    struct Release: Identifiable, Equatable {
        let version: String
        let date: Date?
        let body: String
        let page: URL
        var id: String { version }
    }

    enum State: Equatable {
        case idle, loading, loaded([Release]), failed(String)
    }

    @Published private(set) var state = State.idle

    private static let releasesAPI = URL(string: "https://api.github.com/repos/ondrik/imquisitor/releases?per_page=20")!

    func load(force: Bool = false) async {
        if case .loading = state { return }
        if case .loaded = state, !force { return }
        state = .loading
        var request = URLRequest(url: Self.releasesAPI, timeoutInterval: 30)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("IMquisitor/\(AppVersion.version)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                throw UpdateError("GitHub answered HTTP \(http.statusCode)")
            }
            state = .loaded(try Self.decode(data))
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    nonisolated static func decode(_ data: Data) throws -> [Release] {
        struct Item: Decodable {
            let tag_name: String
            let body: String?
            let html_url: URL
            let published_at: String?
            let draft: Bool?
            let prerelease: Bool?
        }
        let iso = ISO8601DateFormatter()
        return try JSONDecoder().decode([Item].self, from: data)
            .filter { $0.draft != true && $0.prerelease != true }
            .map { item in
                let version = item.tag_name.hasPrefix("v") ? String(item.tag_name.dropFirst()) : item.tag_name
                return Release(version: version, date: item.published_at.flatMap { iso.date(from: $0) },
                               body: item.body ?? "", page: item.html_url)
            }
    }
}

/// A block of GitHub-flavoured release notes, as far as release notes use it.
enum NoteBlock: Equatable {
    case heading(String)
    case bullet(level: Int, text: String)
    case paragraph(String)
    case code(String)
}

enum ReleaseNotesMarkdown {
    /// Splits release notes into headings, (nested) bullets, paragraphs and
    /// code blocks. Inline markup (bold, code, links) is kept in the text.
    static func blocks(_ markdown: String) -> [NoteBlock] {
        var out: [NoteBlock] = []
        var paragraph: [String] = []
        var code: [String]?
        func flush() {
            if !paragraph.isEmpty { out.append(.paragraph(paragraph.joined(separator: " "))) }
            paragraph = []
        }
        var lastWasBlank = false
        for raw in markdown.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let afterBlank = lastWasBlank
            lastWasBlank = trimmed.isEmpty
            if trimmed.hasPrefix("```") {
                if let lines = code {
                    out.append(.code(lines.joined(separator: "\n")))
                    code = nil
                } else {
                    flush()
                    code = []
                }
                continue
            }
            if code != nil {
                code?.append(line)
                continue
            }
            if trimmed.isEmpty {
                flush()
            } else if trimmed.hasPrefix("#") {
                flush()
                out.append(.heading(trimmed.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                flush()
                let indent = line.prefix { $0 == " " }.count
                out.append(.bullet(level: min(indent / 2, 3), text: String(trimmed.dropFirst(2))))
            } else if case .bullet(let level, let text)? = out.last, paragraph.isEmpty, !afterBlank,
                      line.hasPrefix(" ") {
                // A wrapped bullet line. (After a blank line, an indented line starts a paragraph.)
                out[out.count - 1] = .bullet(level: level, text: text + " " + trimmed)
            } else {
                paragraph.append(trimmed)
            }
        }
        if let lines = code { out.append(.code(lines.joined(separator: "\n"))) }
        flush()
        return out
    }

    // Code spans, markdown links and <autolinks> are copied as they are; only a bare URL
    // (the last alternative) is turned into a link.
    private static let inlineToken = try! NSRegularExpression(
        pattern: #"(`+)[\s\S]*?\1|\[[^\]]*\]\([^)]*\)|<[^>\s]+>|https?://[^\s<>()\[\]`]+"#)

    /// Inline markdown, with bare links made clickable.
    static func inline(_ text: String) -> AttributedString {
        let linked = autolink(text)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: linked, options: options)) ?? AttributedString(text)
    }

    /// Wraps bare URLs in markdown link syntax, leaving code spans and existing links alone.
    /// Punctuation that ends a sentence (".", ",", …) stays outside the link.
    static func autolink(_ text: String) -> String {
        let source = text as NSString
        var out = ""
        var position = 0
        for match in inlineToken.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            out += source.substring(with: NSRange(location: position, length: match.range.location - position))
            let token = source.substring(with: match.range)
            position = match.range.location + match.range.length
            guard token.hasPrefix("http") else {
                out += token
                continue
            }
            var url = Substring(token)
            var trailing = ""
            while let last = url.last, ".,;:!?'\"".contains(last) {
                trailing = String(last) + trailing
                url = url.dropLast()
            }
            out += "[\(url)](\(url))" + trailing
        }
        return out + source.substring(from: position)
    }
}

struct ReleaseNotesSettings: View {
    @StateObject private var loader = ReleaseNotesLoader()

    var body: some View {
        Group {
            switch loader.state {
            case .idle, .loading:
                ProgressView("Loading release notes from GitHub…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                VStack(spacing: 10) {
                    Text("Could not load the release notes").font(.headline)
                    Text(message).foregroundStyle(.secondary)
                    Button("Try Again") { Task { await loader.load(force: true) } }
                    Link("Open the releases page", destination: URL(string: "https://github.com/ondrik/imquisitor/releases")!)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .loaded(let releases):
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(releases) { release in
                            ReleaseView(release: release)
                            Divider()
                        }
                        Link("All releases on GitHub", destination: URL(string: "https://github.com/ondrik/imquisitor/releases")!)
                            .font(.callout)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .task { await loader.load() }
    }
}

private struct ReleaseView: View {
    let release: ReleaseNotesLoader.Release

    private var badge: String? {
        let current = AppVersion.version
        if release.version == current { return "Installed" }
        if UpdateWatcher.isNewer(release.version, than: current) { return "New" }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("IMquisitor \(release.version)").font(.title3.bold())
                if let badge {
                    Text(badge)
                        .font(.caption.bold())
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(badge == "New" ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.2),
                                    in: Capsule())
                }
                Spacer()
                if let date = release.date {
                    Text(date, format: .dateTime.year().month().day()).foregroundStyle(.secondary)
                }
            }
            ForEach(Array(ReleaseNotesMarkdown.blocks(release.body).enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
            if release.body.isEmpty {
                Link("See the release on GitHub", destination: release.page)
            }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func blockView(_ block: NoteBlock) -> some View {
        switch block {
        case .heading(let text):
            Text(ReleaseNotesMarkdown.inline(text)).font(.headline).padding(.top, 4)
        case .bullet(let level, let text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(level == 0 ? "•" : "◦").foregroundStyle(.secondary)
                Text(ReleaseNotesMarkdown.inline(text)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(level) * 16)
        case .paragraph(let text):
            Text(ReleaseNotesMarkdown.inline(text)).fixedSize(horizontal: false, vertical: true)
        case .code(let text):
            Text(text)
                .font(.system(.body, design: .monospaced))
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
        }
    }
}
