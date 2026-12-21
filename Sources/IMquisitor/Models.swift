import AppKit
import UniformTypeIdentifiers

/// A configured service instance (e.g. "Discord (work)"), persisted to disk.
struct ServiceConfig: Codable, Identifiable, Equatable {
    var id: UUID
    var kind: ServiceKind
    var name: String
    var url: URL
    var notifications: Bool
    var customUserAgent: String?
    var zoom: Double?
    /// Fill the saved login (see Keychain) automatically on sign-in pages.
    var autofill: Bool
    /// The sidebar shows a user-chosen image instead of the site's icon.
    var customIcon: Bool
    /// Disabled services are not loaded (no web view, notifications or badges); their login is kept.
    var enabled: Bool
    /// Unload the service after it has not been looked at for this many minutes (nil = never).
    /// It is loaded again when selected; while unloaded it sends no notifications.
    var sleepAfterMinutes: Int?
    /// While asleep, load the service in the background every this many minutes for about a
    /// minute to refresh its unread badge, then let it sleep again (nil = never).
    var checkWhileAsleepMinutes: Int?
    /// A command IMquisitor runs while the service is enabled, e.g. a local program that
    /// serves the service's page (nil = none). See LocalHelpers.
    var helperCommand: String?
    /// CSS selector of the element(s) that show the unread count, for sites whose title
    /// has none (nil = the built-in counter of the service type, or the page title).
    var unreadSelector: String?

    init(id: UUID = UUID(), kind: ServiceKind, name: String, url: URL,
         notifications: Bool = true, customUserAgent: String? = nil, zoom: Double? = nil,
         autofill: Bool = true, customIcon: Bool = false,
         enabled: Bool = true, sleepAfterMinutes: Int? = nil, checkWhileAsleepMinutes: Int? = nil,
         helperCommand: String? = nil, unreadSelector: String? = nil) {
        self.id = id
        self.kind = kind
        self.name = name
        self.url = url
        self.notifications = notifications
        self.customUserAgent = customUserAgent
        self.zoom = zoom
        self.autofill = autofill
        self.customIcon = customIcon
        self.enabled = enabled
        self.sleepAfterMinutes = sleepAfterMinutes
        self.checkWhileAsleepMinutes = checkWhileAsleepMinutes
        self.helperCommand = helperCommand
        self.unreadSelector = unreadSelector
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, name, url, notifications, customUserAgent, zoom, autofill, customIcon, enabled, sleepAfterMinutes,
             checkWhileAsleepMinutes, helperCommand, unreadSelector
    }

    // Tolerant decoding so that older/newer config files keep loading.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        kind = (try? c.decode(ServiceKind.self, forKey: .kind)) ?? .custom
        name = try c.decode(String.self, forKey: .name)
        url = try c.decode(URL.self, forKey: .url)
        notifications = try c.decodeIfPresent(Bool.self, forKey: .notifications) ?? true
        customUserAgent = try c.decodeIfPresent(String.self, forKey: .customUserAgent)
        zoom = try c.decodeIfPresent(Double.self, forKey: .zoom)
        autofill = try c.decodeIfPresent(Bool.self, forKey: .autofill) ?? true
        customIcon = try c.decodeIfPresent(Bool.self, forKey: .customIcon) ?? false
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        sleepAfterMinutes = try? c.decodeIfPresent(Int.self, forKey: .sleepAfterMinutes)
        checkWhileAsleepMinutes = try? c.decodeIfPresent(Int.self, forKey: .checkWhileAsleepMinutes)
        helperCommand = try? c.decodeIfPresent(String.self, forKey: .helperCommand)
        unreadSelector = try? c.decodeIfPresent(String.self, forKey: .unreadSelector)
    }

    var internalHosts: [String] {
        var hosts = kind.extraInternalHosts
        if let host = url.host?.lowercased() { hosts.append(host) }
        return hosts
    }

    // MARK: Links

    /// The host belongs to the service: clicked links to it stay in the app.
    func isInternalHost(_ host: String) -> Bool {
        let h = host.lowercased()
        return internalHosts.contains { h == $0 || h.hasSuffix("." + $0) }
    }

    /// Whether a frame may post notifications as this service: the main frame, or an iframe
    /// on one of the service's own hosts. Third-party embeds (ads, widgets) may not.
    func acceptsNotification(fromMainFrame isMainFrame: Bool, host: String) -> Bool {
        isMainFrame || (!host.isEmpty && isInternalHost(host))
    }

    func isInternal(_ url: URL) -> Bool {
        guard let host = url.host, !host.isEmpty else { return true }
        return isInternalHost(host)
    }

    /// A Google link to another signed-in account of this service: the service's own host
    /// (or Google's account chooser) with `?authuser=N` (Meet, Chat, Voice) or a `/u/N/` path
    /// (Gmail, Messages). Google's account menu opens these in a new tab; the app switches
    /// accounts in place instead. Links to other Google apps (a Gmail thread posted in Chat)
    /// are not switches, nor are links to the account of `current` (the page shown, if known).
    func isAccountSwitchURL(_ url: URL, from current: URL? = nil) -> Bool {
        guard let host = url.host?.lowercased(), host == "google.com" || host.hasSuffix(".google.com"),
              host == self.url.host?.lowercased() || isAuthURL(url),
              let account = Self.googleAccount(in: url) else { return false }
        if let current, let shown = Self.googleAccount(in: current) { return account != shown }
        return true
    }

    /// The Google account a URL names: the value of `authuser`, or N in a `/u/N/` path.
    static func googleAccount(in url: URL) -> String? {
        if let item = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first(where: { $0.name.lowercased() == "authuser" }) {
            return item.value ?? ""
        }
        let parts = url.pathComponents
        return zip(parts, parts.dropFirst()).first { $0 == "u" && !$1.isEmpty && $1.allSatisfy(\.isNumber) }?.1
    }

    /// The service's own sign-in hosts (see ServiceKind.authHosts).
    func isAuthURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return kind.authHosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// Sign-in pages of common account providers ("Sign in with Google/Apple/…"). Any
    /// service may use them, so they stay in the app (in a popup or in place) instead of
    /// going to the default browser, where the sign-in could not reach the service.
    static let identityProviders: [(host: String, pathPrefix: String)] = [
        ("accounts.google.com", "/"),
        ("appleid.apple.com", "/"),
        ("login.microsoftonline.com", "/"),
        ("login.live.com", "/"),
        ("login.microsoft.com", "/"),
        ("github.com", "/login"),
        ("www.facebook.com", "/dialog/oauth"),
        ("www.facebook.com", "/login"),
        ("m.facebook.com", "/dialog/oauth"),
    ]

    func isSignInURL(_ url: URL) -> Bool {
        if isAuthURL(url) { return true }
        guard let host = url.host?.lowercased() else { return false }
        let path = url.path.isEmpty ? "/" : url.path
        return Self.identityProviders.contains { host == $0.host && path.hasPrefix($0.pathPrefix) }
    }
}

struct Unread: Equatable {
    /// Number of direct messages / mentions.
    var direct = 0
    /// Something unread, but without a count (e.g. a "•" in the title).
    var indirect = false

    /// The largest count taken from a page. Anything above is shown as "99+" anyway.
    static let maxCount = 9_999

    /// A count posted by a page: any JSON number (or garbage), clamped to 0...maxCount.
    /// Pages and their iframes can post anything, e.g. 1e20 from a title "(99999999999999999999)".
    static func count(fromPage value: Any?) -> Int {
        guard let number = value as? NSNumber else { return 0 }
        let raw = number.doubleValue
        guard raw.isFinite, raw > 0 else { return 0 }
        return Int(min(raw, Double(maxCount)))
    }
}

/// The fields the service editor changes. Saving applies them to the service as it is
/// *now*, so changes made elsewhere while the editor was open (custom icon, zoom, enabled
/// from the sidebar menu) are kept.
struct ServiceEdits: Equatable {
    var name: String
    var url: URL
    var notifications: Bool
    var customUserAgent: String?
    var autofill: Bool
    /// nil = the editor's switch wasn't touched; keep the current value.
    var enabled: Bool?
    var sleepAfterMinutes: Int?
    var checkWhileAsleepMinutes: Int?
    var helperCommand: String?
    var unreadSelector: String?

    func applied(to current: ServiceConfig) -> ServiceConfig {
        var config = current
        config.name = name
        config.url = url
        config.notifications = notifications
        config.customUserAgent = customUserAgent
        config.autofill = autofill
        if let enabled { config.enabled = enabled }
        config.sleepAfterMinutes = sleepAfterMinutes
        config.checkWhileAsleepMinutes = checkWhileAsleepMinutes
        config.helperCommand = helperCommand
        config.unreadSelector = unreadSelector
        return config
    }
}

struct EditorRequest: Identifiable {
    let id = UUID()
    let existing: ServiceConfig?
    /// Read once when the editor opens: the view is rebuilt on every keystroke and model
    /// change, and these would otherwise be read from disk and the keychain each time.
    let websiteIcon: NSImage?
    let customIcon: NSImage?
    /// Username of the login already in the keychain (nil = none saved).
    let savedUsername: String?

    init(existing: ServiceConfig?) {
        self.existing = existing
        websiteIcon = existing.flatMap { Storage.loadIcon($0.id) }
        customIcon = existing.flatMap { $0.customIcon ? Storage.loadCustomIcon($0.id) : nil }
        savedUsername = existing.flatMap { Keychain.username(for: $0.id) }
    }
}

enum Storage {
    static let directory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("IMquisitor", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()

    static var servicesFile: URL { directory.appendingPathComponent("services.json") }

    static var iconsDirectory: URL {
        let dir = directory.appendingPathComponent("icons", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func loadServices() -> [ServiceConfig] {
        loadServices(from: servicesFile)
    }

    /// Loads the service list. An entry that can't be read (e.g. written by a newer version, or
    /// edited by hand) is skipped instead of discarding the whole list. If anything was skipped,
    /// or the file isn't a list at all, the file is first copied to `services.json.broken`, so
    /// the next save can't destroy the only copy.
    static func loadServices(from file: URL) -> [ServiceConfig] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        let entries: [LossyService]
        do {
            entries = try JSONDecoder().decode([LossyService].self, from: data)
        } catch {
            NSLog("IMquisitor: cannot parse \(file.path): \(error)")
            keepBrokenCopy(of: file)
            return []
        }
        let services = entries.compactMap(\.value)
        if services.count < entries.count {
            NSLog("IMquisitor: skipped \(entries.count - services.count) unreadable service(s) in \(file.path)")
            keepBrokenCopy(of: file)
        }
        return services
    }

    /// One element of services.json; `value` is nil if it can't be decoded.
    private struct LossyService: Decodable {
        let value: ServiceConfig?
        init(from decoder: Decoder) throws {
            do {
                value = try ServiceConfig(from: decoder)
            } catch {
                NSLog("IMquisitor: unreadable service entry: \(error)")
                value = nil
            }
        }
    }

    private static func keepBrokenCopy(of file: URL) {
        let copy = file.appendingPathExtension("broken")
        try? FileManager.default.removeItem(at: copy)
        do {
            try FileManager.default.copyItem(at: file, to: copy)
            NSLog("IMquisitor: kept a copy of the unreadable file as \(copy.path)")
        } catch {
            NSLog("IMquisitor: cannot copy \(file.path): \(error)")
        }
    }

    static func saveServices(_ services: [ServiceConfig]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(services).write(to: servicesFile, options: .atomic)
        } catch {
            NSLog("IMquisitor: cannot save services: \(error)")
        }
    }

    private static func iconURL(_ id: UUID) -> URL {
        iconsDirectory.appendingPathComponent("\(id.uuidString).png")
    }

    static func loadIcon(_ id: UUID) -> NSImage? {
        NSImage(contentsOf: iconURL(id))
    }

    static func saveIcon(_ image: NSImage, for id: UUID) {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: iconURL(id), options: .atomic)
    }

    static func deleteIcon(_ id: UUID) {
        try? FileManager.default.removeItem(at: iconURL(id))
        deleteCustomIcon(id)
    }

    // MARK: Custom (user-chosen) icons

    private static func customIconURL(_ id: UUID) -> URL {
        iconsDirectory.appendingPathComponent("\(id.uuidString).custom.png")
    }

    static func loadCustomIcon(_ id: UUID) -> NSImage? {
        NSImage(contentsOf: customIconURL(id))
    }

    /// Scales the image to fit 256×256 px, stores it as PNG and returns the stored image.
    static func saveCustomIcon(_ image: NSImage, for id: UUID) -> NSImage? {
        guard let png = pngData(image, maxPixels: 256) else { return nil }
        do {
            try png.write(to: customIconURL(id), options: .atomic)
        } catch {
            NSLog("IMquisitor: cannot save custom icon: \(error)")
            return nil
        }
        return NSImage(data: png)
    }

    static func deleteCustomIcon(_ id: UUID) {
        try? FileManager.default.removeItem(at: customIconURL(id))
    }

    private static func pngData(_ image: NSImage, maxPixels: CGFloat) -> Data? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(maxPixels / size.width, maxPixels / size.height)
        let width = max(Int((size.width * scale).rounded()), 1)
        let height = max(Int((size.height * scale).rounded()), 1)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        image.draw(in: NSRect(x: 0, y: 0, width: width, height: height),
                   from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    /// Parses what the user typed as an image address ("example.com/logo.png" and
    /// "localhost:8080/logo.png" get https://, like the service URL field).
    static func imageURL(from text: String) -> URL? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let lower = t.lowercased()
        if !lower.contains("://") && !lower.hasPrefix("data:") && !lower.hasPrefix("file:") { t = "https://" + t }
        guard let url = URL(string: t), let scheme = url.scheme?.lowercased(),
              ["http", "https", "data", "file"].contains(scheme) else { return nil }
        return url
    }

    /// Downloads (or reads) an image. Returns nil if it is not a readable image.
    static func loadImage(from url: URL) async -> NSImage? {
        if url.isFileURL { return NSImage(contentsOf: url) }
        guard let (data, response) = try? await URLSession.shared.data(from: url) else { return nil }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return nil }
        guard let image = NSImage(data: data), image.isValid, image.size.width > 0 else { return nil }
        return image
    }

    /// Lets the user pick an image file. Returns nil when cancelled or unreadable.
    @MainActor
    static func chooseImage() -> NSImage? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.message = "Choose an icon for the service"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return NSImage(contentsOf: url)
    }
}
