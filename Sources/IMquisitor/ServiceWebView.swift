import AppKit
import OSLog
import UniformTypeIdentifiers
import WebKit

/// Drag-and-drop diagnostics: log stream --predicate 'subsystem == "io.github.ondrik.imquisitor"'
let dragLog = Logger(subsystem: "io.github.ondrik.imquisitor", category: "drag")

/// A web view that also accepts drops WebKit itself ignores: file promises (the floating
/// screenshot thumbnail, pictures dragged out of some apps) and bare image data.
/// Such drops are written to temporary files and handed to the page as a synthetic
/// drop event, or as a paste into the focused field if the page ignores the drop.
/// Ordinary file drags (Finder) and drags within the page go to WebKit unchanged.
final class ServiceWebView: WKWebView {
    /// The current drag is handled here instead of by WebKit.
    private var intercepting = false
    /// Last operation WebKit returned while dragging (logged only when it changes).
    private var lastOperation: NSDragOperation?

    override init(frame: CGRect, configuration: WKWebViewConfiguration) {
        super.init(frame: frame, configuration: configuration)
        registerExtraDragTypes()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        registerExtraDragTypes()
    }

    private static let imageTypes: [NSPasteboard.PasteboardType] = [.png, .tiff]

    private func registerExtraDragTypes() {
        let promises = NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
        let wanted = promises + Self.imageTypes + [.fileURL]
        let missing = wanted.filter { !registeredDraggedTypes.contains($0) }
        if !missing.isEmpty { registerForDraggedTypes(registeredDraggedTypes + missing) }
    }

    private func shouldIntercept(_ info: NSDraggingInfo) -> Bool {
        // Drags that start in this app (e.g. inside the page) stay with WebKit.
        guard info.draggingSource == nil else { return false }
        let pasteboard = info.draggingPasteboard
        if pasteboard.canReadObject(forClasses: [NSURL.self],
                                    options: [.urlReadingFileURLsOnly: true]) { return false }
        return pasteboard.canReadObject(forClasses: [NSFilePromiseReceiver.self], options: nil)
            || pasteboard.availableType(from: Self.imageTypes) != nil
    }

    // MARK: NSDraggingDestination

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        intercepting = shouldIntercept(sender)
        let types = sender.draggingPasteboard.types?.map(\.rawValue).joined(separator: ", ") ?? "none"
        let external = sender.draggingSource == nil
        let intercept = intercepting
        let registered = registeredDraggedTypes.count
        dragLog.notice("drag entered: external=\(external, privacy: .public) intercept=\(intercept, privacy: .public) registered=\(registered, privacy: .public) types=[\(types, privacy: .public)]")
        lastOperation = nil
        if intercepting { return .copy }
        let op = super.draggingEntered(sender)
        logOperation(op, "entered")
        return op
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if intercepting { return .copy }
        let op = super.draggingUpdated(sender)
        logOperation(op, "updated")
        return op
    }

    private func logOperation(_ op: NSDragOperation, _ phase: String) {
        guard op != lastOperation else { return }
        lastOperation = op
        let raw = op.rawValue
        dragLog.notice("drag \(phase, privacy: .public): WebKit operation=\(raw, privacy: .public)")
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        if intercepting {
            intercepting = false
        } else {
            super.draggingExited(sender)
        }
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        intercepting ? true : super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard intercepting else {
            let ok = super.performDragOperation(sender)
            dragLog.notice("drop handled by WebKit: \(ok, privacy: .public)")
            return ok
        }
        // The pasteboard is only valid during the drag: read it now, receive files later.
        let pasteboard = sender.draggingPasteboard
        let receivers = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
        var imageData: Data?
        if receivers.isEmpty {
            if let png = pasteboard.data(forType: .png) {
                imageData = png
            } else if let tiff = pasteboard.data(forType: .tiff), let rep = NSBitmapImageRep(data: tiff) {
                imageData = rep.representation(using: .png, properties: [:])
            }
        }
        let point = cssPoint(sender.draggingLocation)
        Task { @MainActor in
            let files = await Self.materialize(receivers: receivers, imageData: imageData)
            let promised = receivers.count, hadImage = imageData != nil, written = files.count
            dragLog.notice("drop intercepted: promises=\(promised, privacy: .public) image=\(hadImage, privacy: .public) written=\(written, privacy: .public)")
            await self.deliver(files, at: point)
        }
        return true
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        if intercepting {
            intercepting = false
        } else {
            super.concludeDragOperation(sender)
        }
    }

    // MARK: Files

    private func cssPoint(_ windowPoint: NSPoint) -> CGPoint {
        let p = convert(windowPoint, from: nil)
        let y = isFlipped ? p.y : bounds.height - p.y
        let zoom = max(pageZoom * magnification, 0.01)
        return CGPoint(x: p.x / zoom, y: y / zoom)
    }

    private static func dropDirectory() -> URL? {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("IMquisitor-drops", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir
        } catch {
            NSLog("IMquisitor: cannot create drop directory: \(error)")
            return nil
        }
    }

    /// Writes promised files (or the image data) to a temporary directory.
    private static func materialize(receivers: [NSFilePromiseReceiver], imageData: Data?) async -> [URL] {
        guard let dir = dropDirectory() else { return [] }
        if let imageData {
            let url = dir.appendingPathComponent("image.png")
            return (try? imageData.write(to: url)) != nil ? [url] : []
        }
        var urls: [URL] = []
        let queue = OperationQueue()
        for receiver in receivers {
            let expected = max(receiver.fileNames.count, 1)
            let received: [URL] = await withCheckedContinuation { continuation in
                let lock = NSLock()
                var got: [URL] = []
                var done = false
                func finish() {
                    // Called with the lock held.
                    guard !done else { return }
                    done = true
                    continuation.resume(returning: got)
                }
                receiver.receivePromisedFiles(atDestination: dir, options: [:], operationQueue: queue) { url, error in
                    lock.lock()
                    defer { lock.unlock() }
                    if let error {
                        NSLog("IMquisitor: dropped file could not be received: \(error)")
                    } else {
                        got.append(url)
                    }
                    if got.count >= expected || error != nil { finish() }
                }
                // Never wait forever for a source app that does not deliver.
                DispatchQueue.global().asyncAfter(deadline: .now() + 15) {
                    lock.lock()
                    defer { lock.unlock() }
                    finish()
                }
            }
            urls += received
        }
        return urls
    }

    private static let maxTotalBytes = 100 * 1024 * 1024

    /// Hands the files to the page: first as a drop at the drop point, then as a paste.
    private func deliver(_ urls: [URL], at point: CGPoint) async {
        guard !urls.isEmpty else {
            NSSound.beep()
            return
        }
        var files: [[String: String]] = []
        var total = 0
        for url in urls {
            guard let data = try? Data(contentsOf: url) else { continue }
            total += data.count
            guard total <= Self.maxTotalBytes else {
                NSLog("IMquisitor: dropped files are too large to pass to the page")
                break
            }
            let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            files.append(["name": url.lastPathComponent, "type": type, "data": data.base64EncodedString()])
        }
        for url in urls { try? FileManager.default.removeItem(at: url) }
        guard !files.isEmpty else {
            NSSound.beep()
            return
        }
        do {
            let result = try await callAsyncJavaScript(Self.deliverScript,
                                                       arguments: ["files": files, "x": Double(point.x), "y": Double(point.y)],
                                                       contentWorld: .page)
            let how = String(describing: result)
            dragLog.notice("page took the dropped files via: \(how, privacy: .public)")
            if (result as? String) == "none" {
                NSLog("IMquisitor: the page ignored the dropped files")
                NSSound.beep()
            }
        } catch {
            NSLog("IMquisitor: cannot pass dropped files to the page: \(error)")
            NSSound.beep()
        }
    }

    private static let deliverScript = """
    const dt = new DataTransfer();
    for (const f of files) {
      const bin = atob(f.data);
      const bytes = new Uint8Array(bin.length);
      for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
      dt.items.add(new File([bytes], f.name, { type: f.type, lastModified: Date.now() }));
    }
    const target = document.elementFromPoint(x, y) || document.body;
    const init = { bubbles: true, cancelable: true, composed: true,
                   clientX: x, clientY: y, dataTransfer: dt };
    target.dispatchEvent(new DragEvent('dragenter', init));
    target.dispatchEvent(new DragEvent('dragover', init));
    const drop = new DragEvent('drop', init);
    target.dispatchEvent(drop);
    if (drop.defaultPrevented) return 'drop';
    const field = document.activeElement && document.activeElement !== document.body
      ? document.activeElement : target;
    const paste = new ClipboardEvent('paste', { bubbles: true, cancelable: true, clipboardData: dt });
    field.dispatchEvent(paste);
    return paste.defaultPrevented ? 'paste' : 'none';
    """
}
