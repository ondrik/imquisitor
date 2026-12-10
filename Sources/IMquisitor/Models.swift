import AppKit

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

    init(id: UUID = UUID(), kind: ServiceKind, name: String, url: URL,
         notifications: Bool = true, customUserAgent: String? = nil, zoom: Double? = nil,
         autofill: Bool = true) {
        self.id = id
        self.kind = kind
        self.name = name
        self.url = url
        self.notifications = notifications
        self.customUserAgent = customUserAgent
        self.zoom = zoom
        self.autofill = autofill
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, name, url, notifications, customUserAgent, zoom, autofill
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
    }
}
