import AppKit
import Combine

/// Keeps IMquisitor up to date:
/// - notices when a newer IMquisitor has been installed over the running one (e.g. by
///   `brew upgrade`) and restarts into it: right away while the app is in the background,
///   otherwise when the user clicks the restart button in the sidebar;
/// - checks GitHub for a newer release (every 6 hours and on request) and offers it:
///   as a `brew upgrade` command for Homebrew installs, otherwise as "Install and Restart",
///   which downloads the release and replaces the app in place.
/// Logins and the selected service survive a restart, so it costs only a reload.
@MainActor
final class UpdateWatcher: ObservableObject {
    /// Version installed on disk, when it differs from the running one.
    @Published private(set) var installedVersion: String?

    /// Restart automatically while IMquisitor is not the active app.
    @Published var autoRestart: Bool {
        didSet {
            UserDefaults.standard.set(autoRestart, forKey: Self.autoRestartKey)
            restartIfIdle()
        }
    }

    static let autoRestartKey = "restartAfterUpdate"

    /// A newer release on GitHub.
    struct Release: Equatable {
        let version: String
        let page: URL
        let zip: URL?
    }

    /// Newer release on GitHub than the running version (nil = none known).
    @Published private(set) var available: Release?
    /// Result of the last check, for Settings ("Up to date", an error, …).
    @Published private(set) var lastCheck: String?
    @Published private(set) var installing = false

    /// Look for new releases every 6 hours.
    @Published var checkAutomatically: Bool {
        didSet {
            UserDefaults.standard.set(checkAutomatically, forKey: Self.checkKey)
            if checkAutomatically { Task { await checkForUpdates(userInitiated: false) } }
        }
    }

    static let checkKey = "checkForUpdates"
    private static let latestReleaseAPI = URL(string: "https://api.github.com/repos/ondrik/imquisitor/releases/latest")!
    private var releaseTimer: Timer?

    /// Installed through the Homebrew cask (then updates go through `brew upgrade`).
    static var installedByHomebrew: Bool {
        ["/opt/homebrew/Caskroom/imquisitor", "/usr/local/Caskroom/imquisitor"]
            .contains { FileManager.default.fileExists(atPath: $0) }
    }

    private let running: Stamp?
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []

    /// What identifies a build: version, CI build number and commit.
    private struct Stamp: Equatable {
        let version: String
        let build: String
        let commit: String

        init?(_ info: [String: Any]?) {
            guard let info, let version = info["CFBundleShortVersionString"] as? String else { return nil }
            self.version = version
            build = info["CFBundleVersion"] as? String ?? ""
            commit = info["IMQCommit"] as? String ?? ""
        }
    }

    init() {
        autoRestart = UserDefaults.standard.object(forKey: Self.autoRestartKey) as? Bool ?? true
        checkAutomatically = UserDefaults.standard.object(forKey: Self.checkKey) as? Bool ?? true
        running = Stamp(Bundle.main.infoDictionary)
    }

    func start() {
        guard running != nil, timer == nil else { return }
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        let releaseTimer = Timer(timeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.checkForUpdates(userInitiated: false) }
            }
        }
        releaseTimer.tolerance = 600
        RunLoop.main.add(releaseTimer, forMode: .common)
        self.releaseTimer = releaseTimer
        // First check shortly after launch, when the services have started loading.
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self else { return }
            Task { await self.checkForUpdates(userInitiated: false) }
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.restartIfIdle() }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        })
    }

    /// Reads Info.plist from disk (not the cached bundle) and compares it.
    private func check() {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let installed = Stamp(plist),
              // The executable must be in place too (an installer may still be copying).
              FileManager.default.isExecutableFile(atPath: Bundle.main.bundleURL
                  .appendingPathComponent("Contents/MacOS/IMquisitor").path)
        else { return }
        let newer = installed != running ? installed.version : nil
        if installedVersion != newer { installedVersion = newer }
        restartIfIdle()
    }

    /// Whether a restart now would interrupt something (a call, or the add/edit page with
    /// unsaved input). Set by AppModel.
    var isBusy: @MainActor () -> Bool = { false }

    /// Restarts into an installed update while IMquisitor is in the background, but not during
    /// a call or while the add/edit page is open; the 30 s check tries again until it is over.
    private func restartIfIdle() {
        guard autoRestart, installedVersion != nil, !NSApp.isActive, !isBusy() else { return }
        // Give an installer a moment to finish writing the bundle.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.installedVersion != nil, !NSApp.isActive, !self.isBusy() else { return }
            // The user is working in another app: come back in the background.
            self.restart(inBackground: true)
        }
    }

    /// Quits and opens the installed app again once this process has exited. In the background
    /// (automatic restart), the new instance is not activated and doesn't bring up its window.
    func restart(inBackground: Bool = false) {
        let path = Bundle.main.bundlePath
        let pid = ProcessInfo.processInfo.processIdentifier
        let relauncher = Process()
        relauncher.executableURL = URL(fileURLWithPath: "/bin/sh")
        relauncher.arguments = ["-c", Relaunch.script(waitingFor: pid, inBackground: inBackground), path]
        do {
            try relauncher.run()
        } catch {
            NSLog("IMquisitor: cannot restart after the update: \(error)")
            return
        }
        NSApp.terminate(nil)
    }

    // MARK: Releases on GitHub

    /// Asks GitHub for the latest release. A user-initiated check reports its result in a dialog.
    func checkForUpdates(userInitiated: Bool) async {
        guard userInitiated || checkAutomatically, let running else { return }
        var request = URLRequest(url: Self.latestReleaseAPI, timeoutInterval: 30)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("IMquisitor/\(running.version)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                throw UpdateError("GitHub answered HTTP \(http.statusCode)")
            }
            struct Latest: Decodable {
                struct Asset: Decodable {
                    let name: String
                    let browser_download_url: URL
                }
                let tag_name: String
                let html_url: URL
                let assets: [Asset]
            }
            let latest = try JSONDecoder().decode(Latest.self, from: data)
            let version = latest.tag_name.hasPrefix("v") ? String(latest.tag_name.dropFirst()) : latest.tag_name
            let zip = latest.assets.first { $0.name.hasPrefix("IMquisitor") && $0.name.hasSuffix(".zip") }?
                .browser_download_url
            let newer = Self.isNewer(version, than: running.version)
            available = newer ? Release(version: version, page: latest.html_url, zip: zip) : nil
            lastCheck = newer ? "IMquisitor \(version) is available." : "Up to date (latest release: \(version))."
            if userInitiated {
                if newer { offerAvailable() } else { Self.info("IMquisitor is up to date", lastCheck ?? "") }
            }
        } catch {
            lastCheck = "Last check failed: \(error.localizedDescription)"
            NSLog("IMquisitor: update check failed: \(error)")
            if userInitiated { Self.info("Cannot check for updates", error.localizedDescription) }
        }
    }

    /// Compares dotted version numbers ("0.10.1" > "0.9.3").
    nonisolated static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let b = current.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// Dialog for an available release: brew command, or download and install.
    func offerAvailable() {
        guard let release = available else { return }
        let alert = NSAlert()
        alert.messageText = "IMquisitor \(release.version) is available"
        let homebrew = Self.installedByHomebrew
        if homebrew {
            alert.informativeText = "You installed IMquisitor with Homebrew, so update it there:\n\n"
                + "brew upgrade --cask imquisitor\n\nIMquisitor restarts into the new version by itself."
            alert.addButton(withTitle: "Copy Command")
        } else {
            alert.informativeText = "You are running \(running?.version ?? "?"). IMquisitor can download the new "
                + "version, replace itself and restart; your services and logins are kept."
            alert.addButton(withTitle: "Install and Restart")
        }
        alert.addButton(withTitle: "Release Notes")
        alert.addButton(withTitle: "Later")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            if homebrew {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("brew upgrade --cask imquisitor", forType: .string)
            } else {
                Task { await install(release) }
            }
        case .alertSecondButtonReturn:
            NSWorkspace.shared.open(release.page)
        default:
            break
        }
    }

    /// Downloads the release zip, checks it, replaces the running app bundle and restarts.
    private func install(_ release: Release) async {
        guard !installing else { return }
        guard let zipURL = release.zip else {
            NSWorkspace.shared.open(release.page)
            return
        }
        installing = true
        defer { installing = false }
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("IMquisitor-update-\(UUID().uuidString)")
        do {
            try fm.createDirectory(at: work, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: work) }
            let (downloaded, response) = try await URLSession.shared.download(from: zipURL)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                throw UpdateError("download failed with HTTP \(http.statusCode)")
            }
            let zip = work.appendingPathComponent("IMquisitor.zip")
            try fm.moveItem(at: downloaded, to: zip)
            try await Self.run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])
            let newApp = work.appendingPathComponent("IMquisitor.app")
            guard let bundle = Bundle(url: newApp),
                  bundle.bundleIdentifier == Bundle.main.bundleIdentifier,
                  let version = bundle.infoDictionary?["CFBundleShortVersionString"] as? String,
                  Self.isNewer(version, than: running?.version ?? "0") || version == release.version
            else { throw UpdateError("the downloaded file is not a newer IMquisitor") }
            // In case the download was marked as coming from the internet.
            try? await Self.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", newApp.path])
            let current = Bundle.main.bundleURL
            guard fm.isWritableFile(atPath: current.deletingLastPathComponent().path) else {
                throw UpdateError("cannot write to \(current.deletingLastPathComponent().path)")
            }
            _ = try fm.replaceItemAt(current, withItemAt: newApp, backupItemName: nil, options: [])
            restart()
        } catch {
            NSLog("IMquisitor: installing the update failed: \(error)")
            let alert = NSAlert()
            alert.messageText = "The update could not be installed"
            alert.informativeText = "\(error.localizedDescription)\n\nYou can download it from the release page instead."
            alert.addButton(withTitle: "Open Release Page")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(release.page) }
        }
    }

    private nonisolated static func run(_ tool: String, _ arguments: [String]) async throws {
        try await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus != 0 {
                throw UpdateError("\((tool as NSString).lastPathComponent) failed (\(process.terminationStatus))")
            }
        }.value
    }

    private static func info(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }
}

/// How IMquisitor starts itself again after an update.
enum Relaunch {
    /// Passed to the new instance after an automatic restart in the background.
    static let backgroundArgument = "--imq-relaunched-in-background"

    /// Whether this process was started by an automatic restart in the background.
    static var isBackgroundRelaunch: Bool {
        ProcessInfo.processInfo.arguments.contains(backgroundArgument)
    }

    /// Shell script (for `/bin/sh -c`, with the app's path as $0) that waits until the process
    /// has exited and opens the app again. In the background, `open -g` doesn't activate it.
    static func script(waitingFor pid: Int32, inBackground: Bool) -> String {
        let open = inBackground
            ? "/usr/bin/open -g \"$0\" --args \(backgroundArgument)"
            : "/usr/bin/open \"$0\""
        return "while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.2; done; \(open)"
    }
}

struct UpdateError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
