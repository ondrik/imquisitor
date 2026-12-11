import SwiftUI

/// What the content area shows instead of a web view: the add/edit page
/// and Settings (opened like tabs, as in Rambox) or the placeholder of a disabled service.
struct ContentOverlay: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if let request = model.editorRequest {
            ServiceEditor(request: request, model: model)
                .id(request.id) // fresh form state for every request
        } else if model.showingSettings {
            SettingsView(model: model)
        } else if let service = model.selectedService, !service.enabled {
            DisabledServicePage(service: service, icon: model.icons[service.id], model: model)
        } else {
            Color.clear
        }
    }
}

private struct DisabledServicePage: View {
    let service: ServiceConfig
    let icon: NSImage?
    let model: AppModel

    var body: some View {
        VStack(spacing: 14) {
            ServiceIcon(name: service.name, icon: icon)
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .saturation(0)
                .opacity(0.6)
            Text("\(service.name) is disabled")
                .font(.title2.bold())
            Text("It is not loaded and sends no notifications. Your login is kept.")
                .foregroundStyle(.secondary)
            HStack {
                Button("Edit…") { model.requestEditor(service) }
                Button("Enable") { model.setEnabled(true, for: service.id) }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
