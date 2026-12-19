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
        process.arguments = ["-c", "exec " + command]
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
        run.process.terminate()
    }

    private func exited(_ id: UUID, process: Process, status: Int32) {
        if stopping.remove(id) != nil, running[id]?.process !== process { return }
        guard let run = running[id], run.process === process else { return }
        running[id] = nil
        log.info("Helper for \(id.uuidString, privacy: .public) exited with status \(status)")
        // Exits after a while (e.g. to restart into an upgraded version) restart at once;
        // quick crashes wait for the next timer tick so they don't spin.
        if Date().timeIntervalSince(run.started) > 10 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                MainActor.assumeIsolated { self.start(id) }
            }
        }
    }

    private func restartExited() {
        for id in commands.keys where running[id] == nil { start(id) }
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

    /// Whether something accepts TCP connections on 127.0.0.1:port.
    static func portAnswers(_ port: UInt16, _ done: @escaping @MainActor (Bool) -> Void) {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            DispatchQueue.main.async { MainActor.assumeIsolated { done(false) } }
            return
        }
        let connection = NWConnection(host: "127.0.0.1", port: nwPort, using: .tcp)
        var finished = false
        let finish: (Bool) -> Void = { ok in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard !finished else { return }
                    finished = true
                    connection.cancel()
                    done(ok)
                }
            }
        }
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready: finish(true)
            case .failed, .waiting: finish(false)
            default: break
            }
        }
        connection.start(queue: .global(qos: .utility))
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { finish(false) }
    }
}
