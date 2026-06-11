import SwiftUI

struct WorkspaceView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        Group {
            if let server = store.selectedServer {
                VStack(spacing: 0) {
                    WorkspaceHeaderView(server: server)
                    Divider()
                    TabStripView()
                    Divider()
                    WorkspaceBodyView(server: server)
                }
            } else {
                EmptyStateView(
                    title: "No Server Selected",
                    systemImage: "server.rack",
                    description: "Choose a server from the sidebar to start a session."
                )
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

private struct WorkspaceHeaderView: View {
    @EnvironmentObject private var store: AppStore
    let server: ServerProfile

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(server.name)
                        .font(.title3.weight(.semibold))
                    StatusBadge(server: server)
                }
                Text(server.connectionString)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if let latency = server.latencyMilliseconds {
                Label("\(latency) ms", systemImage: "speedometer")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            ToolbarPillButton(title: "Connect", systemImage: "play.fill", prominent: true) {}
            .disabled(server.status == .offline)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(.bar)
    }
}

private struct StatusBadge: View {
    let server: ServerProfile

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(server.status.color)
                .frame(width: 7, height: 7)
            Text(server.status.label)
        }
        .font(.caption.weight(.medium))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct TabStripView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(store.tabs) { tab in
                    Button {
                        store.selectedTabID = tab.id
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: tab.kind.systemImage)
                            Text(tab.title)
                                .lineLimit(1)
                            if tab.isPinned {
                                Image(systemName: "pin.fill")
                                    .font(.caption2)
                            }
                        }
                        .font(.callout)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            store.selectedTabID == tab.id ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(.clear),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(.bar)
    }
}

private struct WorkspaceBodyView: View {
    @EnvironmentObject private var store: AppStore
    let server: ServerProfile

    var body: some View {
        switch store.selectedTab?.kind ?? .terminal {
        case .terminal:
            TerminalPaneView(server: server)
        case .files:
            FileBrowserView(server: server)
        case .monitor:
            MonitorView(server: server)
        }
    }
}
