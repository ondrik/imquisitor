import AppKit
import Combine
import WebKit

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var services: [ServiceConfig]
    @Published private(set) var selectedID: UUID?
    @Published private(set) var unread: [UUID: Unread] = [:]
    @Published private(set) var icons: [UUID: NSImage] = [:]
    /// Services unloaded after inactivity (see ServiceConfig.sleepAfterMinutes); selecting one wakes it.
    @Published private(set) var asleep: Set<UUID> = []
    /// Services whose page hangs or keeps crashing (see checkHealth).
    @Published private(set) var trouble: [UUID: ServiceTrouble] = [:]
    /// Memory of each loaded service's page process, in bytes (see refreshMemory).
    @Published private(set) var memory: [UUID: UInt64] = [:]
    @Published var editorRequest: EditorRequest?
    /// The Settings page is shown in the content area, like a tab.
    @Published var showingSettings = false
    /// The Settings tab and the row selected in Settings → Services. Kept here, not in the
    /// view, because the add/edit page opened from Settings replaces it until it is closed.
    @Published var settingsTab = SettingsTab.general
    @Published var settingsSelection: UUID?
    /// Release notes for Settings → What's New, loaded once rather than whenever Settings
    /// is shown again.
    let releaseNotes = ReleaseNotesLoader()
    @Published var doNotDisturb: Bool {
        didSet { UserDefaults.standard.set(doNotDisturb, forKey: Keys.doNotDisturb) }
    }
    @Published var notificationSound: Bool {
        didSet { UserDefaults.standard.set(notificationSound, forKey: Keys.notificationSound) }
    }
    @Published var showDockBadge: Bool {
        didSet {
            UserDefaults.standard.set(showDockBadge, forKey: Keys.showDockBadge)
            updateDockBadge()
        }
    }
    /// An icon in the menu bar with the total unread count and a menu of the services.
    @Published var showMenuBarIcon: Bool {
        didSet { UserDefaults.standard.set(showMenuBarIcon, forKey: Keys.showMenuBarIcon) }
    }

    /// Restarts into a newer version installed over this one (e.g. by Homebrew).
    let updates = UpdateWatcher()
    /// Find in page (⌘F) for the selected service.
    let find = FindController()
    /// Local programs some services run with ("Run with IMquisitor").
    let helpers = LocalHelpers()
    /// System-wide shortcut that shows or hides IMquisitor (see globalShortcut).
    let hotKey = GlobalHotKey()

    /// The system-wide show/hide shortcut (nil = none).
    @Published var globalShortcut: HotKeyShortcut? {
        didSet {
            HotKeyShortcut.save(globalShortcut)
            applyGlobalShortcut()
        }
    }
    /// Why the shortcut could not be set, shown in Settings.
    @Published private(set) var globalShortcutError: String?

    /// Set by the app delegate; brings the main window to the front.
    var showWindow: (() -> Void)?
    /// Set by the app delegate: whether the main window (not a popup) is the key window.
    var isMainWindowKey: @MainActor () -> Bool = { false }

    private var sessions: [UUID: ServiceSession] = [:]
    /// When each service was last shown (or loaded); drives the inactivity timer.
    private var lastActive: [UUID: Date] = [:]
    /// Sleeping services loaded briefly to refresh their unread badge, with the start time.
    private var peeking: [UUID: Date] = [:]
    /// When each sleeping service went to sleep or was last checked.
    private var lastPeek: [UUID: Date] = [:]
    /// How long a background check keeps a sleeping service loaded.
    private static let peekDuration: TimeInterval = 75
    private var sleepTimer: Timer?

    private enum Keys {
        static let selected = "selectedService"
        static let doNotDisturb = "doNotDisturb"
        static let notificationSound = "notificationSound"
        static let showDockBadge = "showDockBadge"
        static let showMenuBarIcon = "showMenuBarIcon"
    }

    /// Some service is in a call (microphone or camera in use).
    var hasActiveCall: Bool { sessions.values.contains { $0.isInCall } }

    init() {
        let loaded = Storage.loadServices()
        services = loaded
        doNotDisturb = UserDefaults.standard.bool(forKey: Keys.doNotDisturb)
        notificationSound = UserDefaults.standard.object(forKey: Keys.notificationSound) as? Bool ?? true
        showDockBadge = UserDefaults.standard.object(forKey: Keys.showDockBadge) as? Bool ?? true
        showMenuBarIcon = UserDefaults.standard.object(forKey: Keys.showMenuBarIcon) as? Bool ?? true
        globalShortcut = HotKeyShortcut.load()
        let saved = UserDefaults.standard.string(forKey: Keys.selected).flatMap(UUID.init(uuidString:))
        selectedID = loaded.first(where: { $0.id == saved })?.id ?? loaded.first?.id
        for service in loaded {
            let icon = service.customIcon ? Storage.loadCustomIcon(service.id) : Storage.loadIcon(service.id)
            if let icon { icons[service.id] = icon }
        }
        find.model = self
        // A call, or the add/edit page with unsaved input: the automatic restart waits.
        updates.isBusy = { [weak self] in
            guard let self else { return false }
            return self.hasActiveCall || self.editorRequest != nil
        }
        // While the Mac sleeps, pages cannot answer: start the hang checks afresh.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.resetHealthChecks() }
        }
    }

    /// Registers the system-wide shortcut with macOS.
    func applyGlobalShortcut() {
        if hotKey.register(globalShortcut) {
            globalShortcutError = nil
        } else if let shortcut = globalShortcut {
            globalShortcutError = shortcut.isUsable
                ? "\(shortcut.display) is already used by another app. Choose another one."
                : "Use at least one of ⌘, ⌃ or ⌥."
        }
    }

    // MARK: Sessions

    /// Starts all services so that they deliver notifications and badges right away.
    func startSessions() {
        helpers.sync(services)
        for service in services { _ = session(for: service.id) }
        sleepTimer?.invalidate()
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sleepIdleServices()
                self?.checkHealth()
                self?.refreshMemory()
            }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        sleepTimer = timer
    }

    func session(for id: UUID) -> ServiceSession? {
        if let existing = sessions[id] { return existing }
        guard let config = service(id), config.enabled, !asleep.contains(id) else { return nil }
        let created = ServiceSession(config: config, model: self)
        sessions[id] = created
        lastActive[id] = Date()
        return created
    }

    // MARK: Sleeping (unloading inactive services)

    /// Unloads services that have not been shown for longer than their limit.
    /// The selected service never sleeps, even when the window is in the background.
    private func sleepIdleServices() {
        let now = Date()
        // Background checks of sleeping services: start due ones, end finished ones.
        for (id, started) in peeking where now.timeIntervalSince(started) >= Self.peekDuration {
            // A call answered during the check keeps the service awake.
            if sessions[id]?.isInCall == true {
                peeking[id] = nil
                lastActive[id] = now
                continue
            }
            peeking[id] = nil
            sleep(id)
        }
        for config in services where asleep.contains(config.id) {
            guard let minutes = config.checkWhileAsleepMinutes, minutes > 0, config.enabled else { continue }
            let since = lastPeek[config.id] ?? now
            if lastPeek[config.id] == nil { lastPeek[config.id] = now }
            if now.timeIntervalSince(since) >= TimeInterval(minutes * 60) {
                peek(config.id)
            }
        }
        for config in services {
            guard let minutes = config.sleepAfterMinutes, minutes > 0,
                  config.id != selectedID, sessions[config.id] != nil,
                  peeking[config.id] == nil else { continue }
            // A service in a call (e.g. talking while another service is shown) never sleeps.
            if sessions[config.id]?.isInCall == true {
                lastActive[config.id] = now
                continue
            }
            let since = lastActive[config.id] ?? now
            if now.timeIntervalSince(since) >= TimeInterval(minutes * 60) {
                sleep(config.id)
            }
        }
    }

    /// Unloads a service now (its web view is closed; its login is kept).
    func sleep(_ id: UUID) {
        // The selected service would be woken right away, so it never sleeps.
        guard service(id)?.enabled == true, id != selectedID, !asleep.contains(id) else { return }
        asleep.insert(id)
        peeking[id] = nil
        lastPeek[id] = Date()
        sessions.removeValue(forKey: id)?.teardown()
        trouble[id] = nil
        memory[id] = nil
        // The last known unread badge stays, so you still see that something was waiting.
    }

    // MARK: Health (hung or crashing pages)

    /// Asks every loaded page whether it still answers. A page that does not is marked
    /// (banner and sidebar icon); in the background it is restarted after two minutes.
    private func checkHealth() {
        // A modal alert blocks the answers: try again later.
        guard NSApp.modalWindow == nil else {
            resetHealthChecks()
            return
        }
        for (id, session) in sessions {
            let silence = session.checkResponsive()
            let visible = NSApp.isActive && id == selectedID
            switch HangPolicy.action(silence: silence, visible: visible) {
            case .none:
                break
            case .mark:
                if trouble[id] == nil {
                    NSLog("IMquisitor: \(session.config.kind.rawValue) has not answered for \(Int(silence)) s")
                    setTrouble(.notResponding, for: id)
                }
            case .restart:
                NSLog("IMquisitor: \(session.config.kind.rawValue) has not answered for \(Int(silence)) s, restarting it")
                restartSession(id)
            }
        }
    }

    private func resetHealthChecks() {
        for session in sessions.values { session.resetResponsiveCheck() }
    }

    func setTrouble(_ value: ServiceTrouble?, for id: UUID) {
        guard trouble[id] != value else { return }
        trouble[id] = value
    }

    /// The page answered a check: it is fine again (a crash loop stays until restarted).
    func serviceResponded(_ id: UUID) {
        if trouble[id] == .notResponding { trouble[id] = nil }
    }

    /// Replaces the service's web view (and its process) with a fresh one. Unlike a reload,
    /// this also works when the page hangs. The login is kept.
    func restartSession(_ id: UUID) {
        guard let old = sessions.removeValue(forKey: id) else { return }
        old.teardown()
        old.killProcess()
        trouble[id] = nil
        memory[id] = nil
        _ = session(for: id)
    }

    /// Reloads every loaded service (View → Reload All Services).
    func reloadAll() {
        for id in Array(sessions.keys) {
            if trouble[id] != nil { restartSession(id) } else { sessions[id]?.reload() }
        }
    }

    // MARK: Memory

    /// Reads the memory of every loaded service's page process.
    func refreshMemory() {
        var result: [UUID: UInt64] = [:]
        for (id, session) in sessions {
            if let pid = session.processID, let bytes = ProcessMemory.footprint(of: pid) {
                result[id] = bytes
            }
        }
        if result != memory { memory = result }
    }

    /// Memory of all loaded services together.
    var totalMemory: UInt64 { memory.values.reduce(0, +) }

    /// Loads a sleeping service for a short while in the background, so that its page
    /// updates the unread badge (and may notify), then it goes back to sleep.
    private func peek(_ id: UUID) {
        guard asleep.remove(id) != nil else { return }
        peeking[id] = Date()
        lastPeek[id] = Date()
        _ = session(for: id)
    }

    /// Loads a sleeping service again.
    func wake(_ id: UUID) {
        // Selected during a background check: it simply stays awake.
        if peeking.removeValue(forKey: id) != nil {
            lastActive[id] = Date()
            return
        }
        guard asleep.remove(id) != nil else { return }
        lastActive[id] = Date()
        _ = session(for: id)
    }

    func service(_ id: UUID) -> ServiceConfig? {
        services.first { $0.id == id }
    }

    var selectedService: ServiceConfig? { selectedID.flatMap(service) }
    var selectedSession: ServiceSession? { selectedID.flatMap { session(for: $0) } }

    // MARK: Selection

    func select(_ id: UUID?) {
        // Switching to a service closes the add/edit page, like leaving a tab.
        if editorRequest != nil { editorRequest = nil }
        if showingSettings { showingSettings = false }
        if id != selectedID { find.hide() }
        if let id { wake(id) }
        guard id != selectedID else { return }
        // The service being left counts as active until now.
        if let previous = selectedID { lastActive[previous] = Date() }
        if let id { lastActive[id] = Date() }
        selectedID = id
        UserDefaults.standard.set(id?.uuidString, forKey: Keys.selected)
    }

    func select(index: Int) {
        guard services.indices.contains(index) else { return }
        select(services[index].id)
    }

    func selectRelative(_ delta: Int) {
        guard !services.isEmpty else { return }
        let current = services.firstIndex { $0.id == selectedID } ?? 0
        let n = services.count
        // Skip disabled services.
        for step in 1...n {
            let candidate = services[((current + delta * step) % n + n) % n]
            if candidate.enabled {
                select(candidate.id)
                return
            }
        }
    }

    /// Cycles to the next service with unread messages, preferring direct mentions.
    func selectNextUnread() {
        guard !services.isEmpty else { return }
        let start = services.firstIndex { $0.id == selectedID } ?? -1
        let order = (1...services.count).map { services[(start + $0 + services.count) % services.count] }
        if let hit = order.first(where: { (unread[$0.id]?.direct ?? 0) > 0 })
            ?? order.first(where: { unread[$0.id]?.indirect == true }) {
            select(hit.id)
        } else {
            NSSound.beep()
        }
    }

    // MARK: Editing

    func add(_ config: ServiceConfig) {
        services.append(config)
        save()
        _ = session(for: config.id)
        select(config.id)
    }

    func update(_ config: ServiceConfig) {
        guard let index = services.firstIndex(where: { $0.id == config.id }) else { return }
        let wasEnabled = services[index].enabled
        services[index] = config
        save()
        if wasEnabled != config.enabled {
            applyEnabled(config)
        } else {
            sessions[config.id]?.apply(config, reloadIfURLChanged: true)
        }
    }

    func setEnabled(_ enabled: Bool, for id: UUID) {
        guard var config = service(id), config.enabled != enabled else { return }
        config.enabled = enabled
        update(config)
    }

    private func applyEnabled(_ config: ServiceConfig) {
        asleep.remove(config.id)
        if config.enabled {
            _ = session(for: config.id)
        } else {
            sessions.removeValue(forKey: config.id)?.teardown()
            unread[config.id] = nil
            trouble[config.id] = nil
            memory[config.id] = nil
            updateDockBadge()
        }
    }

    /// Opens the add (nil) or edit sheet in the main window.
    func requestEditor(_ existing: ServiceConfig?) {
        showWindow?()
        // Opened from Settings: closing the editor returns there.
        let fromSettings = showingSettings
        if let existing { select(existing.id) }
        showingSettings = fromSettings
        editorRequest = EditorRequest(existing: existing)
    }

    /// Shows the Settings page in the main window.
    func openSettings() {
        showWindow?()
        if editorRequest != nil { editorRequest = nil }
        showingSettings = true
    }

    func closeSettings() {
        showingSettings = false
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        services.move(fromOffsets: source, toOffset: destination)
        save()
    }

    func move(_ id: UUID, by delta: Int) {
        guard let from = services.firstIndex(where: { $0.id == id }) else { return }
        let to = from + delta
        guard services.indices.contains(to) else { return }
        services.swapAt(from, to)
        save()
    }

    func confirmRemove(_ id: UUID) {
        guard let config = service(id) else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Remove “\(config.name)”?"
        alert.informativeText = "Its cookies and local data are deleted too, so you will be signed out."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        remove(id)
    }

    private func remove(_ id: UUID) {
        guard let index = services.firstIndex(where: { $0.id == id }) else { return }
        services.remove(at: index)
        sessions.removeValue(forKey: id)?.teardown()
        asleep.remove(id)
        lastActive[id] = nil
        peeking[id] = nil
        lastPeek[id] = nil
        unread[id] = nil
        trouble[id] = nil
        memory[id] = nil
        icons[id] = nil
        if settingsSelection == id { settingsSelection = nil }
        Storage.deleteIcon(id)
        Keychain.delete(id)
        save()
        updateDockBadge()
        if selectedID == id {
            select(services.isEmpty ? nil : services[min(index, services.count - 1)].id)
        }
        // The data store can only be deleted once no web view uses it any more.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            WKWebsiteDataStore.remove(forIdentifier: id) { error in
                if let error { NSLog("IMquisitor: cannot delete data of removed service: \(error)") }
            }
        }
    }

    private func save() {
        Storage.saveServices(services)
        helpers.sync(services)
    }

    // MARK: Web view actions

    func reload(_ id: UUID? = nil) {
        if let id { sessions[id]?.reload() } else { selectedSession?.reload() }
    }

    func goHome(_ id: UUID) {
        sessions[id]?.goHome()
    }

    func fillLogin() { selectedSession?.requestFill() }

    func goBack() { selectedSession?.webView.goBack() }
    func goForward() { selectedSession?.webView.goForward() }

    func zoom(by factor: Double?) {
        guard var config = selectedService else { return }
        let current: Double? = config.zoom
        var newZoom: Double?
        if let factor { newZoom = min(max((current ?? 1.0) * factor, 0.5), 3.0) }
        // At 50 % or 300 % further steps change nothing: don't rewrite services.json for them.
        guard newZoom != current else { return }
        config.zoom = newZoom
        update(config)
    }

    // MARK: Badges, icons, notifications

    func setUnread(_ value: Unread, for id: UUID) {
        guard unread[id] != value else { return }
        unread[id] = value
        updateDockBadge()
    }

    /// Icon found on the website. Cached even when a custom icon hides it.
    func setIcon(_ image: NSImage, for id: UUID) {
        guard let config = service(id) else { return }
        Storage.saveIcon(image, for: id)
        if !config.customIcon { icons[id] = image }
    }

    /// Sets a user-chosen sidebar icon, or (nil) goes back to the website's icon.
    func setCustomIcon(_ image: NSImage?, for id: UUID) {
        guard let index = services.firstIndex(where: { $0.id == id }) else { return }
        if let image, let stored = Storage.saveCustomIcon(image, for: id) {
            services[index].customIcon = true
            icons[id] = stored
        } else {
            Storage.deleteCustomIcon(id)
            services[index].customIcon = false
            icons[id] = Storage.loadIcon(id)
        }
        save()
    }

    func chooseCustomIcon(for id: UUID) {
        if let image = Storage.chooseImage() { setCustomIcon(image, for: id) }
    }

    /// Asks for an image address and uses the downloaded image as the service's icon.
    func chooseCustomIconFromURL(for id: UUID) {
        guard let config = service(id) else { return }
        let alert = NSAlert()
        alert.messageText = "Icon for “\(config.name)” from a link"
        alert.informativeText = "Enter the address of an image (PNG, JPEG, SVG, ICO, …)."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        field.placeholderString = "https://example.com/logo.png"
        if let clip = NSPasteboard.general.string(forType: .string), clip.lowercased().hasPrefix("http") {
            field.stringValue = clip.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Use Image")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let url = Storage.imageURL(from: field.stringValue) else {
            Self.showIconError("That is not a valid image address.")
            return
        }
        Task { @MainActor in
            if let image = await Storage.loadImage(from: url) {
                self.setCustomIcon(image, for: id)
            } else {
                Self.showIconError("Could not load an image from \(url.absoluteString).")
            }
        }
    }

    static func showIconError(_ text: String) {
        let alert = NSAlert()
        alert.messageText = "Cannot use this icon"
        alert.informativeText = text
        alert.runModal()
    }

    /// The total over all services as a badge: "12", "99+", "•" (unread without a count) or nil.
    nonisolated static func badgeText(for values: [Unread]) -> String? {
        // Saturating: counts come from pages, and an overflowing sum would trap.
        let total = values.reduce(0) { min($0 + min(max($1.direct, 0), Unread.maxCount), 100) }
        if total > 0 { return total > 99 ? "99+" : "\(total)" }
        return values.contains(where: { $0.indirect }) ? "•" : nil
    }

    /// Badge text over the enabled services.
    var totalBadgeText: String? {
        Self.badgeText(for: services.filter(\.enabled).compactMap { unread[$0.id] })
    }

    private func updateDockBadge() {
        NSApp.dockTile.badgeLabel = showDockBadge ? totalBadgeText : nil
    }

    func postNotification(serviceID: UUID, notificationID: String,
                          title: String, body: String, tag: String, silent: Bool) {
        guard !doNotDisturb, let config = service(serviceID), config.notifications else { return }
        if isShowingPage(of: serviceID, appActive: NSApp.isActive, mainWindowKey: isMainWindowKey()) { return }
        Notifier.shared.post(serviceID: serviceID, serviceName: config.name, notificationID: notificationID,
                             title: title, body: body, tag: tag, silent: silent || !notificationSound)
    }

    /// Whether the user is looking at the service's page right now (its notifications are then
    /// dropped): IMquisitor is active, its main window is key and shows the service's web view,
    /// not Settings or the add/edit page on top of it.
    func isShowingPage(of serviceID: UUID, appActive: Bool, mainWindowKey: Bool) -> Bool {
        appActive && mainWindowKey && !showingSettings && editorRequest == nil && selectedID == serviceID
    }

    func handleNotificationClick(serviceID: UUID, notificationID: String) {
        guard service(serviceID) != nil else { return }
        select(serviceID)
        showWindow?()
        if !notificationID.isEmpty {
            sessions[serviceID]?.notificationClicked(id: notificationID)
        }
    }
}
