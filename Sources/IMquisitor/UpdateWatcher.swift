import AppKit
import Combine

/// Notices when a newer IMquisitor has been installed over the running one (e.g. by
/// `brew upgrade`) and restarts into it: right away while the app is in the background,
/// otherwise when the user clicks the restart button in the sidebar (or the menu item).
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

    private func restartIfIdle() {
        guard autoRestart, installedVersion != nil, !NSApp.isActive else { return }
        // Give an installer a moment to finish writing the bundle.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.installedVersion != nil, !NSApp.isActive else { return }
            self.restart()
        }
    }

    /// Quits and opens the installed app again once this process has exited.
    func restart() {
        let path = Bundle.main.bundlePath
        let pid = ProcessInfo.processInfo.processIdentifier
        let relauncher = Process()
        relauncher.executableURL = URL(fileURLWithPath: "/bin/sh")
        relauncher.arguments = ["-c",
                                "while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$0\"",
                                path]
        do {
            try relauncher.run()
        } catch {
            NSLog("IMquisitor: cannot restart after the update: \(error)")
            return
        }
        NSApp.terminate(nil)
    }
}
