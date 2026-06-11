import Foundation

final class AppStore: ObservableObject {
    @Published var servers: [ServerProfile]
    @Published var selectedSidebarItem: SidebarItem
    @Published var selectedServerID: ServerProfile.ID?
    @Published var tabs: [WorkspaceTab]
    @Published var selectedTabID: WorkspaceTab.ID?
    @Published var isInspectorVisible = true
    @Published var searchText = ""
    @Published var sidebarSearchRequestID = UUID()
    @Published var terminalFontSize = 13.0
    @Published var reducedGlass = false
    @Published var lastCommandMessage: String?

    let snippets: [CommandSnippet] = [
        CommandSnippet(id: UUID(), title: "Disk usage", command: "df -h", tags: ["system"]),
        CommandSnippet(id: UUID(), title: "Top processes", command: "ps aux | sort -nrk 3 | head", tags: ["system"]),
        CommandSnippet(id: UUID(), title: "Tail app log", command: "tail -f /var/log/app.log", tags: ["logs"])
    ]

    init() {
        let production = ServerProfile(
            id: UUID(),
            name: "prod-api-01",
            host: "10.20.1.14",
            port: 22,
            username: "deploy",
            group: "Production",
            tags: ["api", "critical"],
            authMethod: .agent,
            status: .online,
            latencyMilliseconds: 42,
            lastConnectedAt: Date(timeIntervalSinceNow: -900)
        )

        let research = ServerProfile(
            id: UUID(),
            name: "gpu-research-a100",
            host: "192.168.31.88",
            port: 2202,
            username: "research",
            group: "Research",
            tags: ["gpu", "cuda"],
            authMethod: .sshKey,
            status: .warning,
            latencyMilliseconds: 86,
            lastConnectedAt: Date(timeIntervalSinceNow: -3600)
        )

        let staging = ServerProfile(
            id: UUID(),
            name: "staging-web-02",
            host: "172.16.12.21",
            port: 22,
            username: "ubuntu",
            group: "Staging",
            tags: ["web"],
            authMethod: .password,
            status: .offline,
            latencyMilliseconds: nil,
            lastConnectedAt: Date(timeIntervalSinceNow: -86400)
        )

        servers = [production, research, staging]
        selectedServerID = production.id
        selectedSidebarItem = .server(production.id)
        let firstTab = WorkspaceTab(id: UUID(), title: production.name, serverID: production.id, kind: .terminal, isPinned: true)
        tabs = [
            firstTab,
            WorkspaceTab(id: UUID(), title: "Files", serverID: production.id, kind: .files, isPinned: false),
            WorkspaceTab(id: UUID(), title: "Monitor", serverID: production.id, kind: .monitor, isPinned: false)
        ]
        selectedTabID = firstTab.id
    }

    var filteredServers: [ServerProfile] {
        guard !searchText.isEmpty else { return servers }
        return servers.filter { server in
            server.name.localizedCaseInsensitiveContains(searchText) ||
                server.host.localizedCaseInsensitiveContains(searchText) ||
                server.group.localizedCaseInsensitiveContains(searchText) ||
                server.tags.contains { $0.localizedCaseInsensitiveContains(searchText) }
        }
    }

    var groups: [String] {
        Array(Set(servers.map(\.group))).sorted()
    }

    var selectedServer: ServerProfile? {
        guard let selectedServerID else { return servers.first }
        return servers.first { $0.id == selectedServerID }
    }

    var selectedTab: WorkspaceTab? {
        guard let selectedTabID else { return tabs.first }
        return tabs.first { $0.id == selectedTabID }
    }

    func selectSidebarItem(_ item: SidebarItem) {
        selectedSidebarItem = item
        if case .server(let id) = item {
            selectedServerID = id
            ensureTerminalTab(for: id)
        }
    }

    func showQuickConnect() {
        lastCommandMessage = "Quick Connect is reserved for the next implementation step."
    }

    func showCommandPalette() {
        lastCommandMessage = "Command Palette is reserved for the next implementation step."
    }

    func requestSidebarSearch() {
        sidebarSearchRequestID = UUID()
    }

    func openTerminalForSelectedServer() {
        guard let serverID = selectedServer?.id else { return }
        ensureTab(for: serverID, kind: .terminal)
    }

    func openFilesForSelectedServer() {
        guard let serverID = selectedServer?.id else { return }
        ensureTab(for: serverID, kind: .files)
    }

    func openMonitorForSelectedServer() {
        guard let serverID = selectedServer?.id else { return }
        ensureTab(for: serverID, kind: .monitor)
    }

    func metrics(for server: ServerProfile) -> ServerMetricSnapshot {
        switch server.status {
        case .online:
            return ServerMetricSnapshot(
                cpuModel: "Apple M3 Max 16-core",
                cpu: 0.36,
                memoryModel: "64 GB unified memory",
                memory: 0.58,
                diskModel: "Apple NVMe SSD 2 TB",
                disk: 0.71,
                networkModel: "10 GbE / en0",
                inboundKBps: 128.4,
                outboundKBps: 42.7,
                gpus: [
                    GPUMetricSnapshot(id: 0, model: "Apple M3 Max GPU", load: 0.32, memoryUsedGB: 18.6, memoryTotalGB: 48)
                ]
            )
        case .warning:
            return ServerMetricSnapshot(
                cpuModel: "AMD EPYC 7763 64-core",
                cpu: 0.84,
                memoryModel: "512 GB DDR4 ECC",
                memory: 0.77,
                diskModel: "NVMe RAID 7.6 TB",
                disk: 0.62,
                networkModel: "Mellanox ConnectX-6 100 GbE",
                inboundKBps: 402.9,
                outboundKBps: 96.1,
                gpus: [
                    GPUMetricSnapshot(id: 0, model: "NVIDIA A100 80GB PCIe", load: 0.92, memoryUsedGB: 71.4, memoryTotalGB: 80),
                    GPUMetricSnapshot(id: 1, model: "NVIDIA A100 80GB PCIe", load: 0.48, memoryUsedGB: 36.9, memoryTotalGB: 80)
                ]
            )
        case .offline:
            return ServerMetricSnapshot(
                cpuModel: "Unknown CPU",
                cpu: 0,
                memoryModel: "Unknown memory",
                memory: 0,
                diskModel: "Unknown disk",
                disk: 0,
                networkModel: "Unknown adapter",
                inboundKBps: 0,
                outboundKBps: 0,
                gpus: []
            )
        }
    }

    private func ensureTerminalTab(for serverID: ServerProfile.ID) {
        ensureTab(for: serverID, kind: .terminal)
    }

    private func ensureTab(for serverID: ServerProfile.ID, kind: WorkspaceTabKind) {
        if let existing = tabs.first(where: { $0.serverID == serverID && $0.kind == kind }) {
            selectedTabID = existing.id
            return
        }

        guard let server = servers.first(where: { $0.id == serverID }) else { return }
        let title = kind == .terminal ? server.name : kind.rawValue
        let tab = WorkspaceTab(id: UUID(), title: title, serverID: serverID, kind: kind, isPinned: false)
        tabs.append(tab)
        selectedTabID = tab.id
    }
}
