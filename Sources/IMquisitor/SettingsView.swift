import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel
    // The selected tab (model.settingsTab): without an explicit selection, the first click on
    // What's New switched back to General: the tab's content changed while switching (the
    // release notes started loading), and the macOS tab view reset itself to the first tab.
    // The release notes (model.releaseNotes) are owned by the model, not by the tab, so
    // opening the tab doesn't create and start them mid-switch.

    var body: some View {
        VStack(spacing: 0) {
            // Header bar, like the add/edit page.
            HStack(spacing: 12) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                Text("Settings").font(.title2.bold())
                Spacer()
                Button("Done") { model.closeSettings() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)

            Divider()

            TabView(selection: $model.settingsTab) {
                GeneralSettings(model: model)
                    .tabItem { Label("General", systemImage: "gearshape") }
                    .tag(SettingsTab.general)
                ServicesSettings(model: model)
                    .tabItem { Label("Services", systemImage: "square.stack") }
                    .tag(SettingsTab.services)
                ReleaseNotesSettings(loader: model.releaseNotes)
                    .tabItem { Label("What's New", systemImage: "sparkles") }
                    .tag(SettingsTab.whatsNew)
            }
            .frame(maxWidth: 720)
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        // Fetched when Settings opens, so switching to What's New finds it ready.
        .task { await model.releaseNotes.load() }
    }
}

enum SettingsTab: Hashable {
    case general, services, whatsNew
}

private struct GeneralSettings: View {
    @ObservedObject var model: AppModel
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @State private var reverting = false
    @AppStorage(SidebarView.showShortcutsKey) private var showShortcuts = true

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Open IMquisitor at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in setLaunchAtLogin(enabled) }
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
            }

            Section("Sidebar") {
                Toggle("Show ⌘1…⌘9 next to the service icons", isOn: $showShortcuts)
            }

            Section {
                Toggle("Show IMquisitor in the menu bar", isOn: $model.showMenuBarIcon)
                LabeledContent("Show or hide IMquisitor from any app") {
                    ShortcutRecorder(model: model)
                }
                if let error = model.globalShortcutError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            } header: {
                Text("Menu Bar and Shortcut")
            } footer: {
                Text("The menu bar icon shows the total unread count; its menu lists your services. "
                     + "The shortcut works everywhere, e.g. ⌃⌥⌘I.")
                    .foregroundStyle(.secondary)
            }

            Section("Notifications") {
                Toggle("Do Not Disturb", isOn: $model.doNotDisturb)
                Toggle("Play a sound", isOn: $model.notificationSound)
                Toggle("Show unread count on the Dock icon", isOn: $model.showDockBadge)
                LabeledContent("Banners, alerts, Focus") {
                    Button("Open System Settings…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }

            Section("About") {
                LabeledContent("Version") {
                    Text(AppVersion.description).textSelection(.enabled)
                }
                UpdateSettings(updates: model.updates)
            }

            Section("Data") {
                LabeledContent("Service list and icons") {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([Storage.directory])
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        if reverting {
            reverting = false
            return
        }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginError = nil
        } catch {
            loginError = "Could not change the login item: \(error.localizedDescription)"
            let actual = SMAppService.mainApp.status == .enabled
            if actual != enabled {
                reverting = true
                launchAtLogin = actual
            }
        }
    }
}

private struct ServicesSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            List(selection: $model.settingsSelection) {
                ForEach(model.services) { service in
                    HStack(spacing: 10) {
                        Toggle("Enabled", isOn: Binding(
                            get: { service.enabled },
                            set: { model.setEnabled($0, for: service.id) }))
                            .labelsHidden()
                            .toggleStyle(.checkbox)
                            .help("Enabled")
                        ServiceIcon(name: service.name, icon: model.icons[service.id])
                            .frame(width: 22, height: 22)
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        Text(service.name)
                            .foregroundStyle(service.enabled ? .primary : .secondary)
                        Spacer()
                        if let bytes = model.memory[service.id] {
                            Text(ProcessMemory.format(bytes))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .help("Memory used by this service's page")
                        } else if service.enabled && model.asleep.contains(service.id) {
                            Text("asleep").foregroundStyle(.tertiary)
                        }
                        Text(service.kind.displayName)
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 110, alignment: .trailing)
                    }
                    .tag(service.id)
                    .contextMenu {
                        Button("Edit…") { model.requestEditor(service) }
                        Button("Remove…", role: .destructive) { model.confirmRemove(service.id) }
                    }
                }
                .onMove { model.move(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))

            HStack(spacing: 6) {
                Button {
                    model.requestEditor(nil)
                } label: {
                    Image(systemName: "plus").frame(width: 14, height: 14)
                }
                .help("Add service")
                Button {
                    if let selection = model.settingsSelection { model.confirmRemove(selection) }
                } label: {
                    Image(systemName: "minus").frame(width: 14, height: 14)
                }
                .disabled(model.settingsSelection == nil)
                .help("Remove selected service")
                Spacer()
                Text(memorySummary).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Edit…") {
                    if let service = model.settingsSelection.flatMap(model.service) { model.requestEditor(service) }
                }
                .disabled(model.settingsSelection == nil)
            }
        }
        .padding(16)
        .task {
            // Fresh numbers while the list is shown.
            while !Task.isCancelled {
                model.refreshMemory()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private var memorySummary: String {
        let total = model.totalMemory
        guard total > 0 else { return "Drag to reorder." }
        return "Drag to reorder. Pages use \(ProcessMemory.format(total)) in total; "
            + "put rarely used ones to sleep to save memory."
    }
}

/// Records the global shortcut: click, then press the keys. Esc cancels, ⌫ removes it.
private struct ShortcutRecorder: View {
    @ObservedObject var model: AppModel
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button(recording ? "Type the shortcut…" : (model.globalShortcut?.display ?? "Record Shortcut")) {
                if recording { stop() } else { start() }
            }
            .frame(minWidth: 130)
            if model.globalShortcut != nil && !recording {
                Button {
                    model.globalShortcut = nil
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Remove the shortcut")
            }
        }
        .onDisappear { stop() }
    }

    private func start() {
        recording = true
        // Pressing the current shortcut should record it, not hide the app.
        model.hotKey.unregister()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if Int(event.keyCode) == kVK_Escape && flags.isEmpty {
                stop()
            } else if [kVK_Delete, kVK_ForwardDelete].contains(Int(event.keyCode)) && flags.isEmpty {
                model.globalShortcut = nil
                stop()
            } else if let shortcut = HotKeyShortcut.from(event), shortcut.isUsable {
                model.globalShortcut = shortcut
                stop()
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording {
            recording = false
            model.applyGlobalShortcut()
        }
    }
}

/// What happens when a newer version is installed over the running one (e.g. by Homebrew).
private struct UpdateSettings: View {
    @ObservedObject var updates: UpdateWatcher

    var body: some View {
        Toggle("Check for new versions automatically", isOn: $updates.checkAutomatically)
        LabeledContent {
            Button("Check Now") { Task { await updates.checkForUpdates(userInitiated: true) } }
        } label: {
            Text(updates.lastCheck ?? "Not checked yet.")
                .foregroundStyle(.secondary)
        }
        if updates.installedVersion == nil, let release = updates.available {
            LabeledContent("IMquisitor \(release.version) is available") {
                Button(UpdateWatcher.installedByHomebrew ? "Update…" : "Install and Restart…") {
                    updates.offerAvailable()
                }
                .disabled(updates.installing)
            }
        }
        Toggle("After an update, restart automatically while IMquisitor is in the background",
               isOn: $updates.autoRestart)
        if let version = updates.installedVersion {
            LabeledContent("IMquisitor \(version) is installed") {
                Button("Restart Now") { updates.restart() }
            }
        }
    }
}
