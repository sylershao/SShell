import AppKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage("SShell.startupConfirmationAccepted") private var startupConfirmationAccepted = false
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    @State private var isStartupConfirmationPresented = false

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView()
                .frame(minWidth: 270)
                .navigationSplitViewColumnWidth(min: 270, ideal: 285, max: 360)
        } detail: {
            HSplitView {
                WorkspaceView()
                    .frame(minWidth: 760)

                if store.isInspectorVisible {
                    InspectorView()
                        .frame(minWidth: 320, idealWidth: 330, maxWidth: 390)
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                ToolbarIconButton(title: "Quick Connect", systemImage: "bolt.horizontal") {
                    store.showQuickConnect()
                }

                ToolbarIconButton(title: "New Terminal", systemImage: "terminal") {
                    store.openConnectedTerminalForSelectedServer()
                }

                ToolbarIconButton(title: "Files", systemImage: "folder") {
                    store.openFilesForSelectedServer()
                }

                ToolbarIconButton(title: "Monitor", systemImage: "waveform.path.ecg") {
                    store.openMonitorForSelectedServer()
                }

                ToolbarIconButton(title: "Search", systemImage: "magnifyingglass") {
                    columnVisibility = .all
                    store.requestSidebarSearch()
                }
            }

            ToolbarItem(placement: .primaryAction) {
                ToolbarIconButton(
                    title: store.isInspectorVisible ? "Hide Inspector" : "Show Inspector",
                    systemImage: "sidebar.trailing"
                ) {
                    store.isInspectorVisible.toggle()
                }
            }
        }
        .sheet(item: $store.connectionEditorMode) { mode in
            ConnectionEditorView(mode: mode, draft: store.draft(for: mode)) { draft in
                store.saveConnection(draft, mode: mode)
            }
        }
        .sheet(item: $store.tabRenameDraft) { draft in
            TabRenameView(
                draft: draft,
                onCancel: {
                    store.cancelTabRename()
                },
                onSave: { title in
                    store.commitTabRename(draft.id, title: title)
                }
            )
        }
        .sheet(isPresented: $store.isCommandPalettePresented) {
            CommandPaletteView()
                .environmentObject(store)
        }
        .alert("启动确认", isPresented: $isStartupConfirmationPresented) {
            Button("否", role: .destructive) {
                NSApplication.shared.terminate(nil)
            }
            Button("是") {
                startupConfirmationAccepted = true
            }
        } message: {
            Text("王理是大聪明吗？")
        }
        .onAppear {
            if !startupConfirmationAccepted {
                isStartupConfirmationPresented = true
            }
        }
    }
}

private struct ToolbarIconButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
        }
        .labelStyle(.iconOnly)
        .help(title)
    }
}

private struct TabRenameView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    let draft: TabRenameDraft
    let onCancel: () -> Void
    let onSave: (String) -> Void

    init(draft: TabRenameDraft, onCancel: @escaping () -> Void, onSave: @escaping (String) -> Void) {
        self.draft = draft
        self.onCancel = onCancel
        self.onSave = onSave
        _title = State(initialValue: draft.title)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Rename Tag")
                .font(.headline)

            TextField("Tag name", text: $title)
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)

            HStack {
                Spacer()
                Button("Cancel") {
                    onCancel()
                    dismiss()
                }
                Button("Rename") {
                    save()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 340)
    }

    private func save() {
        onSave(title)
        dismiss()
    }
}

private struct CommandPaletteView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isSearchFocused: Bool
    @State private var query = ""

    private var actions: [CommandPaletteAction] {
        var actions = [
            CommandPaletteAction(title: "Quick Connect", subtitle: "Create or edit a server connection", systemImage: "bolt.horizontal") {
                store.showQuickConnect()
            },
            CommandPaletteAction(title: "New Terminal", subtitle: "Open a connected terminal tag", systemImage: "terminal") {
                store.openConnectedTerminalForSelectedServer()
            },
            CommandPaletteAction(title: "Open Files", subtitle: "Open a remote files tag for the selected server", systemImage: "folder") {
                store.openFilesForSelectedServer()
            },
            CommandPaletteAction(title: "Show Monitor", subtitle: "Open the monitor inspector for the selected server", systemImage: "waveform.path.ecg") {
                store.openMonitorForSelectedServer()
            },
            CommandPaletteAction(title: "Search Sidebar", subtitle: "Focus server search", systemImage: "magnifyingglass") {
                store.requestSidebarSearch()
            },
            CommandPaletteAction(title: "Save Workspace Layout", subtitle: "Save the current pane and tag layout", systemImage: "square.and.arrow.down") {
                store.saveCurrentLayout()
            },
            CommandPaletteAction(title: store.isInspectorVisible ? "Hide Inspector" : "Show Inspector", subtitle: "Toggle the right inspector sidebar", systemImage: "sidebar.trailing") {
                store.isInspectorVisible.toggle()
            }
        ]

        for snippet in store.snippets {
            actions.append(CommandPaletteAction(
                title: snippet.title,
                subtitle: snippet.command,
                systemImage: "chevron.right.square"
            ) {
                store.runQuickCommand(snippet)
            })
        }

        return actions
    }

    private var filteredActions: [CommandPaletteAction] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { return actions }
        return actions.filter { action in
            action.title.localizedCaseInsensitiveContains(trimmedQuery) ||
                action.subtitle.localizedCaseInsensitiveContains(trimmedQuery)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search commands", text: $query)
                    .textFieldStyle(.plain)
                    .focused($isSearchFocused)
            }
            .font(.title3)
            .padding(14)

            Divider()

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(filteredActions) { action in
                        Button {
                            dismiss()
                            DispatchQueue.main.async {
                                action.run()
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: action.systemImage)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(action.title)
                                        .foregroundStyle(.primary)
                                    Text(action.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "return")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    if filteredActions.isEmpty {
                        Text("No matching commands")
                            .foregroundStyle(.secondary)
                            .padding(20)
                    }
                }
                .padding(8)
            }
            .frame(height: 320)
        }
        .frame(width: 520)
        .onAppear {
            isSearchFocused = true
        }
    }
}

private struct CommandPaletteAction: Identifiable {
    let id = UUID()
    let title: String
    let subtitle: String
    let systemImage: String
    let run: () -> Void
}
