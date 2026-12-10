import SwiftUI

struct ServiceEditor: View {
    let request: EditorRequest
    let model: AppModel

    @Environment(\.dismiss) private var dismiss
    @State private var kind: ServiceKind
    @State private var name: String
    @State private var urlText: String
    @State private var notifications: Bool
    @State private var userAgent: String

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
    }

    private var isEditing: Bool { request.existing != nil }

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
        VStack(alignment: .leading, spacing: 12) {
            Text(isEditing ? "Edit Service" : "Add Service")
                .font(.title2.bold())

            Form {
                Picker("Service", selection: $kind) {
                    ForEach(ServiceKind.allCases) { Text($0.displayName).tag($0) }
                }
                .disabled(isEditing)
                TextField("Name", text: $name, prompt: Text("e.g. Discord (work)"))
                TextField("URL", text: $urlText, prompt: Text(kind.urlPlaceholder))
                Toggle("Show notifications", isOn: $notifications)
                TextField("Custom user agent", text: $userAgent, prompt: Text("Empty = Safari (default)"))
            }
            .formStyle(.grouped)

            Text(kind.hint)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isEditing ? "Save" : "Add") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(parsedURL == nil || trimmedName.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 500)
        .onChange(of: kind) { old, new in
            if name.isEmpty || name == old.displayName { name = new.displayName }
            if urlText.isEmpty || urlText == old.defaultURL { urlText = new.defaultURL }
        }
    }

    private func save() {
        guard let url = parsedURL else { return }
        let agent = userAgent.trimmingCharacters(in: .whitespacesAndNewlines)
        if var config = request.existing {
            config.name = trimmedName
            config.url = url
            config.notifications = notifications
            config.customUserAgent = agent.isEmpty ? nil : agent
            model.update(config)
        } else {
            model.add(ServiceConfig(kind: kind, name: trimmedName, url: url,
                                    notifications: notifications,
                                    customUserAgent: agent.isEmpty ? nil : agent))
        }
        dismiss()
    }
}
