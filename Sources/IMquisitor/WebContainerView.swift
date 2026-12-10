import AppKit
import Combine
import WebKit

/// Hosts the web views of all services; only the selected one is visible.
/// The others keep running in the background (notifications, unread counts).
@MainActor
final class WebContainerView: NSView {
    private let model: AppModel
    private let placeholder = NSTextField(labelWithString: "No services yet. Press ⌘N or click + to add one.")
    private var cancellables = Set<AnyCancellable>()

    init(model: AppModel) {
        self.model = model
        super.init(frame: .zero)

        placeholder.textColor = .secondaryLabelColor
        placeholder.font = .systemFont(ofSize: 15)
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        addSubview(placeholder)
        NSLayoutConstraint.activate([
            placeholder.centerXAnchor.constraint(equalTo: centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        // @Published fires before the value changes; hop to the next run loop turn.
        model.$services.combineLatest(model.$selectedID)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.sync() }
            .store(in: &cancellables)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func sync() {
        var keep = Set<ObjectIdentifier>()
        var selectedView: WKWebView?
        for config in model.services {
            guard let webView = model.session(for: config.id)?.webView else { continue }
            keep.insert(ObjectIdentifier(webView))
            if webView.superview !== self {
                webView.frame = bounds
                webView.autoresizingMask = [.width, .height]
                addSubview(webView)
            }
            let selected = config.id == model.selectedID
            webView.isHidden = !selected
            if selected { selectedView = webView }
        }
        for view in subviews where view is WKWebView && !keep.contains(ObjectIdentifier(view)) {
            view.removeFromSuperview()
        }
        placeholder.isHidden = !model.services.isEmpty
        focusSelected(selectedView)
    }

    func focusSelected(_ view: WKWebView? = nil) {
        guard let window, let target = view ?? model.selectedSession?.webView else { return }
        window.makeFirstResponder(target)
    }
}
