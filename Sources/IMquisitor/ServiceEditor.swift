import AppKit
import SwiftUI

struct ServiceEditor: View {
    let request: EditorRequest
    let model: AppModel

    @State private var kind: ServiceKind
    @State private var name: String
    @State private var urlText: String
    @State private var notifications: Bool
    @State private var userAgent: String
    @State private var username: String
    @State private var password = ""
    @State private var autofill: Bool
    @State private var enabled: Bool
    /// 0 = never.
    @State private var sleepAfter: Int
    /// 0 = never.
    @State private var checkWhileAsleep: Int
    @State private var helperCommand: String
    @State private var unreadSelector: String
    /// Adding starts with the service catalog; the form follows.
    @State private var choosingKind: Bool
    /// User-chosen icon (nil = use the website's icon).
    @State private var customImage: NSImage?
    @State private var iconChanged = false
    @State private var iconLink = ""
    @State private var iconLoading = false
    @State private var iconError: String?
    /// "Forget Saved Login" was clicked: the saved password must not be used again.
    @State private var forgotLogin = false
    /// Username of the login already in the keychain (nil = none saved, or forgotten).
    private var savedUsername: String? { forgotLogin ? nil : request.savedUsername }

    init(request: EditorRequest, model: AppModel) {
        self.request = request
        self.model = model
        let existing = request.existing
        let kind = existing?.kind ?? .discord
        _kind = State(initialValue: kind)
        _name = State(initialValue: existing?.name ?? kind.displayName)
        _urlText = State(initialValue: existing?.url.absoluteString ?? kind.defaultURL)
        _notifications = State(initialValue: existing?.notifications ?? true)
        _userAgent = State(initialValue: existing?.customUserAgent ?? "")
        _autofill = State(initialValue: existing?.autofill ?? true)
        _enabled = State(initialValue: existing?.enabled ?? true)
        _sleepAfter = State(initialValue: existing?.sleepAfterMinutes ?? 0)
        _checkWhileAsleep = State(initialValue: existing?.checkWhileAsleepMinutes ?? 0)
        _helperCommand = State(initialValue: existing?.helperCommand ?? "")
        _unreadSelector = State(initialValue: existing?.unreadSelector ?? "")
        _choosingKind = State(initialValue: existing == nil)
        // Loaded by the request, once: this init runs again on every change of the model.
        _customImage = State(initialValue: request.customIcon)
        _username = State(initialValue: request.savedUsername ?? "")
    }

    private var isEditing: Bool { request.existing != nil }

    private func close() {
        model.editorRequest = nil
    }

    private var previewIcon: NSImage? {
        customImage ?? request.websiteIcon
    }

    private func setCustomImage(_ image: NSImage?) {
        customImage = image
        iconChanged = true
    }

    private func loadIconFromLink() {
        guard let url = Storage.imageURL(from: iconLink) else {
            iconError = "Not a valid image address."
            return
        }
        loadIcon(from: url)
    }

    private func loadIcon(from url: URL) {
        iconError = nil
        iconLoading = true
        Task { @MainActor in
            let image = await Storage.loadImage(from: url)
            iconLoading = false
            if let image {
                setCustomImage(image)
                iconLink = ""
            } else {
                iconError = "Could not load an image from that address."
            }
        }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var parsedURL: URL? {
        var text = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty && !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header bar, like a Rambox settings tab.
            HStack(spacing: 12) {
                ServiceIcon(name: name, icon: previewIcon)
                    .frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(isEditing ? "Edit \(request.existing?.name ?? "Service")" : "Add Service")
                        .font(.title2.bold())
                    Text(isEditing ? kind.displayName
                         : choosingKind ? "Choose a service" : "\(kind.displayName): where it lives and how it behaves")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", role: .cancel) { close() }
                    .keyboardShortcut(.cancelAction)
                if !choosingKind {
                    Button(isEditing ? "Save" : "Add") { save() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(parsedURL == nil || trimmedName.isEmpty)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)

            Divider()

            if choosingKind {
                ServiceCatalog { picked, suggestedName in
                    let previous = kind
                    kind = picked
                    applyKindDefaults(from: previous, to: picked)
                    if let suggestedName, !suggestedName.isEmpty { name = suggestedName }
                    choosingKind = false
                }
            } else {
                Form {
                    Section {
                        Toggle("Enabled", isOn: $enabled)
                        LabeledContent("Service") {
                            HStack {
                                Text(kind.displayName)
                                if !isEditing {
                                    Button("Change…") { choosingKind = true }
                                }
                            }
                        }
                        TextField("Name", text: $name, prompt: Text("e.g. Discord (work)"))
                        TextField("URL", text: $urlText, prompt: Text(kind.urlPlaceholder))
                        Toggle("Show notifications", isOn: $notifications)
                        Picker("Sleep when unused for", selection: $sleepAfter) {
                            ForEach(Self.sleepChoices(including: sleepAfter), id: \.self) { minutes in
                                Text(Self.sleepLabel(minutes)).tag(minutes)
                            }
                        }
                        .help("A sleeping service is unloaded to save memory and battery; "
                              + "it sends no notifications until you select it again.")
                        if sleepAfter > 0 {
                            Picker("While asleep, check for new messages", selection: $checkWhileAsleep) {
                                ForEach(Self.checkChoices(including: checkWhileAsleep), id: \.self) { minutes in
                                    Text(Self.checkLabel(minutes)).tag(minutes)
                                }
                            }
                            .help("Loads the service in the background for about a minute to update its "
                                  + "unread badge, then lets it sleep again.")
                        }
                        if kind == .custom {
                            TextField("Run with IMquisitor", text: $helperCommand,
                                      prompt: Text("Optional command, e.g. a local server"))
                                .help("IMquisitor starts this command (in /bin/sh, with Homebrew on the PATH) "
                                      + "before loading the service, restarts it when it exits and stops it "
                                      + "when you quit or disable the service.")
                        }
                        TextField("Custom user agent", text: $userAgent, prompt: Text("Empty = Safari (default)"))
                        TextField("Unread count element", text: $unreadSelector,
                                  prompt: Text(kind == .custom ? "Optional CSS selector, e.g. .unread-badge"
                                                               : "Empty = built-in detection"))
                            .help("For sites that do not show the unread count in their title: a CSS selector of "
                                  + "the badge(s) with the count. Numbers in all matching elements are added up; "
                                  + "a matching element without a number shows a dot. Find it with "
                                  + "right-click → Inspect Element.")
                        LabeledContent("Icon") {
                            HStack(spacing: 10) {
                                ServiceIcon(name: name, icon: previewIcon)
                                    .frame(width: 40, height: 40)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .dropDestination(for: URL.self) { urls, _ in
                                        guard let url = urls.first else { return false }
                                        loadIcon(from: url)
                                        return true
                                    }
                                    .help("Drop an image file or an image from a browser here")
                                Button("Choose Image…") {
                                    if let image = Storage.chooseImage() { setCustomImage(image) }
                                }
                                if customImage != nil {
                                    Button("Use Website Icon") { setCustomImage(nil) }
                                }
                            }
                        }
                        LabeledContent("Icon from link") {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    TextField("Icon from link", text: $iconLink,
                                              prompt: Text("https://example.com/logo.png"))
                                        .labelsHidden()
                                        .onSubmit(loadIconFromLink)
                                    if iconLoading {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Button("Load", action: loadIconFromLink)
                                            .disabled(iconLink.trimmingCharacters(in: .whitespaces).isEmpty)
                                    }
                                }
                                if let iconError {
                                    Text(iconError).font(.caption).foregroundStyle(.red)
                                }
                            }
                        }
                    } footer: {
                        Text(kind.hint)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Section {
                        TextField("Username", text: $username, prompt: Text("Optional"))
                        SecureField("Password", text: $password,
                                    prompt: Text(savedUsername != nil ? "Saved (type to replace)" : "Optional"))
                        Toggle("Fill in automatically on sign-in pages", isOn: $autofill)
                        if savedUsername != nil {
                            Button("Forget Saved Login", role: .destructive) {
                                username = ""
                                password = ""
                                forgotLogin = true
                            }
                        }
                    } header: {
                        Text("Login")
                    } footer: {
                        Text("Stored in your macOS login keychain and filled only on this service's own HTTPS sites. ⇧⌘L fills it on demand.")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .formStyle(.grouped)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    /// Replaces the name and URL that still hold the previous kind's defaults.
    private func applyKindDefaults(from old: ServiceKind, to new: ServiceKind) {
        if name.isEmpty || name == old.displayName { name = new.displayName }
        if urlText.isEmpty || urlText == old.defaultURL { urlText = new.defaultURL }
    }

    private static let standardSleepChoices = [0, 5, 15, 30, 60, 120, 240, 480]

    private static let standardCheckChoices = [0, 5, 10, 15, 30, 60, 120, 240, 480, 720, 1440]

    static func checkChoices(including current: Int) -> [Int] {
        standardCheckChoices.contains(current) ? standardCheckChoices
            : (standardCheckChoices + [current]).sorted()
    }

    /// The standard choices, plus a value set by hand in services.json.
    private static func sleepChoices(including current: Int) -> [Int] {
        standardSleepChoices.contains(current) ? standardSleepChoices
            : (standardSleepChoices + [current]).sorted()
    }

    static func checkLabel(_ minutes: Int) -> String {
        if minutes <= 0 { return "Never" }
        if minutes == 1440 { return "Once a day" }
        return "Every " + sleepLabel(minutes)
    }

    static func sleepLabel(_ minutes: Int) -> String {
        if minutes <= 0 { return "Never" }
        if minutes % 60 == 0 { return minutes == 60 ? "1 hour" : "\(minutes / 60) hours" }
        return "\(minutes) minutes"
    }

    private var savedUnreadSelector: String? {
        let selector = unreadSelector.trimmingCharacters(in: .whitespacesAndNewlines)
        return selector.isEmpty ? nil : selector
    }

    private var savedHelperCommand: String? {
        let command = helperCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        return kind == .custom && !command.isEmpty ? command : nil
    }

    private func save() {
        guard let url = parsedURL else { return }
        let agent = userAgent.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = request.existing?.id ?? UUID()
        guard saveLogin(for: id) else { return }
        if let existing = request.existing {
            let edits = ServiceEdits(
                name: trimmedName, url: url, notifications: notifications,
                customUserAgent: agent.isEmpty ? nil : agent, autofill: autofill,
                enabled: enabled != existing.enabled ? enabled : nil,
                sleepAfterMinutes: sleepAfter > 0 ? sleepAfter : nil,
                checkWhileAsleepMinutes: sleepAfter > 0 && checkWhileAsleep > 0 ? checkWhileAsleep : nil,
                helperCommand: savedHelperCommand, unreadSelector: savedUnreadSelector)
            // Start from the service as it is now, not as it was when the editor opened.
            if let current = model.service(existing.id) { model.update(edits.applied(to: current)) }
        } else {
            model.add(ServiceConfig(id: id, kind: kind, name: trimmedName, url: url,
                                    notifications: notifications,
                                    customUserAgent: agent.isEmpty ? nil : agent,
                                    autofill: autofill, enabled: enabled,
                                    sleepAfterMinutes: sleepAfter > 0 ? sleepAfter : nil,
                                    checkWhileAsleepMinutes: sleepAfter > 0 && checkWhileAsleep > 0
                                        ? checkWhileAsleep : nil,
                                    helperCommand: savedHelperCommand,
                                    unreadSelector: savedUnreadSelector))
        }
        if iconChanged { model.setCustomIcon(customImage, for: id) }
        close()
    }

    /// Writes the login fields to the keychain. Returns false (after telling the user) on failure.
    private func saveLogin(for id: UUID) -> Bool {
        let change = Self.loginChange(username: username, password: password,
                                      savedUsername: request.savedUsername, forgotten: forgotLogin,
                                      storedPassword: { Keychain.load(id)?.password })
        switch change {
        case .keep:
            return true
        case .delete:
            Keychain.delete(id)
            return true
        case .save(let credential):
            return store(credential, id)
        }
    }

    /// What saving the editor does with the keychain item.
    enum LoginChange: Equatable {
        case keep, delete, save(Credential)
    }

    /// - Parameters:
    ///   - savedUsername: username of the saved login when the editor opened (nil = none).
    ///   - forgotten: "Forget Saved Login" was clicked; the saved password is not reused.
    ///   - storedPassword: reads the saved password, when it is kept for a new username.
    static func loginChange(username: String, password: String, savedUsername: String?,
                            forgotten: Bool, storedPassword: () -> String?) -> LoginChange {
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        if user.isEmpty { return savedUsername != nil ? .delete : .keep }
        if !password.isEmpty { return .save(Credential(username: user, password: password)) }
        guard let savedUsername, !forgotten else {
            return .save(Credential(username: user, password: ""))
        }
        if user == savedUsername { return .keep } // nothing changed
        // Username changed, password kept: save it again with the stored password.
        return .save(Credential(username: user, password: storedPassword() ?? ""))
    }

    private func store(_ credential: Credential, _ id: UUID) -> Bool {
        if Keychain.save(credential, for: id, label: trimmedName) { return true }
        let alert = NSAlert()
        alert.messageText = "Could not save the login to the keychain."
        alert.runModal()
        return false
    }
}
