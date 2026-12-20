import Darwin
import Foundation

/// Something wrong with a service's page, shown as a banner and on its sidebar icon.
enum ServiceTrouble: Equatable {
    /// The page has not answered for a while (e.g. stuck in an endless script).
    case notResponding
    /// The page's process crashed several times in a short time, so it is no longer reloaded.
    case crashing
}

/// Remembers recent crashes of a page's process, to stop reloading a page that crashes
/// again right after every reload.
struct CrashLog {
    /// Crashes within this window count…
    var window: TimeInterval = 5 * 60
    /// …and more than this many of them stop the automatic reloads.
    var limit = 3
    private(set) var times: [Date] = []

    /// Records a crash. Returns true if the page should be reloaded.
    mutating func record(at now: Date = Date()) -> Bool {
        times = times.filter { now.timeIntervalSince($0) < window } + [now]
        return times.count <= limit
    }
}

/// What to do with a page that has not answered for `silence` seconds.
enum HangPolicy {
    /// After this long the service is marked as not responding.
    static let markAfter: TimeInterval = 25
    /// After this long a service in the background is restarted without asking.
    static let restartAfter: TimeInterval = 120

    enum Action: Equatable { case none, mark, restart }

    static func action(silence: TimeInterval, visible: Bool) -> Action {
        if silence >= restartAfter && !visible { return .restart }
        if silence >= markAfter { return .mark }
        return .none
    }
}

/// Memory of the processes that run the service pages.
enum ProcessMemory {
    /// The process's memory footprint (what Activity Monitor shows as "Memory"), in bytes.
    static func footprint(of pid: pid_t) -> UInt64? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        return result == 0 ? info.ri_phys_footprint : nil
    }

    /// "85 MB", "1.4 GB".
    static func format(_ bytes: UInt64) -> String {
        let mb = Double(bytes) / 1_048_576
        if mb < 1000 { return "\(Int(mb.rounded())) MB" }
        return String(format: "%.1f GB", locale: Locale(identifier: "en_US_POSIX"), mb / 1024)
    }
}
