import SwiftUI

/// Shown at the top of the selected service when its page hangs or keeps crashing.
struct TroubleBanner: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if let id = model.selectedID, let trouble = model.trouble[id], let service = model.service(id) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                Text(trouble == .crashing ? "\(service.name) keeps crashing."
                                          : "\(service.name) is not responding.")
                    .lineLimit(1)
                Spacer(minLength: 8)
                if trouble == .notResponding {
                    Button("Wait") { model.setTrouble(nil, for: id) }
                        .help("Hide this message. It comes back if the page still does not answer.")
                }
                Button(trouble == .crashing ? "Try Again" : "Restart") { model.restartSession(id) }
                    .keyboardShortcut(.defaultAction)
                    .help("Start the page again in a new process. Your login is kept.")
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color(nsColor: .separatorColor)))
        }
    }
}
