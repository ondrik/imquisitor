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
    /// Find in page (⌘F), floating at the top right above the selected web view.
    private let findBar: NSHostingView<FindBarView>
    private static let findBarSize = NSSize(width: 400, height: 44)
    private var cancellables = Set<AnyCancellable>()

    init(model: AppModel) {
        self.model = model
        overlay = NSHostingView(rootView: ContentOverlay(model: model))
        findBar = NSHostingView(rootView: FindBarView(find: model.find))
        super.init(frame: .zero)
        findBar.sizingOptions = []
        findBar.isHidden = true
        addSubview(findBar)
        overlay.sizingOptions = []
        overlay.autoresizingMask = [.width, .height]
        overlay.isHidden = true
        registerContainerDragTypes()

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
            .merge(with: model.find.$visible.map { _ in () })
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.sync() }
            .store(in: &cancellables)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: Drag and drop safety net

    /// A drag that reaches the container itself (no web view under the pointer took it)
    /// is forwarded to the selected service's web view.
    private var dragTarget: WKWebView? {
        guard overlay.isHidden, let webView = model.selectedSession?.webView, !webView.isHidden else { return nil }
        return webView
    }

    private func registerContainerDragTypes() {
        let promises = NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
        registerForDraggedTypes(promises + [.fileURL, .URL, .png, .tiff, .string, .html, .rtf])
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let host = dragTarget?.url?.host ?? "none"
        dragLog.notice("container received the drag; forwarding to \(host, privacy: .public)")
        return dragTarget?.draggingEntered(sender) ?? []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        dragTarget?.draggingUpdated(sender) ?? []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        dragTarget?.draggingExited(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dragTarget?.prepareForDragOperation(sender) ?? false
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dragTarget?.performDragOperation(sender) ?? false
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        dragTarget?.concludeDragOperation(sender)
    }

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
        if overlay.superview !== self {
            overlay.frame = bounds
            addSubview(overlay, positioned: .above, relativeTo: nil)
        }
        let showFind = model.find.visible && !showOverlay && selectedView != nil
        orderSubviews(selected: selectedView, overlayShown: showOverlay, findShown: showFind)
        let opening = showOverlay && overlay.isHidden
        let openingFind = showFind && findBar.isHidden
        overlay.isHidden = !showOverlay
        findBar.isHidden = !showFind
        if showFind { positionFindBar() }
        selectedView?.isHidden = showOverlay
        placeholder.isHidden = !model.services.isEmpty || showOverlay
        if opening {
            window?.makeFirstResponder(overlay)
        } else if openingFind {
            window?.makeFirstResponder(findBar)
        } else if !showOverlay && !showFind {
            focusSelected(selectedView)
        }
    }

    override func layout() {
        super.layout()
        positionFindBar()
    }

    private func positionFindBar() {
        let size = Self.findBarSize
        let width = min(size.width, max(bounds.width - 24, 200))
        let y = isFlipped ? 8 : bounds.height - size.height - 8
        findBar.frame = NSRect(x: bounds.maxX - width - 12, y: y, width: width, height: size.height)
    }

    /// AppKit sends a drag to the topmost view under the pointer, even when that view is
    /// hidden. So the selected web view must be the topmost one (below the overlay when
    /// that is shown), or drops land on a hidden service.
    private func orderSubviews(selected: WKWebView?, overlayShown: Bool, findShown: Bool) {
        let ranks = ZOrder()
        ranks.rank[ObjectIdentifier(overlay)] = overlayShown ? 3 : -1
        ranks.rank[ObjectIdentifier(findBar)] = findShown ? 4 : -2
        if let selected { ranks.rank[ObjectIdentifier(selected)] = 2 }
        for view in subviews where view is WKWebView && view !== selected {
            ranks.rank[ObjectIdentifier(view)] = 1
        }
        let current = subviews.map { ranks.rank[ObjectIdentifier($0)] ?? 0 }
        guard current != current.sorted() else { return }
        withExtendedLifetime(ranks) {
            sortSubviews({ a, b, context in
                let rank = Unmanaged<ZOrder>.fromOpaque(context!).takeUnretainedValue().rank
                let ra = rank[ObjectIdentifier(a)] ?? 0
                let rb = rank[ObjectIdentifier(b)] ?? 0
                return ra < rb ? .orderedAscending : (ra > rb ? .orderedDescending : .orderedSame)
            }, context: Unmanaged.passUnretained(ranks).toOpaque())
        }
    }

    func focusSelected(_ view: WKWebView? = nil) {
        guard overlay.isHidden, let window, let target = view ?? model.selectedSession?.webView else { return }
        window.makeFirstResponder(target)
    }
}

/// Stacking ranks for WebContainerView.orderSubviews (lowest first = bottom).
private final class ZOrder {
    var rank: [ObjectIdentifier: Int] = [:]
}
