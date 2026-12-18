import AppKit
import OSLog
import UniformTypeIdentifiers
import WebKit

/// Drag-and-drop diagnostics: log stream --predicate 'subsystem == "io.github.ondrik.imquisitor"'
let dragLog = Logger(subsystem: "io.github.ondrik.imquisitor", category: "drag")

/// The web view of a service, with two drag-and-drop fixes:
/// - All services' web views are stacked and only the selected one is visible. AppKit still
///   offers drags to hidden views, so a hidden service used to receive (and refuse) drops meant
///   for the visible one. A hidden ServiceWebView therefore unregisters its drag types.
/// - Drags from other apps that carry no file URL (only a file promise or image data) are
///   written to a temporary file here and handed to the page as a paste into the message
///   field, a synthetic drop, or via the site's own file input. Everything else (Finder files,
///   text, links, drags within the page) is handled by WebKit as in Safari.
final class ServiceWebView: WKWebView {
    /// The current drag is handled here instead of by WebKit.
    private var intercepting = false
    /// Last operation WebKit returned while dragging (logged only when it changes).
    private var lastOperation: NSDragOperation?

    /// WebKit's drag types plus ours, kept so they can be registered again after hiding.
    private var dragTypes: [NSPasteboard.PasteboardType] = []

    override init(frame: CGRect, configuration: WKWebViewConfiguration) {
        super.init(frame: frame, configuration: configuration)
        updateDragRegistration()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateDragRegistration()
    }

    override var isHidden: Bool {
        didSet { if isHidden != oldValue { updateDragRegistration() } }
    }

    private static let imageTypes: [NSPasteboard.PasteboardType] = [.png, .tiff]

    /// Visible: accept WebKit's drag types and ours. Hidden: accept none.
    private func updateDragRegistration() {
        let promises = NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
        for type in registeredDraggedTypes + promises + Self.imageTypes + [.fileURL]
        where !dragTypes.contains(type) {
            dragTypes.append(type)
        }
        if isHidden {
            if !registeredDraggedTypes.isEmpty { unregisterDraggedTypes() }
        } else if dragTypes.contains(where: { !registeredDraggedTypes.contains($0) }) {
            registerForDraggedTypes(dragTypes)
        }
    }

    private func shouldIntercept(_ info: NSDraggingInfo) -> Bool {
        // Drags that start in this app (e.g. inside the page) stay with WebKit.
        guard info.draggingSource == nil else { return false }
        let pasteboard = info.draggingPasteboard
        // Real files (Finder, a saved screenshot) work natively, as in Safari.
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
        let host = url?.host ?? "?"
        let hidden = isHiddenOrHasHiddenAncestor
        dragLog.notice("drag entered: page=\(host, privacy: .public) hidden=\(hidden, privacy: .public) external=\(external, privacy: .public) intercept=\(intercept, privacy: .public) registered=\(registered, privacy: .public) types=[\(types, privacy: .public)]")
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
        let point = cssPoint(sender.draggingLocation)
        // Files that already exist (Finder, a saved screenshot) are read where they are.
        let fileURLs = (pasteboard.readObjects(forClasses: [NSURL.self],
                                               options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
            .filter { url in
                var isDir: ObjCBool = false
                return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && !isDir.boolValue
            }
        if !fileURLs.isEmpty {
            let count = fileURLs.count
            dragLog.notice("drop intercepted: \(count, privacy: .public) existing files")
            Task { @MainActor in await self.deliver(fileURLs, temporary: false, at: point) }
            return true
        }
        let receivers = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
        var imageData: Data?
        if receivers.isEmpty {
            if let png = pasteboard.data(forType: .png) {
                imageData = png
            } else if let tiff = pasteboard.data(forType: .tiff), let rep = NSBitmapImageRep(data: tiff) {
                imageData = rep.representation(using: .png, properties: [:])
            }
        }
        Task { @MainActor in
            let files = await Self.materialize(receivers: receivers, imageData: imageData)
            let promised = receivers.count, hadImage = imageData != nil, written = files.count
            dragLog.notice("drop intercepted: promises=\(promised, privacy: .public) image=\(hadImage, privacy: .public) written=\(written, privacy: .public)")
            await self.deliver(files, temporary: true, at: point)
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

    /// Hands the files to the page: as a paste into the message field, else as a drop.
    /// Temporary files (received promises, image data) are deleted afterwards.
    private func deliver(_ urls: [URL], temporary: Bool, at point: CGPoint) async {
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
        if temporary {
            for url in urls { try? FileManager.default.removeItem(at: url) }
        }
        guard !files.isEmpty else {
            NSSound.beep()
            return
        }
        do {
            let result = try await callAsyncJavaScript(Self.deliverScript,
                                                       arguments: ["files": files, "x": Double(point.x), "y": Double(point.y)],
                                                       contentWorld: .page)
            let report = result as? String ?? String(describing: result)
            dragLog.notice("page delivery: \(report, privacy: .public)")
            if report.contains("\"via\":\"none\"") {
                NSLog("IMquisitor: the page ignored the dropped files")
                NSSound.beep()
            }
        } catch {
            NSLog("IMquisitor: cannot pass dropped files to the page: \(error)")
            NSSound.beep()
        }
    }

    /// Tries, in order: a paste into the message field, a drop at the drop point, and the
    /// page's own file-upload input. Returns a JSON report of each step for the log.
    private static let deliverScript = """
    const info = { host: location.host };
    const describe = el => !el ? null : el.tagName.toLowerCase()
      + (el.getAttribute('role') ? '[role=' + el.getAttribute('role') + ']' : '')
      + (el.className && typeof el.className === 'string' ? '.' + el.className.split(/\\s+/)[0] : '');
    const dt = new DataTransfer();
    for (const f of files) {
      const bin = atob(f.data);
      const bytes = new Uint8Array(bin.length);
      for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
      dt.items.add(new File([bytes], f.name, { type: f.type, lastModified: Date.now() }));
    }
    info.files = dt.files.length;
    const editable = el => !!el && (el.isContentEditable || el.tagName === 'TEXTAREA');
    const visible = el => { const r = el.getBoundingClientRect(); return r.width > 0 && r.height > 0; };
    const target = document.elementFromPoint(x, y) || document.body;
    info.target = describe(target);
    // The message field: under the drop point, else focused, else the first visible one.
    let field = editable(target) ? target
      : (target.closest && target.closest('[contenteditable="true"], textarea'));
    if (!field && editable(document.activeElement)) field = document.activeElement;
    if (!field) field = [...document.querySelectorAll('[contenteditable="true"], textarea')].find(visible) || null;
    info.field = describe(field);
    if (field) {
      field.focus();
      const paste = new ClipboardEvent('paste', { bubbles: true, cancelable: true, clipboardData: dt });
      info.pasteFiles = paste.clipboardData ? paste.clipboardData.files.length : -1;
      field.dispatchEvent(paste);
      info.pasted = paste.defaultPrevented;
      if (paste.defaultPrevented) { info.via = 'paste'; return JSON.stringify(info); }
    }
    const init = { bubbles: true, cancelable: true, composed: true,
                   clientX: x, clientY: y, dataTransfer: dt };
    target.dispatchEvent(new DragEvent('dragenter', init));
    target.dispatchEvent(new DragEvent('dragover', init));
    const drop = new DragEvent('drop', init);
    info.dropFiles = drop.dataTransfer ? drop.dataTransfer.files.length : -1;
    target.dispatchEvent(drop);
    info.dropped = drop.defaultPrevented;
    if (drop.defaultPrevented) { info.via = 'drop'; return JSON.stringify(info); }
    // Last resort: the site's own upload button input (e.g. Discord's "+" → Upload a File).
    const inputs = [...document.querySelectorAll('input[type=file]')].filter(i => !i.disabled);
    info.inputs = inputs.length;
    if (inputs.length) {
      const input = inputs.find(i => i.multiple) || inputs[0];
      input.files = dt.files;
      info.inputFiles = input.files.length;
      input.dispatchEvent(new Event('input', { bubbles: true }));
      input.dispatchEvent(new Event('change', { bubbles: true }));
      info.via = 'input';
    } else {
      info.via = 'none';
    }
    return JSON.stringify(info);
    """
}
