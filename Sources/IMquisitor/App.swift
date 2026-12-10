import AppKit

@main
@MainActor
enum IMquisitorMain {
    /// NSApplication.delegate is weak, so keep a strong reference here.
    static var delegate: AppDelegate!

    static func main() {
        let app = NSApplication.shared
        delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }
}
