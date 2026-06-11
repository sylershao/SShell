import SwiftUI

struct InspectorView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Inspector")
                .font(.headline)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)

            Divider()

            if let server = store.selectedServer {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        DetailSection(title: "Connection") {
                            InspectorField(label: "Host", value: server.host)
                            InspectorField(label: "User", value: server.username)
                            InspectorField(label: "Port", value: "\(server.port)")
                            InspectorField(label: "Auth", value: server.authMethod.rawValue)
                        }

                        DetailSection(title: "Tags") {
                            FlowTags(tags: server.tags)
                        }

                        DetailSection(title: "Quick Commands") {
                            ForEach(store.snippets) { snippet in
                                Button {
                                } label: {
                                    Label(snippet.title, systemImage: "chevron.right.square")
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        DetailSection(title: "Tunnels") {
                            InspectorField(label: "Local", value: "127.0.0.1:5432")
                            InspectorField(label: "Remote", value: "db.internal:5432")
                            InspectorField(label: "Status", value: "Stopped")
                        }
                    }
                    .padding(16)
                }
            } else {
                EmptyStateView(
                    title: "No Selection",
                    systemImage: "sidebar.trailing",
                    description: "Select a server to inspect its connection, metrics, and quick actions."
                )
            }
        }
        .background(.thinMaterial)
    }
}

private struct DetailSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            VStack(alignment: .leading, spacing: 8) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct InspectorField: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .leading)
            Text(value)
                .textSelection(.enabled)
                .lineLimit(1)
        }
        .font(.callout)
    }
}

private struct FlowTags: View {
    let tags: [String]

    var body: some View {
        HStack {
            ForEach(tags, id: \.self) { tag in
                Text(tag)
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }
}
