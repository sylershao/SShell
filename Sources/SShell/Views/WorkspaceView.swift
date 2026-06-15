import AppKit
import SwiftUI

private enum WorkspacePaneMetrics {
    static let minWidth: CGFloat = 380
    static let minHeight: CGFloat = 240
    static let tabStripHeight: CGFloat = 32
    static let tabActionGroupWidth: CGFloat = 204
    static let tabOverflowPadding: CGFloat = 10
}

struct WorkspaceView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        Group {
            if let server = store.selectedServer {
                VStack(spacing: 0) {
                    WorkspaceHeaderView(server: server)
                    Divider()
                    WorkspaceSplitNodeView(node: store.workspaceRoot)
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
        let canDisconnect = store.isServerDisconnectable(server.id)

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

            ToolbarPillButton(
                title: canDisconnect ? "Disconnect" : "Connect",
                systemImage: canDisconnect ? "stop.fill" : "play.fill",
                prominent: true
            ) {
                store.connectSelectedServer()
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(.bar)
    }
}

private struct StatusBadge: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openWindow) private var openWindow
    let server: ServerProfile

    var body: some View {
        Button {
            store.focusDebugConsole(for: server.id)
            openWindow(id: "debug-console")
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(server.status.color)
                    .frame(width: 7, height: 7)
                Text(server.status.label)
            }
        }
        .buttonStyle(.plain)
        .font(.caption.weight(.medium))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .help("Open Debug Console")
    }
}

private struct WorkspaceSplitNodeView: View {
    let node: WorkspaceSplitNode

    var body: some View {
        switch node {
        case .pane(let pane):
            WorkspacePaneView(pane: pane)
                .frame(minWidth: WorkspacePaneMetrics.minWidth, minHeight: WorkspacePaneMetrics.minHeight)
        case .split(let group):
            if group.axis == .horizontal {
                HSplitView {
                    ForEach(group.children) { child in
                        WorkspaceSplitNodeView(node: child)
                            .frame(minWidth: WorkspacePaneMetrics.minWidth, minHeight: WorkspacePaneMetrics.minHeight)
                    }
                }
            } else {
                VSplitView {
                    ForEach(group.children) { child in
                        WorkspaceSplitNodeView(node: child)
                            .frame(minWidth: WorkspacePaneMetrics.minWidth, minHeight: WorkspacePaneMetrics.minHeight)
                    }
                }
            }
        }
    }
}

private struct WorkspacePaneView: View {
    @EnvironmentObject private var store: AppStore
    let pane: WorkspacePane

    var body: some View {
        let paneTabs = store.tabs(in: pane.id)
        let selectedTab = store.selectedTab(in: pane.id)

        VStack(spacing: 0) {
            PaneTabStripView(pane: pane, tabs: paneTabs, selectedTab: selectedTab)
            WorkspacePaneBody(pane: pane, selectedTab: selectedTab)
        }
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .background(
            store.reducedGlass ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor)) : AnyShapeStyle(.regularMaterial),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay {
            if store.activePaneID == pane.id {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Color.accentColor.opacity(0.55), lineWidth: 1)
            }
        }
        .padding(2)
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded {
            store.activatePane(pane.id)
        }, including: .all)
    }
}

private struct PaneTabStripView: View {
    @EnvironmentObject private var store: AppStore
    let pane: WorkspacePane
    let tabs: [WorkspaceTab]
    let selectedTab: WorkspaceTab?

    var body: some View {
        GeometryReader { proxy in
            let useCompactTabs = shouldUseCompactTabs(availableWidth: proxy.size.width)

            HStack(spacing: 8) {
                if useCompactTabs {
                    CompactTagSelector(pane: pane, tabs: tabs, selectedTab: selectedTab)
                        .frame(minWidth: 96, maxWidth: .infinity, alignment: .leading)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(tabs) { tab in
                                PaneTagPill(pane: pane, tab: tab, isSelected: selectedTab?.id == tab.id)
                            }
                        }
                    }
                    .frame(minWidth: 120, maxWidth: .infinity)
                }

                HStack(spacing: 5) {
                    PaneIconButton(title: "New Terminal", systemImage: "terminal") {
                        store.activatePane(pane.id)
                        store.openConnectedTerminalForSelectedServer()
                    }
                    PaneIconButton(title: "New Files Tag", systemImage: "folder") {
                        store.activatePane(pane.id)
                        store.openFilesForSelectedServer()
                    }
                    Divider()
                        .frame(height: 18)
                    PaneIconButton(title: "Split Left Right", systemImage: "square.split.2x1") {
                        store.splitPane(pane.id, axis: .horizontal)
                    }
                    PaneIconButton(title: "Split Top Bottom", systemImage: "square.split.1x2") {
                        store.splitPane(pane.id, axis: .vertical)
                    }
                    PaneIconButton(title: "Close Pane", systemImage: "xmark.square") {
                        store.closePane(pane.id)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .frame(height: WorkspacePaneMetrics.tabStripHeight)
        }
        .frame(height: WorkspacePaneMetrics.tabStripHeight)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
            .background(store.reducedGlass ? AnyShapeStyle(Color(nsColor: .controlBackgroundColor)) : AnyShapeStyle(.bar))
    }

    private func shouldUseCompactTabs(availableWidth: CGFloat) -> Bool {
        guard tabs.count > 1 else { return false }

        let availableTagWidth = max(
            0,
            availableWidth - WorkspacePaneMetrics.tabActionGroupWidth - WorkspacePaneMetrics.tabOverflowPadding
        )
        let requiredTagWidth = tabs.reduce(CGFloat.zero) { partial, tab in
            partial + estimatedTagWidth(for: tab)
        } + CGFloat(max(tabs.count - 1, 0)) * 6

        return requiredTagWidth > availableTagWidth
    }

    private func estimatedTagWidth(for tab: WorkspaceTab) -> CGFloat {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let titleWidth = (tab.title as NSString).size(withAttributes: [.font: font]).width
        return min(max(titleWidth + 58, 82), 220)
    }
}

private struct PaneTagPill: View {
    @EnvironmentObject private var store: AppStore
    let pane: WorkspacePane
    let tab: WorkspaceTab
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 4) {
            Button {
                store.selectTab(tab.id, in: pane.id)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: tab.kind.systemImage)
                    Text(tab.title)
                        .lineLimit(1)
                }
            }
            .buttonStyle(.plain)

            Button {
                store.closeTab(tab.id, in: pane.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Close Tag")
        }
        .font(.callout)
        .padding(.leading, 10)
        .padding(.trailing, 7)
        .frame(height: 26)
        .background(
            isSelected ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(.clear),
            in: RoundedRectangle(cornerRadius: ToolbarControlMetrics.cornerRadius, style: .continuous)
        )
        .contextMenu {
            Button("Rename Tag") {
                store.beginRenamingTab(tab.id)
            }
            Button("Close Tag") {
                store.closeTab(tab.id, in: pane.id)
            }
        }
    }
}

private struct CompactTagSelector: View {
    @EnvironmentObject private var store: AppStore
    @State private var isPresented = false
    let pane: WorkspacePane
    let tabs: [WorkspaceTab]
    let selectedTab: WorkspaceTab?

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: selectedTab?.kind.systemImage ?? "rectangle.stack")
                Text(selectedTab?.title ?? "No Tag")
                    .lineLimit(1)
                    .truncationMode(.middle)
                if tabs.count > 1 {
                    Text("+\(tabs.count - 1)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: ToolbarControlMetrics.cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: ToolbarControlMetrics.cornerRadius, style: .continuous)
                    .stroke(Color(nsColor: .separatorColor).opacity(0.35), lineWidth: 0.5)
            }
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            CompactTagPopover(
                pane: pane,
                tabs: tabs,
                selectedTab: selectedTab,
                isPresented: $isPresented
            )
            .environmentObject(store)
        }
        .fixedSize(horizontal: false, vertical: true)
        .help("Select Tag")
    }
}

private struct CompactTagPopover: View {
    @EnvironmentObject private var store: AppStore
    let pane: WorkspacePane
    let tabs: [WorkspaceTab]
    let selectedTab: WorkspaceTab?
    @Binding var isPresented: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tags")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            VStack(spacing: 2) {
                ForEach(tabs) { tab in
                    Button {
                        store.selectTab(tab.id, in: pane.id)
                        isPresented = false
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: tab.kind.systemImage)
                                .foregroundStyle(.secondary)
                            Text(tab.title)
                                .lineLimit(1)
                            Spacer()
                            if selectedTab?.id == tab.id {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 30)
                        .background(
                            selectedTab?.id == tab.id ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(.clear),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            if let selectedTab {
                Divider()
                HStack(spacing: 8) {
                    Button {
                        store.beginRenamingTab(selectedTab.id)
                        isPresented = false
                    } label: {
                        Label("Rename", systemImage: "pencil")
                    }
                    Button {
                        store.closeTab(selectedTab.id, in: pane.id)
                        isPresented = false
                    } label: {
                        Label("Close", systemImage: "xmark")
                    }
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(12)
        .frame(width: 260)
        .background(.regularMaterial)
    }
}

private struct WorkspacePaneBody: View {
    @EnvironmentObject private var store: AppStore
    let pane: WorkspacePane
    let selectedTab: WorkspaceTab?

    var body: some View {
        if let selectedTab, let server = store.server(for: selectedTab.serverID) {
            switch selectedTab.kind {
            case .terminal:
                TerminalPaneView(server: server, tab: selectedTab, paneID: pane.id)
            case .files:
                FileBrowserView(server: server, tabID: selectedTab.id)
            case .monitor:
                MonitorView(server: server)
            }
        } else {
            EmptyStateView(
                title: "Empty Pane",
                systemImage: "rectangle.split.2x1",
                description: "Add a terminal or files tag to this pane."
            )
        }
    }
}

private struct PaneIconButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.callout)
                .frame(width: ToolbarControlMetrics.iconWidth, height: ToolbarControlMetrics.height)
                .background(
                    Color(nsColor: .controlBackgroundColor),
                    in: RoundedRectangle(cornerRadius: ToolbarControlMetrics.cornerRadius, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: ToolbarControlMetrics.cornerRadius, style: .continuous)
                        .stroke(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.5)
                }
        }
        .buttonStyle(.plain)
        .help(title)
    }
}
