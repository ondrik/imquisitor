import Foundation

/// Version info stamped into Info.plist by scripts/make-app.sh.
enum AppVersion {
    private static func value(_ key: String) -> String? {
        Bundle.main.object(forInfoDictionaryKey: key) as? String
    }

    static var version: String { value("CFBundleShortVersionString") ?? "?" }
    static var build: String { value("CFBundleVersion") ?? "?" }
    static var commit: String? { value("IMQCommit") }
    static var date: String? { value("IMQBuildDate") }

    /// e.g. "0.1.0 (build 57, commit d3b61fb, 2026-12-18 13:20 UTC)"
    static var description: String {
        var parts = ["build \(build)"]
        if let commit { parts.append("commit \(commit)") }
        if let date { parts.append(date) }
        return "\(version) (\(parts.joined(separator: ", ")))"
    }
}
