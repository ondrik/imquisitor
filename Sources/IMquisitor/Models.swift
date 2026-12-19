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

    init(id: UUID = UUID(), kind: ServiceKind, name: String, url: URL,
         notifications: Bool = true, customUserAgent: String? = nil, zoom: Double? = nil,
         autofill: Bool = true, customIcon: Bool = false,
         enabled: Bool = true, sleepAfterMinutes: Int? = nil, checkWhileAsleepMinutes: Int? = nil,
         helperCommand: String? = nil) {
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
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, name, url, notifications, customUserAgent, zoom, autofill, customIcon, enabled, sleepAfterMinutes,
             checkWhileAsleepMinutes, helperCommand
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
    }

    var internalHosts: [String] {
        var hosts = kind.extraInternalHosts
        if let host = url.host?.lowercased() { hosts.append(host) }
        return hosts
    }
}

struct Unread: Equatable {
    /// Number of direct messages / mentions.
    var direct = 0
    /// Something unread, but without a count (e.g. a "•" in the title).
    var indirect = false
}

struct EditorRequest: Identifiable {
    let id = UUID()
    let existing: ServiceConfig?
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
        guard let data = try? Data(contentsOf: servicesFile) else { return [] }
        do {
            return try JSONDecoder().decode([ServiceConfig].self, from: data)
        } catch {
            NSLog("IMquisitor: cannot parse \(servicesFile.path): \(error)")
            return []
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

    /// Parses what the user typed as an image address ("example.com/logo.png" gets https://).
    static func imageURL(from text: String) -> URL? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if !t.contains(":") { t = "https://" + t }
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
