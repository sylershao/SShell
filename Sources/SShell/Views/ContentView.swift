import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: AppStore
    @State private var columnVisibility = NavigationSplitViewVisibility.all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 250, ideal: 270, max: 340)
        } detail: {
            HSplitView {
                WorkspaceView()
                    .frame(minWidth: 640)

                if store.isInspectorVisible {
                    InspectorView()
                        .frame(minWidth: 300, idealWidth: 320, maxWidth: 380)
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                ToolbarIconButton(title: "Quick Connect", systemImage: "bolt.horizontal") {
                    store.showQuickConnect()
                }

                ToolbarIconButton(title: "New Terminal", systemImage: "terminal") {
                    store.openTerminalForSelectedServer()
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
