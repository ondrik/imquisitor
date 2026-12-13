import SwiftUI

/// The "Add Service" catalog: a grid of all service types that is filtered as
/// you type (like Rambox). Return picks the first match.
struct ServiceCatalog: View {
    /// Called with the chosen kind and, for "Add … as Custom", the typed name.
    let onPick: (ServiceKind, String?) -> Void

    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var matches: [ServiceKind] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return ServiceKind.allCases }
        let words = q.split(separator: " ").map(String.init)
        let found = ServiceKind.allCases.filter { kind in
            let haystack = ([kind.displayName] + kind.searchKeywords).joined(separator: " ").lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
        // Names starting with the query first, then the rest in catalog order.
        return found.filter { $0.displayName.lowercased().hasPrefix(q) }
            + found.filter { !$0.displayName.lowercased().hasPrefix(q) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search services", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($searchFocused)
                    .onSubmit { if let first = matches.first { onPick(first, nil) } }
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(nsColor: .separatorColor)))
            .frame(maxWidth: 680)
            .padding(.horizontal, 24)
            .padding(.vertical, 16)

            let found = matches
            if found.isEmpty {
                VStack(spacing: 10) {
                    Text("No service matches “\(query)”.").foregroundStyle(.secondary)
                    Button("Add “\(query)” as a Custom Service") {
                        onPick(.custom, query.trimmingCharacters(in: .whitespaces))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120, maximum: 150), spacing: 12)], spacing: 12) {
                        ForEach(Array(found.enumerated()), id: \.element) { index, kind in
                            CatalogTile(kind: kind, highlighted: index == 0 && !query.isEmpty) { onPick(kind, nil) }
                        }
                    }
                    .frame(maxWidth: 820)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .onAppear { searchFocused = true }
    }
}

private struct CatalogTile: View {
    let kind: ServiceKind
    let highlighted: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                CatalogIcon(kind: kind)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                Text(kind.displayName)
                    .font(.callout)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(hovering ? Color.primary.opacity(0.08) : Color.primary.opacity(0.03)))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(highlighted ? Color.accentColor : .clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(highlighted ? "\(kind.displayName) (press Return)" : kind.displayName)
    }
}

/// The service's own favicon when it loads, otherwise a letter avatar.
private struct CatalogIcon: View {
    let kind: ServiceKind

    var body: some View {
        if kind == .custom {
            ZStack {
                Color.gray.opacity(0.25)
                Image(systemName: "globe").font(.system(size: 24)).foregroundStyle(.secondary)
            }
        } else if let url = kind.catalogIconURL {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                        .padding(6)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.white)
                } else {
                    ServiceIcon(name: kind.displayName, icon: nil)
                }
            }
        } else {
            ServiceIcon(name: kind.displayName, icon: nil)
        }
    }
}
