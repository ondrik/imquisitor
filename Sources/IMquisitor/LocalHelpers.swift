import Foundation
import Network
import OSLog

/// Runs the "Run with IMquisitor" command of services that have one (a local program
/// that serves the service's page, e.g. on 127.0.0.1). A helper runs while IMquisitor
/// runs and its service is enabled; it is restarted when it exits and stopped when
/// IMquisitor quits. If something already answers on the service's loopback port
/// (e.g. a copy started by hand), no second copy is started.
@MainActor
final class LocalHelpers {
    private struct Running {
        let command: String
        let process: Process
        let started: Date
    }

    private var running: [UUID: Running] = [:]
    /// Services whose helper we deliberately stopped (its exit must not restart it).
    private var stopping: Set<UUID> = []
    private var commands: [UUID: (command: String, url: URL)] = [:]
    /// Quick exits in a row, and when the next start may be tried (backoff).
    private var failures: [UUID: Int] = [:]
    private var notBefore: [UUID: Date] = [:]
    private var timer: Timer?
    private let log = Logger(subsystem: "io.github.ondrik.imquisitor", category: "helper")

    /// Starts, restarts or stops helpers to match the service list.
    func sync(_ services: [ServiceConfig]) {
        var wanted: [UUID: (command: String, url: URL)] = [:]
        for service in services where service.enabled {
            if let command = service.helperCommand?.trimmingCharacters(in: .whitespacesAndNewlines),
               !command.isEmpty {
                wanted[service.id] = (command, service.url)
            }
        }
        for (id, entry) in wanted where commands[id]?.command != entry.command {
            // A new or changed command gets a fresh start.
            failures[id] = nil
            notBefore[id] = nil
        }
        commands = wanted
        for (id, run) in running where wanted[id]?.command != run.command {
            stop(id)
        }
        for id in wanted.keys where running[id] == nil {
            start(id)
        }
        if wanted.isEmpty {
            timer?.invalidate()
            timer = nil
        } else if timer == nil {
            let t = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.restartExited() }
            }
            t.tolerance = 5
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    /// Calls `ready` once the service's page can be loaded: right away without a helper,
    /// otherwise when its loopback port answers (or after a timeout, so the page can show
    /// the error).
    func whenReady(_ config: ServiceConfig, _ ready: @escaping @MainActor () -> Void) {
        guard commands[config.id] != nil, let port = Self.loopbackPort(config.url) else {
            ready()
            return
        }
        let deadline = Date().addingTimeInterval(20)
        func attempt() {
            Self.portAnswers(port) { ok in
                if ok || Date() > deadline {
                    ready()
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        MainActor.assumeIsolated { attempt() }
                    }
                }
            }
        }
        attempt()
    }

    func isHelperService(_ id: UUID) -> Bool { commands[id] != nil }

    func stopAll() {
        for id in Array(running.keys) { stop(id) }
        timer?.invalidate()
        timer = nil
    }

    // MARK: Processes

    private func start(_ id: UUID) {
        guard let (command, url) = commands[id], running[id] == nil else { return }
        if let port = Self.loopbackPort(url) {
            // Don't start a second copy next to one that is already serving.
            Self.portAnswers(port) { [weak self] answers in
                guard let self, !answers, self.commands[id]?.command == command, self.running[id] == nil else { return }
                self.launch(id, command: command)
            }
        } else {
            launch(id, command: command)
        }
    }

    private func launch(_ id: UUID, command: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = Self.shellArguments(for: command)
        var env = ProcessInfo.processInfo.environment
        // Apps started from Finder get a minimal PATH; add Homebrew's.
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
        env["IMQUISITOR_HELPER"] = "1"
        process.environment = env
        if let logFile = Self.openLog(id) {
            process.standardOutput = logFile
            process.standardError = logFile
        }
        process.standardInput = FileHandle.nullDevice
        process.terminationHandler = { [weak self] p in
            let status = p.terminationStatus
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.exited(id, process: p, status: status) }
            }
        }
        do {
            try process.run()
            running[id] = Running(command: command, process: process, started: Date())
            log.info("Started helper for \(id.uuidString, privacy: .public): pid \(process.processIdentifier)")
        } catch {
            log.error("Cannot start helper for \(id.uuidString, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    private func stop(_ id: UUID) {
        guard let run = running.removeValue(forKey: id) else { return }
        stopping.insert(id)
        Self.terminate(run.process)
    }

    /// The arguments for /bin/sh. A simple command ("program args", possibly preceded by
    /// VAR=value) is exec'd, so the helper process is the program itself and stopping it
    /// reaches the program. Anything with shell syntax ("cd dir && ./server", pipes,
    /// redirections, ";") runs as a script; `terminate` then stops the script's children too.
    nonisolated static func shellArguments(for command: String) -> [String] {
        if command.rangeOfCharacter(from: CharacterSet(charactersIn: ";&|<>()`\n")) != nil {
            return ["-c", command]
        }
        // `exec VAR=1 program` would look for a program named "VAR=1"; env takes assignments.
        if command.range(of: #"^[A-Za-z_][A-Za-z0-9_]*="#, options: .regularExpression) != nil {
            return ["-c", "exec /usr/bin/env " + command]
        }
        return ["-c", "exec " + command]
    }

    /// Stops a helper and the programs its shell started.
    private static func terminate(_ process: Process) {
        guard process.isRunning else { return }
        let pkill = Process()
        pkill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        pkill.arguments = ["-TERM", "-P", String(process.processIdentifier)]
        pkill.standardOutput = FileHandle.nullDevice
        pkill.standardError = FileHandle.nullDevice
        if (try? pkill.run()) != nil { pkill.waitUntilExit() }
        process.terminate()
    }

    private func exited(_ id: UUID, process: Process, status: Int32) {
        if stopping.remove(id) != nil, running[id]?.process !== process { return }
        guard let run = running[id], run.process === process else { return }
        running[id] = nil
        log.info("Helper for \(id.uuidString, privacy: .public) exited with status \(status)")
        // Exits after a while (e.g. to restart into an upgraded version) restart at once.
        // Quick exits back off: 15 s, 30 s, 1 min, … up to 10 minutes between attempts.
        if Date().timeIntervalSince(run.started) > 10 {
            failures[id] = nil
            notBefore[id] = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                MainActor.assumeIsolated { self.start(id) }
            }
        } else {
            let count = (failures[id] ?? 0) + 1
            failures[id] = count
            let delay = Self.backoff(afterFailures: count)
            notBefore[id] = Date().addingTimeInterval(delay)
            log.error("Helper for \(id.uuidString, privacy: .public) exited quickly (\(count)x); next try in \(Int(delay)) s. See its log in helpers/.")
        }
    }

    nonisolated static func backoff(afterFailures count: Int) -> TimeInterval {
        min(15 * pow(2, Double(max(count, 1) - 1)), 600)
    }

    private func restartExited() {
        let now = Date()
        for id in commands.keys where running[id] == nil && (notBefore[id] ?? .distantPast) <= now { start(id) }
    }

    // MARK: Helpers

    private static func openLog(_ id: UUID) -> FileHandle? {
        let dir = Storage.directory.appendingPathComponent("helpers", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(id.uuidString + ".log")
        // Start over when the log has grown past 1 MB.
        if let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 1 << 20 {
            try? FileManager.default.removeItem(at: url)
        }
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return nil }
        handle.seekToEndOfFile()
        return handle
    }

    static func loopbackPort(_ url: URL) -> UInt16? {
        guard let host = url.host?.lowercased(), ["127.0.0.1", "localhost", "::1"].contains(host) else { return nil }
        return UInt16(exactly: url.port ?? (url.scheme == "https" ? 443 : 80))
    }

    /// Whether something accepts TCP connections on the loopback port, over IPv4 (127.0.0.1)
    /// or IPv6 (::1). A "localhost" helper may listen on only one of them (Node, for example,
    /// often binds only ::1 on macOS).
    static func portAnswers(_ port: UInt16, _ done: @escaping @MainActor (Bool) -> Void) {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            DispatchQueue.main.async { MainActor.assumeIsolated { done(false) } }
            return
        }
        let hosts: [NWEndpoint.Host] = ["127.0.0.1", "::1"]
        let connections = hosts.map { NWConnection(host: $0, port: nwPort, using: .tcp) }
        var finished = false
        var failed = 0
        // Called on the main queue: true as soon as one answers, false once all failed.
        let report: @MainActor (Bool) -> Void = { ok in
            guard !finished else { return }
            if !ok {
                failed += 1
                if failed < connections.count { return }
            }
            finished = true
            connections.forEach { $0.cancel() }
            done(ok)
        }
        for connection in connections {
            var reported = false
            connection.stateUpdateHandler = { state in
                let result: Bool
                switch state {
                case .ready: result = true
                case .failed, .waiting: result = false
                default: return
                }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard !reported else { return }
                        reported = true
                        report(result)
                    }
                }
            }
            connection.start(queue: .global(qos: .utility))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            MainActor.assumeIsolated {
                guard !finished else { return }
                finished = true
                connections.forEach { $0.cancel() }
                done(false)
            }
        }
    }
}
