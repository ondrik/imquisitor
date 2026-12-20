import SwiftUI
import UniformTypeIdentifiers

struct SidebarView: View {
    static let width: CGFloat = 68
    /// UserDefaults key: show ⌘1…⌘9 next to the service icons.
    static let showShortcutsKey = "showShortcutHints"

    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 12) {
                    ForEach(Array(model.services.enumerated()), id: \.element.id) { index, service in
                        ServiceButton(service: service,
                                      index: index,
                                      count: model.services.count,
                                      icon: model.icons[service.id],
                                      unread: model.unread[service.id] ?? Unread(),
                                      selected: model.selectedID == service.id && !model.showingSettings,
                                      asleep: model.asleep.contains(service.id),
                                      trouble: model.trouble[service.id],
                                      memory: model.memory[service.id],
                                      model: model)
                    }
                    AddServiceButton(model: model)
                }
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
            }

            Divider().padding(.horizontal, 14)

            VStack(spacing: 8) {
                UpdateButton(updates: model.updates)

                Button {
                    model.doNotDisturb.toggle()
                } label: {
                    Image(systemName: model.doNotDisturb ? "bell.slash.fill" : "bell")
                        .font(.system(size: 15))
                        .frame(width: 36, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(model.doNotDisturb ? Color.orange : Color.secondary)
                .help(model.doNotDisturb ? "Notifications are off (⇧⌘D)" : "Turn notifications off (⇧⌘D)")

                Button {
                    if model.showingSettings { model.closeSettings() } else { model.openSettings() }
                } label: {
                    Image(systemName: model.showingSettings ? "gearshape.fill" : "gearshape")
                        .font(.system(size: 15))
                        .frame(width: 36, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(model.showingSettings ? Color.accentColor.opacity(0.18) : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(model.showingSettings ? Color.accentColor : Color.secondary)
                .help("Settings (⌘,)")
            }
            .padding(.vertical, 10)
        }
        .frame(width: Self.width)
        .frame(maxHeight: .infinity)
        .background(Color(nsColor: .underPageBackgroundColor))
        .overlay(alignment: .trailing) {
            Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 1)
        }
    }
}

/// Green: a newer IMquisitor has been installed (e.g. by `brew upgrade`); click to restart into it.
/// Blue: a newer release is available on GitHub; click for the update dialog.
private struct UpdateButton: View {
    @ObservedObject var updates: UpdateWatcher

    var body: some View {
        if updates.installedVersion == nil, let release = updates.available {
            Button {
                updates.offerAvailable()
            } label: {
                Image(systemName: updates.installing ? "hourglass.circle.fill" : "arrow.down.circle.fill")
                    .font(.system(size: 17))
                    .frame(width: 36, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .disabled(updates.installing)
            .help(updates.installing ? "Installing IMquisitor \(release.version)…"
                                     : "IMquisitor \(release.version) is available. Click to update.")
        } else if let version = updates.installedVersion {
            Button {
                updates.restart()
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                    .font(.system(size: 17))
                    .frame(width: 36, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.green)
            .help("IMquisitor \(version) is installed. Click to restart into it; your logins are kept.")
        }
    }
}

/// "+" tile right below the last service.
private struct AddServiceButton: View {
    let model: AppModel
    @State private var hovering = false

    var body: some View {
        Button {
            model.requestEditor(nil)
        } label: {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                .foregroundStyle(hovering ? Color.primary.opacity(0.6) : Color.secondary.opacity(0.6))
                .overlay {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(hovering ? Color.primary : Color.secondary)
                }
                .frame(width: 40, height: 40)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Add service (⌘N)")
    }
}

private struct ServiceButton: View {
    let service: ServiceConfig
    let index: Int
    let count: Int
    let icon: NSImage?
    let unread: Unread
    let selected: Bool
    let asleep: Bool
    let trouble: ServiceTrouble?
    /// Memory of the page's process in bytes (nil = not loaded or unknown).
    let memory: UInt64?
    let model: AppModel

    @State private var hovering = false
    /// Something (a file, image, link…) is dragged over the icon.
    @State private var dragOver = false
    @AppStorage(SidebarView.showShortcutsKey) private var showShortcuts = true

    var body: some View {
        Button {
            model.select(service.id)
        } label: {
            ServiceIcon(name: service.name, icon: icon)
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .saturation(service.enabled ? (asleep ? 0.4 : 1) : 0)
                .opacity(service.enabled && !asleep ? (selected || hovering ? 1 : 0.7)
                                                    : (selected || hovering ? 0.55 : 0.35))
                .overlay(alignment: .topTrailing) {
                    if service.enabled {
                        UnreadBadge(unread: unread).offset(x: 7, y: -6)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if service.enabled && trouble != nil {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.yellow)
                            .padding(2)
                            .background(Circle().fill(Color(nsColor: .underPageBackgroundColor)))
                            .offset(x: 6, y: 5)
                    } else if service.enabled && asleep {
                        Image(systemName: "moon.zzz.fill")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(3)
                            .background(Circle().fill(Color(nsColor: .underPageBackgroundColor)))
                            .offset(x: 6, y: 5)
                    }
                }
                .overlay(alignment: .leading) {
                    // ⌘1…⌘9 select the first nine services. Drawn in the margin left
                    // of the icon (between it and the selection bar), so the sidebar
                    // layout does not change.
                    if showShortcuts && index < 9 {
                        // ⌘ above the digit: narrow enough for the margin.
                        VStack(spacing: -1) {
                            Text("⌘")
                            Text("\(index + 1)")
                        }
                        .font(.system(size: 8, weight: .medium).monospacedDigit())
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                        .opacity(selected || hovering ? 1 : 0.7)
                        .fixedSize()
                        .frame(width: 9)
                        .offset(x: -10.5)
                        .allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: .infinity)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary)
                        .frame(width: 4, height: selected ? 28 : (hovering ? 12 : 0))
                        .offset(x: -1)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .overlay {
            if dragOver {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.accentColor, lineWidth: 2)
                    .frame(width: 46, height: 46)
            }
        }
        // Spring-loading: hold a dragged file over a service to switch to it, then drop it
        // into the chat. The page itself receives the drop (WebKit passes it to the site).
        // .item: also file promises, e.g. the floating screenshot thumbnail, which
        // offers no file URL until it is dropped.
        .onDrop(of: [.item], isTargeted: $dragOver) { _ in false }
        .onChange(of: dragOver) { _, over in
            guard over else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                if dragOver { model.select(service.id) }
            }
        }
        .animation(.easeOut(duration: 0.12), value: selected)
        .animation(.easeOut(duration: 0.12), value: hovering)
        .help(helpText)
        .contextMenu {
            if let memory {
                Text("Memory: \(ProcessMemory.format(memory))")
                Divider()
            }
            if service.enabled && !asleep {
                if trouble != nil {
                    Button("Restart") { model.restartSession(service.id) }
                }
                Button("Reload") { model.reload(service.id) }
                Button("Go to Start Page") { model.goHome(service.id) }
                if model.selectedID != service.id {
                    Button("Sleep Now") { model.sleep(service.id) }
                }
            } else if service.enabled {
                Button("Wake Up") { model.wake(service.id) }
            }
            Button("Edit…") { model.requestEditor(service) }
            Button(service.enabled ? "Disable" : "Enable") { model.setEnabled(!service.enabled, for: service.id) }
            Button("Choose Icon…") { model.chooseCustomIcon(for: service.id) }
            Button("Icon from Link…") { model.chooseCustomIconFromURL(for: service.id) }
            if service.customIcon {
                Button("Use Website Icon") { model.setCustomIcon(nil, for: service.id) }
            }
            Divider()
            Button("Move Up") { model.move(service.id, by: -1) }.disabled(index == 0)
            Button("Move Down") { model.move(service.id, by: 1) }.disabled(index == count - 1)
            Divider()
            Button("Remove…", role: .destructive) { model.confirmRemove(service.id) }
        }
    }
}

extension ServiceButton {
    fileprivate var helpText: String {
        var text = index < 9 ? "\(service.name)  (⌘\(index + 1))" : service.name
        if !service.enabled {
            text += " (disabled)"
        } else if trouble == .notResponding {
            text += " (not responding)"
        } else if trouble == .crashing {
            text += " (keeps crashing)"
        } else if asleep {
            text += " (asleep: click to load)"
        }
        if let memory { text += "\n\(ProcessMemory.format(memory)) of memory" }
        return text
    }
}

struct ServiceIcon: View {
    let name: String
    let icon: NSImage?

    private static let palette: [Color] = [
        Color(red: 0.35, green: 0.40, blue: 0.95), Color(red: 0.13, green: 0.59, blue: 0.53),
        Color(red: 0.85, green: 0.36, blue: 0.25), Color(red: 0.55, green: 0.33, blue: 0.80),
        Color(red: 0.16, green: 0.50, blue: 0.80), Color(red: 0.80, green: 0.55, blue: 0.10),
    ]

    var body: some View {
        if let icon {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .padding(3)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.white)
        } else {
            ZStack {
                Self.palette[name.unicodeScalars.reduce(0) { $0 + Int($1.value) } % Self.palette.count]
                Text(initials)
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
    }

    private var initials: String {
        let words = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let letters = words.prefix(2).compactMap(\.first)
        return letters.isEmpty ? "?" : String(letters).uppercased()
    }
}

struct UnreadBadge: View {
    let unread: Unread

    var body: some View {
        if unread.direct > 0 {
            Text(unread.direct > 99 ? "99+" : "\(unread.direct)")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .frame(minWidth: 18, minHeight: 18)
                .background(Capsule().fill(Color.red))
                .overlay(Capsule().stroke(Color(nsColor: .underPageBackgroundColor), lineWidth: 2))
        } else if unread.indirect {
            Circle()
                .fill(Color.primary.opacity(0.75))
                .frame(width: 10, height: 10)
                .overlay(Circle().stroke(Color(nsColor: .underPageBackgroundColor), lineWidth: 2))
                .offset(x: -3, y: 3)
        }
    }
}
