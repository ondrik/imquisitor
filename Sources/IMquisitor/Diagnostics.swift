import AppKit
import OSLog

/// Help → Copy Diagnostics: a plain-text report for bug reports (version, system, settings,
/// services and IMquisitor's recent log messages), copied to the clipboard.
/// Service names and full URLs are left out; only each service's type and host are listed.
@MainActor
enum Diagnostics {
    static let issuesURL = URL(string: "https://github.com/ondrik/imquisitor/issues/new")!

    static func copy(model: AppModel) {
        let header = report(model: model)
        Task {
            let log = await Task.detached(priority: .userInitiated) { recentLog() }.value
            let text = header + "\n## Recent log (last 2 hours)\n" + (log.isEmpty ? "(nothing)\n" : log)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)

            let alert = NSAlert()
            alert.messageText = "Diagnostics copied"
            alert.informativeText = "Paste them into a bug report. They contain the version, macOS, your settings, "
                + "the type and address of each service (not their names) and IMquisitor's recent log messages."
            alert.addButton(withTitle: "Open Issue Page")
            alert.addButton(withTitle: "OK")
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.open(issuesURL)
            }
        }
    }

    static func report(model: AppModel) -> String {
        var lines: [String] = []
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        lines.append("## IMquisitor diagnostics")
        lines.append("Version: \(AppVersion.description)")
        lines.append("macOS: \(os), \(arch), \(hardwareModel())")
        lines.append("Installed at: \(Bundle.main.bundlePath)\(UpdateWatcher.installedByHomebrew ? " (Homebrew)" : "")")
        if let newer = model.updates.installedVersion { lines.append("Newer version installed, not yet running: \(newer)") }
        if let available = model.updates.available { lines.append("Newer release available: \(available.version)") }
        lines.append("")
        lines.append("## Settings")
        lines.append("Do Not Disturb: \(model.doNotDisturb), sound: \(model.notificationSound), "
            + "Dock badge: \(model.showDockBadge), restart after update: \(model.updates.autoRestart), "
            + "check for updates: \(model.updates.checkAutomatically), menu bar icon: \(model.showMenuBarIcon), "
            + "global shortcut: \(model.globalShortcut?.display ?? "none")")
        lines.append("")
        lines.append("## Services (\(model.services.count))")
        for (index, service) in model.services.enumerated() {
            var flags: [String] = []
            if !service.enabled { flags.append("disabled") }
            if model.asleep.contains(service.id) { flags.append("asleep") }
            if model.selectedID == service.id { flags.append("selected") }
            if !service.notifications { flags.append("notifications off") }
            if let minutes = service.sleepAfterMinutes { flags.append("sleeps after \(minutes) min") }
            if let minutes = service.checkWhileAsleepMinutes { flags.append("checks every \(minutes) min while asleep") }
            if service.helperCommand != nil { flags.append("runs a local helper") }
            if service.customUserAgent != nil { flags.append("custom user agent") }
            if service.unreadSelector != nil { flags.append("custom unread selector") }
            if let trouble = model.trouble[service.id] {
                flags.append(trouble == .crashing ? "keeps crashing" : "not responding")
            }
            if let bytes = model.memory[service.id] { flags.append(ProcessMemory.format(bytes)) }
            if let zoom = service.zoom { flags.append("zoom \(Int(zoom * 100))%") }
            if let unread = model.unread[service.id], unread.direct > 0 || unread.indirect {
                flags.append("unread \(unread.direct)\(unread.indirect ? "+" : "")")
            }
            let host = service.url.host ?? "?"
            lines.append("\(index + 1). \(service.kind.rawValue) @ \(host)" + (flags.isEmpty ? "" : " [\(flags.joined(separator: ", "))]"))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// IMquisitor's own messages from the unified log of this process: the drag/update
    /// loggers and the NSLog lines that start with "IMquisitor:".
    nonisolated static func recentLog(limit: Int = 150) -> String {
        do {
            let store = try OSLogStore(scope: .currentProcessIdentifier)
            let since = store.position(date: Date().addingTimeInterval(-2 * 3600))
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
            var lines: [String] = []
            for entry in try store.getEntries(at: since) {
                guard let log = entry as? OSLogEntryLog else { continue }
                let ours = log.subsystem == "io.github.ondrik.imquisitor"
                    || log.composedMessage.hasPrefix("IMquisitor:")
                guard ours else { continue }
                let category = log.category.isEmpty ? "" : "[\(log.category)] "
                lines.append("\(formatter.string(from: log.date)) \(category)\(log.composedMessage)")
                if lines.count > limit { lines.removeFirst() }
            }
            return lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n")
        } catch {
            return "(cannot read the log: \(error.localizedDescription))\n"
        }
    }

    private static func hardwareModel() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return "?" }
        var buffer = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &buffer, &size, nil, 0)
        return String(cString: buffer)
    }
}
