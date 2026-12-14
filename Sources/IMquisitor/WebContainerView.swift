import AppKit
import Combine
import SwiftUI
import WebKit

/// Hosts the web views of all services; only the selected one is visible.
/// The others keep running in the background (notifications, unread counts)
/// unless they were put to sleep after inactivity.
@MainActor
final class WebContainerView: NSView {
    private let model: AppModel
    private let placeholder = NSTextField(labelWithString: "No services yet. Press ⌘N or click + to add one.")
    private let overlay: NSHostingView<ContentOverlay>
    private var cancellables = Set<AnyCancellable>()

    init(model: AppModel) {
        self.model = model
        overlay = NSHostingView(rootView: ContentOverlay(model: model))
        super.init(frame: .zero)
        overlay.sizingOptions = []
        overlay.autoresizingMask = [.width, .height]
        overlay.isHidden = true

        placeholder.textColor = .secondaryLabelColor
        placeholder.font = .systemFont(ofSize: 15)
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        addSubview(placeholder)
        NSLayoutConstraint.activate([
            placeholder.centerXAnchor.constraint(equalTo: centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        // @Published fires before the value changes; hop to the next run loop turn.
        model.$services.combineLatest(model.$selectedID, model.$editorRequest, model.$showingSettings)
            .map { _ in () }
            .merge(with: model.$asleep.map { _ in () })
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
        // Editor, Settings or "disabled" page on top of everything.
        let showOverlay = model.editorRequest != nil || model.showingSettings
            || model.selectedService?.enabled == false
        if overlay.superview !== self || subviews.last !== overlay {
            overlay.frame = bounds
            addSubview(overlay, positioned: .above, relativeTo: nil)
        }
        let opening = showOverlay && overlay.isHidden
        overlay.isHidden = !showOverlay
        selectedView?.isHidden = showOverlay
        placeholder.isHidden = !model.services.isEmpty || showOverlay
        if opening {
            window?.makeFirstResponder(overlay)
        } else if !showOverlay {
            focusSelected(selectedView)
        }
    }

    func focusSelected(_ view: WKWebView? = nil) {
        guard overlay.isHidden, let window, let target = view ?? model.selectedSession?.webView else { return }
        window.makeFirstResponder(target)
    }
}
