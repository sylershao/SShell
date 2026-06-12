import SwiftUI

struct SidebarView: View {
    @EnvironmentObject private var store: AppStore
    @FocusState private var isSearchFocused: Bool
    @State private var expandedGroups: Set<String> = []
    @State private var isFavoritesExpanded = true
    @State private var isRecentExpanded = true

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
                    DisclosureGroup(isExpanded: $isFavoritesExpanded) {
                        let favorites = store.filteredServers.filter(\.isFavorite)
                        if favorites.isEmpty {
                            Text("No favorites")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(favorites) { server in
                                ServerSidebarRow(server: server)
                                    .tag(SidebarItem.server(server.id))
                                    .contextMenu {
                                        ServerContextMenu(server: server)
                                    }
                            }
                        }
                    } label: {
                        Label("Favorites", systemImage: "heart")
                    }
                    DisclosureGroup(isExpanded: $isRecentExpanded) {
                        let recents = store.servers
                            .filter { $0.lastSelectedAt != nil || $0.lastConnectedAt != nil }
                            .sorted {
                                ($0.lastSelectedAt ?? $0.lastConnectedAt ?? .distantPast) >
                                    ($1.lastSelectedAt ?? $1.lastConnectedAt ?? .distantPast)
                            }
                        if recents.isEmpty {
                            Text("No recent servers")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(recents) { server in
                                ServerSidebarRow(server: server)
                                    .tag(SidebarItem.server(server.id))
                                    .contextMenu {
                                        ServerContextMenu(server: server)
                                    }
                            }
                        }
                    } label: {
                        Label("Recent", systemImage: "clock")
                    }
                    Label("Tunnels", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                        .tag(SidebarItem.tunnels)
                    Label("Scripts", systemImage: "curlybraces.square")
                        .tag(SidebarItem.scripts)
                }

                Section("Groups") {
                    ForEach(store.groups, id: \.self) { group in
                        DisclosureGroup(
                            isExpanded: Binding(
                                get: { expandedGroups.contains(group) },
                                set: { isExpanded in
                                    if isExpanded {
                                        expandedGroups.insert(group)
                                    } else {
                                        expandedGroups.remove(group)
                                    }
                                }
                            )
                        ) {
                            ForEach(store.filteredServers.filter { $0.group == group }) { server in
                                ServerSidebarRow(server: server)
                                    .tag(SidebarItem.server(server.id))
                                    .contextMenu {
                                        ServerContextMenu(server: server)
                                    }
                            }
                        } label: {
                            Label(group, systemImage: "folder")
                        }
                    }
                    .onMove { source, destination in
                        store.moveGroups(from: source, to: destination)
                    }
                }

                Section(store.serverSectionTitle) {
                    if let placeholder = store.serverSectionPlaceholder {
                        Text(placeholder)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.filteredServers) { server in
                            ServerSidebarRow(server: server)
                                .tag(SidebarItem.server(server.id))
                                .contextMenu {
                                    ServerContextMenu(server: server)
                                }
                        }
                        .onMove { source, destination in
                            store.moveServers(from: source, to: destination)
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

private struct ServerContextMenu: View {
    @EnvironmentObject private var store: AppStore
    let server: ServerProfile

    var body: some View {
        Button("Open Terminal") {
            store.selectSidebarItem(.server(server.id))
            store.openConnectedTerminalForSelectedServer()
        }
        Button("Connect Server") {
            store.selectSidebarItem(.server(server.id))
            store.connect(to: server.id)
        }
        Button("Open Files") {
            store.selectSidebarItem(.server(server.id))
            store.openFilesForSelectedServer()
        }
        Button("Copy SSH Command") {
            store.copySSHCommand(for: server.id)
        }
        Button(server.isFavorite ? "Remove Favorite" : "Add Favorite") {
            store.toggleFavorite(server.id)
        }
        Divider()
        Button("Edit Connection") {
            store.editServer(server.id)
        }
        Button(role: .destructive) {
            store.deleteServer(server.id)
        } label: {
            Text("Delete Connection")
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
                HStack(spacing: 4) {
                    Text(server.name)
                        .fontWeight(.regular)
                        .lineLimit(1)
                    if server.isFavorite {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(Color.red)
                            .accessibilityLabel("Favorite")
                    }
                }
                Text(server.connectionString)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }
}
