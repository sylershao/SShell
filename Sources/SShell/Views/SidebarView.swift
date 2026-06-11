import SwiftUI

struct SidebarView: View {
    @EnvironmentObject private var store: AppStore
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        VStack(spacing: 8) {
            SidebarSearchField(text: $store.searchText)
                .focused($isSearchFocused)
                .padding(.top, 8)
                .padding(.horizontal, 10)

            List(selection: Binding(
                get: { store.selectedSidebarItem },
                set: { store.selectSidebarItem($0) }
            )) {
                Section("Library") {
                    Label("Connections", systemImage: "server.rack")
                        .tag(SidebarItem.connections)
                    Label("Favorites", systemImage: "star")
                        .tag(SidebarItem.favorites)
                    Label("Recent", systemImage: "clock")
                        .tag(SidebarItem.recent)
                    Label("Tunnels", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                        .tag(SidebarItem.tunnels)
                    Label("Scripts", systemImage: "curlybraces.square")
                        .tag(SidebarItem.scripts)
                }

                Section("Groups") {
                    ForEach(store.groups, id: \.self) { group in
                        Label(group, systemImage: "folder")
                            .tag(SidebarItem.group(group))
                    }
                }

                Section("Servers") {
                    ForEach(store.filteredServers) { server in
                        ServerSidebarRow(server: server)
                            .tag(SidebarItem.server(server.id))
                            .contextMenu {
                                Button("Open Terminal") {
                                    store.selectSidebarItem(.server(server.id))
                                    store.openTerminalForSelectedServer()
                                }
                                Button("Open Files") {
                                    store.selectSidebarItem(.server(server.id))
                                    store.openFilesForSelectedServer()
                                }
                                Button("Copy SSH Command") {}
                                Divider()
                                Button("Edit Connection") {}
                            }
                    }
                }
            }
            .listStyle(.sidebar)
        }
        .padding(.leading, 12)
        .onChange(of: store.sidebarSearchRequestID) { _ in
            isSearchFocused = true
        }
    }
}

private struct SidebarSearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search", text: $text)
                .textFieldStyle(.plain)
                .lineLimit(1)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear search")
            }
        }
        .font(.callout)
        .padding(.horizontal, 9)
        .frame(height: ToolbarControlMetrics.height)
        .background(
            Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: ToolbarControlMetrics.cornerRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: ToolbarControlMetrics.cornerRadius, style: .continuous)
                .stroke(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.5)
        }
        .help("Search servers, hosts, and tags")
    }
}

private struct ServerSidebarRow: View {
    let server: ServerProfile

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(server.status.color)
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 2) {
                Text(server.name)
                    .lineLimit(1)
                Text(server.connectionString)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }
}
