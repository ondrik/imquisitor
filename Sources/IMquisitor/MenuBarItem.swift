import AppKit
import Combine

/// The menu bar icon: the total unread count next to it, and a menu with the services
/// (unread first in their names), Do Not Disturb and Quit.
@MainActor
final class MenuBarItem: NSObject, NSMenuDelegate {
    private let model: AppModel
    private var item: NSStatusItem?
    private var cancellables = Set<AnyCancellable>()

    init(model: AppModel) {
        self.model = model
        super.init()
        model.$showMenuBarIcon
            .receive(on: RunLoop.main)
            .sink { [weak self] shown in self?.setShown(shown) }
            .store(in: &cancellables)
        model.$unread.map { _ in () }
            .merge(with: model.$services.map { _ in () }, model.$doNotDisturb.map { _ in () })
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.update() }
            .store(in: &cancellables)
    }

    private func setShown(_ shown: Bool) {
        if shown, item == nil {
            let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            let menu = NSMenu()
            menu.delegate = self
            status.menu = menu
            item = status
            update()
        } else if !shown, let status = item {
            NSStatusBar.system.removeStatusItem(status)
            item = nil
        }
    }

    private func update() {
        guard let button = item?.button else { return }
        let symbol = model.doNotDisturb ? "bell.slash" : "bubble.left.and.bubble.right"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "IMquisitor")
        image?.isTemplate = true
        button.image = image
        button.imagePosition = .imageLeading
        let badge = model.totalBadgeText
        button.title = badge.map { " \($0)" } ?? ""
        button.toolTip = badge == nil ? "IMquisitor: nothing unread" : "IMquisitor: \(badge!) unread"
    }

    // MARK: NSMenuDelegate

    /// The menu is built when it opens, so it always shows the current counts.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for service in model.services where service.enabled {
            var title = service.name
            if let unread = model.unread[service.id] {
                if unread.direct > 0 {
                    title += "  (\(unread.direct))"
                } else if unread.indirect {
                    title += "  •"
                }
            }
            let entry = NSMenuItem(title: title, action: #selector(selectService(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = service.id
            entry.state = service.id == model.selectedID ? .on : .off
            if let icon = model.icons[service.id] {
                let small = icon.copy() as? NSImage
                small?.size = NSSize(width: 16, height: 16)
                entry.image = small
            }
            menu.addItem(entry)
        }
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }
        add(to: menu, "Show IMquisitor", #selector(showApp(_:)))
        add(to: menu, "Next Unread", #selector(nextUnread(_:)))
        let dnd = add(to: menu, "Do Not Disturb", #selector(toggleDoNotDisturb(_:)))
        dnd.state = model.doNotDisturb ? .on : .off
        menu.addItem(.separator())
        add(to: menu, "Settings…", #selector(openSettings(_:)))
        add(to: menu, "Quit IMquisitor", #selector(quit(_:)))
    }

    @discardableResult
    private func add(to menu: NSMenu, _ title: String, _ action: Selector) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self
        menu.addItem(entry)
        return entry
    }

    @objc private func selectService(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        model.select(id)
        model.showWindow?()
    }

    @objc private func showApp(_ sender: Any?) { model.showWindow?() }

    @objc private func nextUnread(_ sender: Any?) {
        model.selectNextUnread()
        model.showWindow?()
    }

    @objc private func toggleDoNotDisturb(_ sender: Any?) { model.doNotDisturb.toggle() }
    @objc private func openSettings(_ sender: Any?) { model.openSettings() }
    @objc private func quit(_ sender: Any?) { NSApp.terminate(nil) }
}
