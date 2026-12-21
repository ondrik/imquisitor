import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model: AppModel
    private var window: NSWindow!
    private var container: WebContainerView!
    private let servicesMenu = NSMenu(title: "Services")
    private var keyMonitor: Any?
    private var scrollMonitor: Any?
    private var zoomScrollAccumulator: CGFloat = 0
    private var cancellables = Set<AnyCancellable>()
    private var menuBarItem: MenuBarItem?

    override init() {
        model = AppModel()
        super.init()
    }

    // MARK: Lifecycle

    func applicationWillFinishLaunching(_ notification: Notification) {
        // The notification delegate must be set before launch finishes, so that a
        // click on a notification that launched the app is delivered.
        Notifier.shared.onClick = { [weak self] serviceID, notificationID in
            Task { @MainActor in
                self?.model.handleNotificationClick(serviceID: serviceID, notificationID: notificationID)
            }
        }
        Notifier.shared.setUp()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()
        buildWindow()
        installKeyMonitor()

        model.showWindow = { [weak self] in self?.showWindow() }
        model.isMainWindowKey = { [weak self] in
            guard let self, let window = self.window else { return false }
            return window.isKeyWindow
        }
        model.hotKey.action = { [weak self] in self?.toggleWindow() }
        model.applyGlobalShortcut()
        menuBarItem = MenuBarItem(model: model)
        model.startSessions()
        model.updates.start()

        model.$services
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildServicesMenu() }
            .store(in: &cancellables)
        model.$services.combineLatest(model.$selectedID)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateTitle() }
            .store(in: &cancellables)

        if Relaunch.isBackgroundRelaunch {
            // Restarted into an update while the user works in another app: stay in the
            // background. The window comes back only if it was open, behind the other apps.
            if UserDefaults.standard.object(forKey: Self.windowVisibleKey) as? Bool ?? true {
                window.orderBack(nil)
            }
        } else {
            showWindow()
        }
        if model.services.isEmpty {
            model.editorRequest = EditorRequest(existing: nil)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.helpers.stopAll()
        UserDefaults.standard.set(window?.isVisible ?? false, forKey: Self.windowVisibleKey)
    }

    /// Whether the main window was open when IMquisitor quit; used after an automatic restart.
    private static let windowVisibleKey = "mainWindowVisibleAtQuit"

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // MARK: Window

    private func buildWindow() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 600, height: 400)
        w.delegate = self
        w.title = "IMquisitor"
        w.tabbingMode = .disallowed

        let root = NSView()
        let sidebar = NSHostingView(rootView: SidebarView(model: model))
        sidebar.sizingOptions = []
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        container = WebContainerView(model: model)
        container.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(sidebar)
        root.addSubview(container)
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: root.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: SidebarView.width),
            container.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            container.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            container.topAnchor.constraint(equalTo: root.topAnchor),
            container.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        w.contentView = root

        if !w.setFrameUsingName("MainWindow") { w.center() }
        w.setFrameAutosaveName("MainWindow")
        window = w
    }

    func showWindow() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        container.focusSelected()
    }

    /// The global shortcut: hides IMquisitor when it is in front, otherwise brings it up.
    private func toggleWindow() {
        if NSApp.isActive, window.isVisible, window.isKeyWindow {
            NSApp.hide(nil)
        } else {
            showWindow()
        }
    }

    private func updateTitle() {
        window?.title = model.selectedService?.name ?? "IMquisitor"
    }

    // MARK: Keyboard

    /// ⌃Tab / ⌃⇧Tab cycle through services (these are awkward as menu key equivalents).
    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard event.keyCode == 48, flags.contains(.control), !flags.contains(.command),
                  let self, event.window === self.window else { return event }
            self.model.selectRelative(flags.contains(.shift) ? -1 : 1)
            return nil
        }

        // ⌘ + scroll wheel (or two-finger scroll) over the web view zooms it.
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, event.window === self.window,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command),
                  self.container.bounds.contains(self.container.convert(event.locationInWindow, from: nil))
            else { return event }
            self.handleZoomScroll(event)
            return nil
        }
    }

    private func handleZoomScroll(_ event: NSEvent) {
        // Momentum after the fingers have left the trackpad would keep zooming.
        guard event.momentumPhase.isEmpty else { return }
        // Work in physical direction: wheel/fingers away from you = zoom in,
        // regardless of the "natural scrolling" setting.
        var delta = event.scrollingDeltaY
        if event.isDirectionInvertedFromDevice { delta = -delta }
        guard delta != 0 else { return }

        if !event.hasPreciseScrollingDeltas {
            // Mouse wheel: one notch = one zoom step.
            model.zoom(by: delta > 0 ? 1.1 : 1 / 1.1)
            return
        }
        // Trackpad / smooth-scrolling mice send many small deltas: accumulate them.
        if event.phase == .began { zoomScrollAccumulator = 0 }
        zoomScrollAccumulator += delta
        let step: CGFloat = 25
        while abs(zoomScrollAccumulator) >= step {
            model.zoom(by: zoomScrollAccumulator > 0 ? 1.1 : 1 / 1.1)
            zoomScrollAccumulator -= zoomScrollAccumulator > 0 ? step : -step
        }
    }

    // MARK: Menus

    private func buildMainMenu() {
        let main = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About IMquisitor",
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        addItem(to: appMenu, "Check for Updates…", #selector(checkForUpdates(_:)), "")
        appMenu.addItem(.separator())
        addItem(to: appMenu, "Settings…", #selector(openSettings(_:)), ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide IMquisitor", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Hide Others",
                        action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
            .keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All",
                        action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit IMquisitor", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        addSubmenu(appMenu, to: main)

        // Without an Edit menu, ⌘C/⌘V/… do not work in web views.
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
            .keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Paste and Match Style", action: Selector(("pasteAsPlainText:")), keyEquivalent: "v")
            .keyEquivalentModifierMask = [.command, .option, .shift]
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())
        addItem(to: editMenu, "Find…", #selector(findInPage(_:)), "f")
        addItem(to: editMenu, "Find Next", #selector(findNext(_:)), "g")
        addItem(to: editMenu, "Find Previous", #selector(findPrevious(_:)), "g")
            .keyEquivalentModifierMask = [.command, .shift]
        addSubmenu(editMenu, to: main)

        let viewMenu = NSMenu(title: "View")
        addItem(to: viewMenu, "Reload", #selector(reloadService(_:)), "r")
        addItem(to: viewMenu, "Reload All Services", #selector(reloadAllServices(_:)), "r")
            .keyEquivalentModifierMask = [.command, .shift]
        addItem(to: viewMenu, "Back", #selector(goBack(_:)), "[")
        addItem(to: viewMenu, "Forward", #selector(goForward(_:)), "]")
        viewMenu.addItem(.separator())
        addItem(to: viewMenu, "Actual Size", #selector(zoomReset(_:)), "0")
        addItem(to: viewMenu, "Zoom In", #selector(zoomIn(_:)), "=")
        addItem(to: viewMenu, "Zoom Out", #selector(zoomOut(_:)), "-")
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
            .keyEquivalentModifierMask = [.command, .control]
        addSubmenu(viewMenu, to: main)

        addSubmenu(servicesMenu, to: main)
        rebuildServicesMenu()

        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        addItem(to: windowMenu, "Close", #selector(closeWindow(_:)), "w")
        windowMenu.addItem(.separator())
        addItem(to: windowMenu, "IMquisitor", #selector(showMainWindow(_:)), "")
        addSubmenu(windowMenu, to: main)
        NSApp.windowsMenu = windowMenu

        let helpMenu = NSMenu(title: "Help")
        addItem(to: helpMenu, "Copy Diagnostics", #selector(copyDiagnostics(_:)), "")
        addItem(to: helpMenu, "Report an Issue…", #selector(reportIssue(_:)), "")
        addItem(to: helpMenu, "IMquisitor on GitHub", #selector(openHomepage(_:)), "")
        addSubmenu(helpMenu, to: main)
        NSApp.helpMenu = helpMenu

        NSApp.mainMenu = main
    }

    private func rebuildServicesMenu() {
        servicesMenu.removeAllItems()
        addItem(to: servicesMenu, "Add Service…", #selector(addService(_:)), "n")
        addItem(to: servicesMenu, "Edit Service…", #selector(editService(_:)), "e")
        addItem(to: servicesMenu, "Remove Service…", #selector(removeService(_:)), "")
        addItem(to: servicesMenu, "Fill Saved Login", #selector(fillLogin(_:)), "l")
            .keyEquivalentModifierMask = [.command, .shift]
        servicesMenu.addItem(.separator())
        for (index, service) in model.services.enumerated() {
            let item = addItem(to: servicesMenu, service.name, #selector(selectService(_:)), index < 9 ? "\(index + 1)" : "")
            item.tag = index
        }
        if !model.services.isEmpty { servicesMenu.addItem(.separator()) }
        addItem(to: servicesMenu, "Next Service  (⌃⇥)", #selector(nextService(_:)), Self.key(NSDownArrowFunctionKey))
            .keyEquivalentModifierMask = [.command, .option]
        addItem(to: servicesMenu, "Previous Service  (⌃⇧⇥)", #selector(previousService(_:)), Self.key(NSUpArrowFunctionKey))
            .keyEquivalentModifierMask = [.command, .option]
        addItem(to: servicesMenu, "Next Unread", #selector(nextUnread(_:)), "j")
        servicesMenu.addItem(.separator())
        addItem(to: servicesMenu, "Do Not Disturb", #selector(toggleDoNotDisturb(_:)), "d")
            .keyEquivalentModifierMask = [.command, .shift]
    }

    private static func key(_ functionKey: Int) -> String {
        Unicode.Scalar(UInt16(functionKey)).map { String(Character($0)) } ?? ""
    }

    @discardableResult
    private func addItem(to menu: NSMenu, _ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func addSubmenu(_ submenu: NSMenu, to main: NSMenu) {
        let item = NSMenuItem()
        item.submenu = submenu
        main.addItem(item)
    }

    // MARK: Actions

    @objc private func reloadService(_ sender: Any?) { model.reload() }
    @objc private func reloadAllServices(_ sender: Any?) { model.reloadAll() }
    @objc private func goBack(_ sender: Any?) { model.goBack() }
    @objc private func goForward(_ sender: Any?) { model.goForward() }
    @objc private func zoomIn(_ sender: Any?) { model.zoom(by: 1.1) }
    @objc private func zoomOut(_ sender: Any?) { model.zoom(by: 1 / 1.1) }
    @objc private func zoomReset(_ sender: Any?) { model.zoom(by: nil) }
    @objc private func showMainWindow(_ sender: Any?) { showWindow() }
    @objc private func openSettings(_ sender: Any?) { model.openSettings() }
    @objc private func findInPage(_ sender: Any?) { model.find.show() }
    @objc private func checkForUpdates(_ sender: Any?) {
        Task { await model.updates.checkForUpdates(userInitiated: true) }
    }
    @objc private func copyDiagnostics(_ sender: Any?) { Diagnostics.copy(model: model) }
    @objc private func reportIssue(_ sender: Any?) { NSWorkspace.shared.open(Diagnostics.issuesURL) }
    @objc private func openHomepage(_ sender: Any?) {
        NSWorkspace.shared.open(URL(string: "https://github.com/ondrik/imquisitor")!)
    }
    @objc private func findNext(_ sender: Any?) { model.find.next() }
    @objc private func findPrevious(_ sender: Any?) { model.find.previous() }

    @objc private func addService(_ sender: Any?) {
        model.requestEditor(nil)
    }

    @objc private func editService(_ sender: Any?) {
        guard let service = model.selectedService else { return }
        model.requestEditor(service)
    }

    @objc private func removeService(_ sender: Any?) {
        guard let id = model.selectedID else { return }
        model.confirmRemove(id)
    }

    @objc private func selectService(_ sender: NSMenuItem) {
        model.select(index: sender.tag)
        showWindow()
    }

    @objc private func nextService(_ sender: Any?) { model.selectRelative(1) }
    @objc private func previousService(_ sender: Any?) { model.selectRelative(-1) }
    @objc private func nextUnread(_ sender: Any?) { model.selectNextUnread() }
    @objc private func fillLogin(_ sender: Any?) { model.fillLogin() }
    @objc private func toggleDoNotDisturb(_ sender: Any?) { model.doNotDisturb.toggle() }

    /// ⌘W closes Settings, sign-in popups and other windows, but does nothing in
    /// the main window: hiding it there made IMquisitor look gone. The window's
    /// close button still hides it, and ⌘H hides the app.
    @objc private func closeWindow(_ sender: Any?) {
        guard let key = NSApp.keyWindow, key !== window else { return }
        key.performClose(sender)
    }
}

extension AppDelegate: NSWindowDelegate {
    /// Closing the window only hides it: the services keep running in the background.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }

    func windowDidBecomeKey(_ notification: Notification) {
        container?.focusSelected()
    }
}

extension AppDelegate: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(selectService(_:)):
            item.state = model.services.indices.contains(item.tag)
                && model.services[item.tag].id == model.selectedID ? .on : .off
            return true
        case #selector(toggleDoNotDisturb(_:)):
            item.state = model.doNotDisturb ? .on : .off
            return true
        case #selector(editService(_:)), #selector(removeService(_:)), #selector(reloadService(_:)),
             #selector(fillLogin(_:)),
             #selector(zoomIn(_:)), #selector(zoomOut(_:)), #selector(zoomReset(_:)):
            return model.selectedID != nil
        case #selector(goBack(_:)):
            return model.selectedSession?.webView.canGoBack ?? false
        case #selector(goForward(_:)):
            return model.selectedSession?.webView.canGoForward ?? false
        case #selector(nextService(_:)), #selector(previousService(_:)), #selector(nextUnread(_:)):
            return model.services.count > 1
        default:
            return true
        }
    }
}
