import SwiftUI
import WebKit

/// Find in page (⌘F) for the selected service: a small bar at the top right of the content area.
@MainActor
final class FindController: ObservableObject {
    enum Status { case idle, found, notFound }

    @Published private(set) var visible = false
    @Published var query = "" {
        didSet { if query != oldValue { searchFromTop() } }
    }
    @Published private(set) var status = Status.idle
    /// Bumped to move the keyboard focus into the search field.
    @Published private(set) var focusRequest = 0

    weak var model: AppModel?

    private var webView: WKWebView? { model?.selectedSession?.webView }

    func show() {
        guard webView != nil else {
            NSSound.beep()
            return
        }
        visible = true
        focusRequest += 1
    }

    func hide() {
        guard visible else { return }
        visible = false
        status = .idle
    }

    func next() { find(backwards: false) }
    func previous() { find(backwards: true) }

    /// Typing restarts the search at the top of the page, like Safari.
    private func searchFromTop() {
        guard let webView, !query.isEmpty else {
            status = .idle
            return
        }
        webView.evaluateJavaScript("window.getSelection && window.getSelection().removeAllRanges()") { [weak self] _, _ in
            Task { @MainActor in self?.find(backwards: false) }
        }
    }

    private func find(backwards: Bool) {
        guard let webView, !query.isEmpty else {
            if visible { status = .idle } else { show() }
            return
        }
        let configuration = WKFindConfiguration()
        configuration.backwards = backwards
        configuration.caseSensitive = false
        configuration.wraps = true
        let searched = query
        webView.find(searched, configuration: configuration) { [weak self] result in
            Task { @MainActor in
                guard let self, self.query == searched else { return }
                self.status = result.matchFound ? .found : .notFound
            }
        }
    }
}

struct FindBarView: View {
    @ObservedObject var find: FindController
    @FocusState private var fieldFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Find in page", text: $find.query)
                .textFieldStyle(.plain)
                .focused($fieldFocused)
                .onSubmit { find.next() }
                .onKeyPress(.escape) {
                    find.hide()
                    return .handled
                }
            if find.status == .notFound {
                Text("Not found")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize()
            }
            Button { find.previous() } label: { Image(systemName: "chevron.up") }
                .buttonStyle(.borderless)
                .help("Previous match (⇧⌘G)")
                .disabled(find.query.isEmpty)
            Button { find.next() } label: { Image(systemName: "chevron.down") }
                .buttonStyle(.borderless)
                .help("Next match (⌘G or Return)")
                .disabled(find.query.isEmpty)
            Button("Done") { find.hide() }
                .buttonStyle(.borderless)
                .help("Close (Esc)")
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Color.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
        .padding(4)
        .onChange(of: find.focusRequest) { _, _ in fieldFocused = true }
        .onAppear { fieldFocused = true }
    }
}
