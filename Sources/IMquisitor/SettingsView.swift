import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel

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

            TabView {
                GeneralSettings(model: model)
                    .tabItem { Label("General", systemImage: "gearshape") }
                ServicesSettings(model: model)
                    .tabItem { Label("Services", systemImage: "square.stack") }
            }
            .frame(maxWidth: 720)
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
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
    @State private var selection: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            List(selection: $selection) {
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
                        Text(service.kind.displayName).foregroundStyle(.secondary)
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
                    if let selection { model.confirmRemove(selection) }
                } label: {
                    Image(systemName: "minus").frame(width: 14, height: 14)
                }
                .disabled(selection == nil)
                .help("Remove selected service")
                Spacer()
                Text("Drag to reorder.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Edit…") {
                    if let service = selection.flatMap(model.service) { model.requestEditor(service) }
                }
                .disabled(selection == nil)
            }
        }
        .padding(16)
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
