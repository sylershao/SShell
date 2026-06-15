import AppKit
import Foundation

private struct RemoteDirectoryCacheKey: Hashable {
    let serverID: ServerProfile.ID
    let path: String
}

private struct RemoteDirectoryCacheEntry {
    var items: [RemoteFileItem]
    var error: String?
    var refreshedAt: Date
}

private struct FileBrowserContext {
    let tab: WorkspaceTab
    let server: ServerProfile
    let path: String
    let existingNames: Set<String>
}

private final class FileTransferProcessHandle: @unchecked Sendable {
    let process: Process

    init(process: Process) {
        self.process = process
    }
}

final class AppStore: ObservableObject {
    private let connectionRepository = ConnectionRepository()
    private let sshClient = SystemSSHClient()
    private let scpTransferClient = SystemSCPTransferClient()
    private let passwordStore = KeychainPasswordStore()
    private static let savedLayoutsKey = "SShell.savedWorkspaceLayouts"
    private static let commandSnippetsKey = "SShell.commandSnippets"
    private static let monitorRefreshIntervalKey = "SShell.monitorRefreshIntervalSeconds"
    private static let fileBrowserRefreshIntervalKey = "SShell.fileBrowserRefreshIntervalSeconds"
    private static let terminalFontSizeKey = "SShell.terminalFontSize"
    private static let reducedGlassKey = "SShell.reducedGlass"
    private static let showQuickCommandsKey = "SShell.showQuickCommands"
    private static let quickCommandRowsKey = "SShell.quickCommandRows"
    private static let showConnectionFooterKey = "SShell.showConnectionFooter"
    private static let preferSSHAgentKey = "SShell.preferSSHAgent"
    private static let confirmBeforeSavingPasswordsKey = "SShell.confirmBeforeSavingPasswords"
    private static let groupOrderKey = "SShell.groupOrder"
    private static let monitorSectionOrderKey = "SShell.monitorSectionOrder"
    private static let idleDisconnectSecondsKey = "SShell.idleDisconnectSeconds"
    private static let fileServiceMaxPreparationRetries = 6
    private static let fileBrowserTransientMaxRetries = 3
    private static let fileBrowserHistoryLimit = 80
    static let fileBrowserRefreshIntervalOptions: [Double] = [1, 3, 5, 10, 30, 60]
    static let quickCommandRowOptions = Array(1...6)
    private var terminalSessions: [WorkspaceTab.ID: PTYSSHSession] = [:]
    private var authenticatedTerminalTabs: Set<WorkspaceTab.ID> = []
    private var terminalInputBuffers: [WorkspaceTab.ID: String] = [:]
    private var terminalInputCursorOffsets: [WorkspaceTab.ID: Int] = [:]
    private var pendingTerminalCommandsAfterConnect: [WorkspaceTab.ID: [String]] = [:]
    private var hiddenTerminalEchoes: [WorkspaceTab.ID: [String]] = [:]
    private var hiddenTerminalEchoBuffers: [WorkspaceTab.ID: String] = [:]
    @Published private(set) var serverConnectionRequests: Set<ServerProfile.ID> = []
    private var refreshTimer: Timer?
    private var metricRefreshInFlight: Set<ServerProfile.ID> = []
    private var lastMetricRefreshAt = Date.distantPast
    private var remoteDirectoryCache: [RemoteDirectoryCacheKey: RemoteDirectoryCacheEntry] = [:]
    private var remoteDirectoryRefreshInFlight: Set<RemoteDirectoryCacheKey> = []
    private var remoteDirectoryPreparationRetries: [RemoteDirectoryCacheKey: Int] = [:]
    private var remoteDirectoryTransientRetries: [RemoteDirectoryCacheKey: Int] = [:]
    private var fileServiceReadyServers: Set<ServerProfile.ID> = []
    private var fileTransferProcesses: [FileTransferProgress.ID: FileTransferProcessHandle] = [:]
    private var fileTransferServers: [FileTransferProgress.ID: ServerProfile.ID] = [:]
    private var serverLastSuccessfulProbe: [ServerProfile.ID: Date] = [:]
    private var cachedPasswords: [ServerProfile.ID: String] = [:]
    private var passwordCacheMisses: Set<ServerProfile.ID> = []
    @Published private(set) var hostKeyRepairServerIDs: Set<ServerProfile.ID> = []
    @Published private(set) var hostKeyRepairInFlight: Set<ServerProfile.ID> = []
    @Published private(set) var authenticationRepairServerIDs: Set<ServerProfile.ID> = []

    @Published var servers: [ServerProfile] {
        didSet {
            connectionRepository.save(servers)
        }
    }
    @Published var selectedSidebarItem: SidebarItem
    @Published var selectedServerID: ServerProfile.ID?
    @Published var tabs: [WorkspaceTab]
    @Published var selectedTabID: WorkspaceTab.ID?
    @Published var workspaceRoot: WorkspaceSplitNode
    @Published var activePaneID: WorkspacePane.ID
    @Published var isInspectorVisible = true
    @Published var inspectorMode: InspectorMode = .monitor
    @Published var tabRenameDraft: TabRenameDraft?
    @Published var connectionEditorMode: ConnectionEditorMode?
    @Published var searchText = ""
    @Published var sidebarSearchRequestID = UUID()
    @Published var terminalFontSize = 13.0 {
        didSet {
            let clampedValue = min(max(terminalFontSize.rounded(), 11), 18)
            if clampedValue != terminalFontSize {
                terminalFontSize = clampedValue
                return
            }
            UserDefaults.standard.set(terminalFontSize, forKey: Self.terminalFontSizeKey)
        }
    }
    @Published var reducedGlass = false {
        didSet {
            UserDefaults.standard.set(reducedGlass, forKey: Self.reducedGlassKey)
        }
    }
    @Published var lastCommandMessage: String?
    @Published var terminalLogs: [WorkspaceTab.ID: [String]] = [:]
    @Published var terminalRawOutputs: [WorkspaceTab.ID: String] = [:]
    @Published var terminalOutputData: [WorkspaceTab.ID: Data] = [:]
    @Published var terminalWorkingDirectories: [WorkspaceTab.ID: String] = [:]
    @Published var fileBrowserPaths: [WorkspaceTab.ID: String] = [:]
    @Published private var fileBrowserBackHistory: [WorkspaceTab.ID: [String]] = [:]
    @Published private var fileBrowserForwardHistory: [WorkspaceTab.ID: [String]] = [:]
    @Published var remoteFileItems: [WorkspaceTab.ID: [RemoteFileItem]] = [:]
    @Published var fileBrowserErrors: [WorkspaceTab.ID: String] = [:]
    @Published var fileBrowserSelectionRequests: [WorkspaceTab.ID: RemoteFileItem.ID] = [:]
    @Published var showQuickCommands = true {
        didSet {
            UserDefaults.standard.set(showQuickCommands, forKey: Self.showQuickCommandsKey)
        }
    }
    @Published var quickCommandRows = 3 {
        didSet {
            let clampedValue = min(max(quickCommandRows, 1), 6)
            if clampedValue != quickCommandRows {
                quickCommandRows = clampedValue
                return
            }
            UserDefaults.standard.set(quickCommandRows, forKey: Self.quickCommandRowsKey)
        }
    }
    @Published var showConnectionFooter = true {
        didSet {
            UserDefaults.standard.set(showConnectionFooter, forKey: Self.showConnectionFooterKey)
        }
    }
    @Published var preferSSHAgent = true {
        didSet {
            UserDefaults.standard.set(preferSSHAgent, forKey: Self.preferSSHAgentKey)
        }
    }
    @Published var confirmBeforeSavingPasswords = true {
        didSet {
            UserDefaults.standard.set(confirmBeforeSavingPasswords, forKey: Self.confirmBeforeSavingPasswordsKey)
        }
    }
    @Published var metricRefreshTick = Date()
    @Published var monitorRefreshIntervalSeconds: Double {
        didSet {
            let clampedValue = min(max(monitorRefreshIntervalSeconds.rounded(), 1), 60)
            if clampedValue != monitorRefreshIntervalSeconds {
                monitorRefreshIntervalSeconds = clampedValue
                return
            }
            UserDefaults.standard.set(monitorRefreshIntervalSeconds, forKey: Self.monitorRefreshIntervalKey)
            startRefreshTimer()
        }
    }
    @Published var fileBrowserRefreshIntervalSeconds: Double {
        didSet {
            let normalizedValue = Self.normalizedFileBrowserRefreshInterval(fileBrowserRefreshIntervalSeconds)
            if normalizedValue != fileBrowserRefreshIntervalSeconds {
                fileBrowserRefreshIntervalSeconds = normalizedValue
                return
            }
            UserDefaults.standard.set(fileBrowserRefreshIntervalSeconds, forKey: Self.fileBrowserRefreshIntervalKey)
            startRefreshTimer()
        }
    }
    @Published var metricSnapshots: [ServerProfile.ID: ServerMetricSnapshot] = [:]
    @Published var metricErrors: [ServerProfile.ID: String] = [:]
    @Published var debugConsoleServerID: ServerProfile.ID?
    @Published var groupOrder: [String] {
        didSet {
            Self.saveGroupOrder(groupOrder)
        }
    }
    @Published var monitorSectionOrder: [MonitorSectionKind] {
        didSet {
            Self.saveMonitorSectionOrder(monitorSectionOrder)
        }
    }
    @Published var idleDisconnectSeconds: Double {
        didSet {
            UserDefaults.standard.set(idleDisconnectSeconds, forKey: Self.idleDisconnectSecondsKey)
        }
    }
    @Published var fileTransfers: [FileTransferProgress] = []
    @Published var savedLayouts: [SavedWorkspaceLayout] {
        didSet {
            Self.saveLayouts(savedLayouts)
        }
    }
    @Published var debugLogEntries: [DebugLogEntry] = [
        DebugLogEntry(level: .info, category: "App", message: "SShell started.")
    ]
    @Published var selectedSettingsTab: SettingsTab = .appearance
    @Published var isCommandPalettePresented = false

    @Published var snippets: [CommandSnippet] {
        didSet {
            Self.saveSnippets(snippets)
        }
    }

    init() {
        savedLayouts = Self.loadLayouts()
        snippets = Self.loadSnippets()
        groupOrder = Self.loadGroupOrder()
        monitorSectionOrder = Self.loadMonitorSectionOrder()
        let storedTerminalFontSize = UserDefaults.standard.double(forKey: Self.terminalFontSizeKey)
        terminalFontSize = storedTerminalFontSize > 0 ? min(max(storedTerminalFontSize.rounded(), 11), 18) : 13
        let storedRefreshInterval = UserDefaults.standard.double(forKey: Self.monitorRefreshIntervalKey)
        monitorRefreshIntervalSeconds = storedRefreshInterval > 0 ? min(max(storedRefreshInterval.rounded(), 1), 60) : 3
        let storedFileRefreshInterval = UserDefaults.standard.double(forKey: Self.fileBrowserRefreshIntervalKey)
        fileBrowserRefreshIntervalSeconds = storedFileRefreshInterval > 0 ? Self.normalizedFileBrowserRefreshInterval(storedFileRefreshInterval) : 10
        reducedGlass = Self.loadBool(forKey: Self.reducedGlassKey, defaultValue: false)
        showQuickCommands = Self.loadBool(forKey: Self.showQuickCommandsKey, defaultValue: true)
        quickCommandRows = Self.loadQuickCommandRows()
        showConnectionFooter = Self.loadBool(forKey: Self.showConnectionFooterKey, defaultValue: true)
        preferSSHAgent = Self.loadBool(forKey: Self.preferSSHAgentKey, defaultValue: true)
        confirmBeforeSavingPasswords = Self.loadBool(forKey: Self.confirmBeforeSavingPasswordsKey, defaultValue: true)
        if UserDefaults.standard.object(forKey: Self.idleDisconnectSecondsKey) != nil {
            idleDisconnectSeconds = UserDefaults.standard.double(forKey: Self.idleDisconnectSecondsKey)
        } else {
            idleDisconnectSeconds = 300
        }
        let persistedServers = connectionRepository.load()?.map(Self.normalizedLoadedServer)
        let initialServers = Self.normalizedOrder(persistedServers ?? Self.sampleServers())

        servers = initialServers
        if let selectedServer = initialServers.first {
            selectedServerID = selectedServer.id
            selectedSidebarItem = .server(selectedServer.id)
            let firstTab = WorkspaceTab(id: UUID(), title: selectedServer.name, serverID: selectedServer.id, kind: .terminal, isPinned: false)
            let rootPane = WorkspacePane(id: UUID(), tabIDs: [firstTab.id], selectedTabID: firstTab.id)
            tabs = [firstTab]
            selectedTabID = firstTab.id
            terminalWorkingDirectories = [firstTab.id: Self.homePath(for: selectedServer)]
            workspaceRoot = .pane(rootPane)
            activePaneID = rootPane.id
        } else {
            let rootPane = WorkspacePane(id: UUID(), tabIDs: [], selectedTabID: nil)
            selectedServerID = nil
            selectedSidebarItem = .connections
            tabs = []
            selectedTabID = nil
            workspaceRoot = .pane(rootPane)
            activePaneID = rootPane.id
        }

        if persistedServers == nil {
            connectionRepository.save(servers)
        }

        appendDebugLog(
            level: .info,
            category: "App",
            message: """
            Bundle path: \(Bundle.main.bundlePath)
            Process ID: \(ProcessInfo.processInfo.processIdentifier)
            """
        )
        startRefreshTimer()
    }

    deinit {
        refreshTimer?.invalidate()
    }

    private static func sampleServers() -> [ServerProfile] {
        []
    }

    private static func normalizedLoadedServer(_ server: ServerProfile) -> ServerProfile {
        var normalized = server
        normalized.status = .offline
        normalized.latencyMilliseconds = nil
        return normalized
    }

    private static func homePath(for server: ServerProfile) -> String {
        "/home/\(server.username)"
    }

    private static func loadLayouts() -> [SavedWorkspaceLayout] {
        guard let data = UserDefaults.standard.data(forKey: savedLayoutsKey) else { return [] }
        return (try? JSONDecoder().decode([SavedWorkspaceLayout].self, from: data)) ?? []
    }

    private static func saveLayouts(_ layouts: [SavedWorkspaceLayout]) {
        guard let data = try? JSONEncoder().encode(layouts) else { return }
        UserDefaults.standard.set(data, forKey: savedLayoutsKey)
    }

    private static func defaultSnippetDefinitions() -> [(title: String, command: String, tags: [String])] {
        [
            ("Disk usage", "df -h", ["system", "disk"]),
            ("GPU usage", "nvidia-smi", ["gpu"]),
            ("htop", "htop", ["process"]),
            ("Memory", "free -h", ["system", "memory"]),
            ("CPU load", "uptime", ["system", "process"]),
            ("Top CPU", "ps -eo pid,ppid,cmd,%mem,%cpu --sort=-%cpu | head -n 15", ["process"]),
            ("Top memory", "ps -eo pid,ppid,cmd,%mem,%cpu --sort=-%mem | head -n 15", ["process"]),
            ("IP addresses", "ip -br addr", ["network"]),
            ("Open ports", "ss -tulpen", ["network"]),
            ("Large files", "du -ah . 2>/dev/null | sort -h | tail -n 20", ["disk"]),
            ("System log", "journalctl -xe --no-pager | tail -n 80", ["logs"]),
            ("Docker ps", "docker ps", ["container"])
        ]
    }

    private static func defaultSnippets() -> [CommandSnippet] {
        defaultSnippetDefinitions().map { definition in
            CommandSnippet(id: UUID(), title: definition.title, command: definition.command, tags: definition.tags)
        }
    }

    private static func loadSnippets() -> [CommandSnippet] {
        guard let data = UserDefaults.standard.data(forKey: commandSnippetsKey),
              let snippets = try? JSONDecoder().decode([CommandSnippet].self, from: data),
              !snippets.isEmpty
        else {
            return defaultSnippets()
        }
        return upgradedSnippets(snippets)
    }

    private static func upgradedSnippets(_ snippets: [CommandSnippet]) -> [CommandSnippet] {
        let legacyDefaultCommands: Set<String> = [
            "df -h",
            "ps aux | sort -nrk 3 | head",
            "tail -f /var/log/app.log"
        ]
        let defaults = defaultSnippets()
        let hasLegacyDefaults = snippets.contains { legacyDefaultCommands.contains($0.command) }

        if hasLegacyDefaults {
            var upgraded = defaults
            for snippet in snippets where !legacyDefaultCommands.contains(snippet.command) {
                guard !upgraded.contains(where: { $0.command == snippet.command }) else { continue }
                upgraded.append(snippet)
            }
            return upgraded
        }

        var upgraded = snippets
        for snippet in defaults {
            guard !upgraded.contains(where: { $0.command == snippet.command }) else { continue }
            upgraded.append(snippet)
        }
        return upgraded
    }

    private static func saveSnippets(_ snippets: [CommandSnippet]) {
        guard let data = try? JSONEncoder().encode(snippets) else { return }
        UserDefaults.standard.set(data, forKey: commandSnippetsKey)
    }

    private static func loadGroupOrder() -> [String] {
        UserDefaults.standard.stringArray(forKey: groupOrderKey) ?? []
    }

    private static func saveGroupOrder(_ groups: [String]) {
        UserDefaults.standard.set(groups, forKey: groupOrderKey)
    }

    private static func loadMonitorSectionOrder() -> [MonitorSectionKind] {
        guard let data = UserDefaults.standard.data(forKey: monitorSectionOrderKey),
              let order = try? JSONDecoder().decode([MonitorSectionKind].self, from: data),
              !order.isEmpty
        else { return MonitorSectionKind.allCases }
        let missing = MonitorSectionKind.allCases.filter { !order.contains($0) }
        return order + missing
    }

    private static func saveMonitorSectionOrder(_ order: [MonitorSectionKind]) {
        guard let data = try? JSONEncoder().encode(order) else { return }
        UserDefaults.standard.set(data, forKey: monitorSectionOrderKey)
    }

    private static func normalizedOrder(_ servers: [ServerProfile]) -> [ServerProfile] {
        var orderedServers = servers
        if orderedServers.allSatisfy({ $0.sortIndex == 0 }) {
            for index in orderedServers.indices {
                orderedServers[index].sortIndex = index
            }
        }
        return orderedServers.sorted { lhs, rhs in
            if lhs.sortIndex == rhs.sortIndex {
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            return lhs.sortIndex < rhs.sortIndex
        }
    }

    private static func normalizedFileBrowserRefreshInterval(_ value: Double) -> Double {
        fileBrowserRefreshIntervalOptions.min { lhs, rhs in
            abs(lhs - value) < abs(rhs - value)
        } ?? 10
    }

    private static func loadQuickCommandRows() -> Int {
        guard UserDefaults.standard.object(forKey: quickCommandRowsKey) != nil else { return 3 }
        return min(max(UserDefaults.standard.integer(forKey: quickCommandRowsKey), 1), 6)
    }

    private static func loadBool(forKey key: String, defaultValue: Bool) -> Bool {
        guard UserDefaults.standard.object(forKey: key) != nil else { return defaultValue }
        return UserDefaults.standard.bool(forKey: key)
    }

    func exportSettings(to url: URL) throws {
        let text = try Self.confText(for: currentSettingsConfiguration())
        try text.write(to: url, atomically: true, encoding: .utf8)
        appendDebugLog(level: .info, category: "Settings", message: "Exported settings to \(url.path).")
    }

    func importSettings(from url: URL) throws {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw SettingsConfigurationError.unreadableFile
        }
        let configuration = try Self.configuration(fromConfText: text)
        apply(configuration)
        appendDebugLog(level: .info, category: "Settings", message: "Imported settings from \(url.path). Passwords were not imported.")
    }

    private func currentSettingsConfiguration() -> AppSettingsConfiguration {
        AppSettingsConfiguration(
            version: 1,
            exportedAt: Date(),
            preferences: AppPreferencesConfiguration(
                terminalFontSize: terminalFontSize,
                reducedGlass: reducedGlass,
                showQuickCommands: showQuickCommands,
                quickCommandRows: quickCommandRows,
                showConnectionFooter: showConnectionFooter,
                preferSSHAgent: preferSSHAgent,
                confirmBeforeSavingPasswords: confirmBeforeSavingPasswords,
                monitorRefreshIntervalSeconds: monitorRefreshIntervalSeconds,
                fileBrowserRefreshIntervalSeconds: fileBrowserRefreshIntervalSeconds,
                idleDisconnectSeconds: idleDisconnectSeconds
            ),
            servers: servers.map(Self.normalizedLoadedServer),
            snippets: snippets,
            savedLayouts: savedLayouts,
            groupOrder: groupOrder,
            monitorSectionOrder: monitorSectionOrder
        )
    }

    private func apply(_ configuration: AppSettingsConfiguration) {
        terminalSessions.values.forEach { $0.stop() }
        terminalSessions.removeAll()
        authenticatedTerminalTabs.removeAll()
        serverConnectionRequests.removeAll()
        terminalInputBuffers.removeAll()
        terminalInputCursorOffsets.removeAll()
        pendingTerminalCommandsAfterConnect.removeAll()
        hiddenTerminalEchoes.removeAll()
        hiddenTerminalEchoBuffers.removeAll()
        terminalLogs.removeAll()
        terminalRawOutputs.removeAll()
        terminalOutputData.removeAll()
        terminalWorkingDirectories.removeAll()
        fileBrowserPaths.removeAll()
        fileBrowserBackHistory.removeAll()
        fileBrowserForwardHistory.removeAll()
        remoteFileItems.removeAll()
        fileBrowserErrors.removeAll()
        remoteDirectoryCache.removeAll()
        remoteDirectoryRefreshInFlight.removeAll()
        remoteDirectoryPreparationRetries.removeAll()
        remoteDirectoryTransientRetries.removeAll()
        fileServiceReadyServers.removeAll()
        metricSnapshots.removeAll()
        metricErrors.removeAll()

        let preferences = configuration.preferences
        terminalFontSize = preferences.terminalFontSize
        reducedGlass = preferences.reducedGlass
        showQuickCommands = preferences.showQuickCommands
        quickCommandRows = preferences.quickCommandRows
        showConnectionFooter = preferences.showConnectionFooter
        preferSSHAgent = preferences.preferSSHAgent
        confirmBeforeSavingPasswords = preferences.confirmBeforeSavingPasswords
        monitorRefreshIntervalSeconds = preferences.monitorRefreshIntervalSeconds
        fileBrowserRefreshIntervalSeconds = preferences.fileBrowserRefreshIntervalSeconds
        idleDisconnectSeconds = preferences.idleDisconnectSeconds
        snippets = configuration.snippets
        savedLayouts = configuration.savedLayouts
        groupOrder = configuration.groupOrder
        monitorSectionOrder = configuration.monitorSectionOrder

        servers = Self.normalizedOrder(configuration.servers.map(Self.normalizedLoadedServer))
        if let firstServer = servers.first {
            selectedServerID = firstServer.id
            selectedSidebarItem = .server(firstServer.id)
            let firstTab = WorkspaceTab(
                id: UUID(),
                title: firstServer.name,
                serverID: firstServer.id,
                kind: .terminal,
                isPinned: false
            )
            let rootPane = WorkspacePane(id: UUID(), tabIDs: [firstTab.id], selectedTabID: firstTab.id)
            tabs = [firstTab]
            selectedTabID = firstTab.id
            workspaceRoot = .pane(rootPane)
            activePaneID = rootPane.id
            terminalWorkingDirectories[firstTab.id] = Self.homePath(for: firstServer)
        } else {
            selectedServerID = nil
            selectedSidebarItem = .connections
            tabs = []
            selectedTabID = nil
            let rootPane = WorkspacePane(id: UUID(), tabIDs: [], selectedTabID: nil)
            workspaceRoot = .pane(rootPane)
            activePaneID = rootPane.id
        }
    }

    private static func confText(for configuration: AppSettingsConfiguration) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let payload = try encoder.encode(configuration).base64EncodedString()
        return """
        # SShell settings configuration
        # Passwords are not included. Password credentials stay in macOS Keychain.
        format=sshell-settings
        version=\(configuration.version)
        exportedAt=\(ISO8601DateFormatter().string(from: configuration.exportedAt))
        payload=\(payload)

        """
    }

    private static func configuration(fromConfText text: String) throws -> AppSettingsConfiguration {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let decoder = JSONDecoder()
        if trimmedText.hasPrefix("{"),
           let data = trimmedText.data(using: .utf8),
           let configuration = try? decoder.decode(AppSettingsConfiguration.self, from: data) {
            return configuration
        }

        var values: [String: String] = [:]
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            guard let separatorIndex = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<separatorIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            let value = String(line[line.index(after: separatorIndex)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            values[key] = value
        }

        guard values["format"] == "sshell-settings",
              let payload = values["payload"]
        else {
            throw SettingsConfigurationError.invalidFormat
        }
        guard let data = Data(base64Encoded: payload),
              let configuration = try? decoder.decode(AppSettingsConfiguration.self, from: data)
        else {
            throw SettingsConfigurationError.invalidPayload
        }
        return configuration
    }

    var filteredServers: [ServerProfile] {
        let scopedServers = serversForCurrentSidebar
        guard !searchText.isEmpty else { return scopedServers }
        return scopedServers.filter { server in
            server.name.localizedCaseInsensitiveContains(searchText) ||
                server.host.localizedCaseInsensitiveContains(searchText) ||
                server.group.localizedCaseInsensitiveContains(searchText) ||
                server.tags.contains { $0.localizedCaseInsensitiveContains(searchText) }
        }
    }

    var serversForCurrentSidebar: [ServerProfile] {
        switch selectedSidebarItem {
        case .favorites:
            return servers.filter(\.isFavorite)
        case .recent:
            return servers
                .filter { $0.lastSelectedAt != nil || $0.lastConnectedAt != nil }
                .sorted {
                    ($0.lastSelectedAt ?? $0.lastConnectedAt ?? .distantPast) >
                        ($1.lastSelectedAt ?? $1.lastConnectedAt ?? .distantPast)
                }
        case .tunnels, .scripts:
            return []
        default:
            return servers
        }
    }

    var serverSectionTitle: String {
        switch selectedSidebarItem {
        case .favorites:
            return "Favorites"
        case .recent:
            return "Recent"
        case .tunnels:
            return "Tunnels"
        case .scripts:
            return "Scripts"
        default:
            return "Servers"
        }
    }

    var serverSectionPlaceholder: String? {
        switch selectedSidebarItem {
        case .tunnels:
            return "No tunnels configured yet."
        case .scripts:
            return "No scripts configured yet."
        case .favorites:
            return filteredServers.isEmpty ? "No favorite servers." : nil
        case .recent:
            return filteredServers.isEmpty ? "No recent servers." : nil
        default:
            return filteredServers.isEmpty ? "No matching servers." : nil
        }
    }

    var groups: [String] {
        let names = Array(Set(servers.map(\.group)))
        let known = groupOrder.filter { names.contains($0) }
        let missing = names.filter { !known.contains($0) }.sorted()
        return known + missing
    }

    var selectedServer: ServerProfile? {
        guard let selectedServerID else { return servers.first }
        return servers.first { $0.id == selectedServerID }
    }

    var selectedTab: WorkspaceTab? {
        guard let selectedTabID else { return tabs.first }
        return tabs.first { $0.id == selectedTabID }
    }

    func server(for id: ServerProfile.ID) -> ServerProfile? {
        servers.first { $0.id == id }
    }

    var debugConsoleHostKeyRepairServer: ServerProfile? {
        guard let serverID = debugConsoleServerID,
              hostKeyRepairServerIDs.contains(serverID)
        else { return nil }
        return server(for: serverID)
    }

    var debugConsoleAuthenticationRepairServer: ServerProfile? {
        guard let serverID = debugConsoleServerID,
              authenticationRepairServerIDs.contains(serverID)
        else { return nil }
        return server(for: serverID)
    }

    func isHostKeyRepairRunning(for serverID: ServerProfile.ID) -> Bool {
        hostKeyRepairInFlight.contains(serverID)
    }

    func terminalTabs(for serverID: ServerProfile.ID) -> [WorkspaceTab] {
        tabs.filter { $0.serverID == serverID && $0.kind == .terminal }
    }

    func tabs(in paneID: WorkspacePane.ID) -> [WorkspaceTab] {
        guard let pane = pane(with: paneID, in: workspaceRoot) else { return [] }
        return pane.tabIDs.compactMap { id in
            tabs.first { $0.id == id }
        }
    }

    func selectedTab(in paneID: WorkspacePane.ID) -> WorkspaceTab? {
        let paneTabs = tabs(in: paneID)
        guard let pane = pane(with: paneID, in: workspaceRoot) else { return paneTabs.first }
        if let selectedTabID = pane.selectedTabID,
           let selectedTab = paneTabs.first(where: { $0.id == selectedTabID }) {
            return selectedTab
        }
        return paneTabs.first
    }

    func activatePane(_ paneID: WorkspacePane.ID) {
        activePaneID = paneID
        if let selectedTab = selectedTab(in: paneID) {
            selectedTabID = selectedTab.id
            selectedServerID = selectedTab.serverID
            selectedSidebarItem = .server(selectedTab.serverID)
            touchServer(selectedTab.serverID)
        }
    }

    func selectTab(_ tabID: WorkspaceTab.ID, in paneID: WorkspacePane.ID) {
        guard let tab = tabs.first(where: { $0.id == tabID }) else { return }
        activePaneID = paneID
        selectedTabID = tabID
        selectedServerID = tab.serverID
        selectedSidebarItem = .server(tab.serverID)
        touchServer(tab.serverID)
        updatePane(paneID) { pane in
            pane.selectedTabID = tabID
        }
    }

    func selectSidebarItem(_ item: SidebarItem) {
        selectedSidebarItem = item
        if case .server(let id) = item {
            selectServer(id)
        }
    }

    func selectServer(_ serverID: ServerProfile.ID) {
        guard servers.contains(where: { $0.id == serverID }) else { return }
        selectedServerID = serverID
        selectedSidebarItem = .server(serverID)
        touchServer(serverID)
        ensureTerminalTab(for: serverID)
        repairSelection(preferredPaneID: activePaneID)
    }

    func showQuickConnect() {
        connectionEditorMode = .add
    }

    func showCommandPalette() {
        isCommandPalettePresented = true
        appendDebugLog(level: .info, category: "Command", message: "Opened Command Palette.")
    }

    func prepareWorkspaceSettings() {
        selectedSettingsTab = .workspace
    }

    func requestSidebarSearch() {
        sidebarSearchRequestID = UUID()
    }

    func draft(for mode: ConnectionEditorMode) -> ConnectionDraft {
        switch mode {
        case .add:
            return ConnectionDraft(defaultAuthMethod: preferSSHAgent ? .agent : .sshKey)
        case .edit(let id):
            return ConnectionDraft(
                server: servers.first { $0.id == id },
                hasStoredPassword: passwordStore.hasPassword(for: id)
            )
        }
    }

    func editServer(_ id: ServerProfile.ID) {
        connectionEditorMode = .edit(id)
    }

    func deleteServer(_ id: ServerProfile.ID) {
        let removedTabIDs = tabs.filter { $0.serverID == id }.map(\.id)
        removedTabIDs.forEach { tabID in
            terminalSessions[tabID]?.stop()
            terminalSessions.removeValue(forKey: tabID)
            authenticatedTerminalTabs.remove(tabID)
            terminalInputBuffers.removeValue(forKey: tabID)
            terminalInputCursorOffsets.removeValue(forKey: tabID)
            terminalLogs.removeValue(forKey: tabID)
            terminalRawOutputs.removeValue(forKey: tabID)
            terminalOutputData.removeValue(forKey: tabID)
            terminalWorkingDirectories.removeValue(forKey: tabID)
            fileBrowserPaths.removeValue(forKey: tabID)
            clearFileBrowserHistory(for: tabID)
            remoteFileItems.removeValue(forKey: tabID)
            fileBrowserErrors.removeValue(forKey: tabID)
            fileBrowserSelectionRequests.removeValue(forKey: tabID)
        }
        serverConnectionRequests.remove(id)
        serverLastSuccessfulProbe.removeValue(forKey: id)
        metricRefreshInFlight.remove(id)
        servers.removeAll { $0.id == id }
        tabs.removeAll { $0.serverID == id }
        workspaceRoot = removingTabs(Set(removedTabIDs), from: workspaceRoot)
        passwordStore.deletePassword(for: id)
        cachedPasswords.removeValue(forKey: id)
        passwordCacheMisses.remove(id)

        if selectedServerID == id {
            selectedServerID = servers.first?.id
            if let selectedServerID {
                selectedSidebarItem = .server(selectedServerID)
                ensureTerminalTab(for: selectedServerID)
            } else {
                selectedSidebarItem = .connections
            }
        }

        if let selectedTabID, !tabs.contains(where: { $0.id == selectedTabID }) {
            self.selectedTabID = tabs.first?.id
        }
    }

    func toggleFavorite(_ id: ServerProfile.ID) {
        updateServer(id) { server in
            server.isFavorite.toggle()
        }
    }

    func moveServers(from source: IndexSet, to destination: Int) {
        var updatedServers = servers
        updatedServers.move(fromOffsets: source, toOffset: destination)
        for index in updatedServers.indices {
            updatedServers[index].sortIndex = index
        }
        servers = updatedServers
    }

    func moveGroups(from source: IndexSet, to destination: Int) {
        var updatedGroups = groups
        updatedGroups.move(fromOffsets: source, toOffset: destination)
        groupOrder = updatedGroups
    }

    func moveMonitorSections(from source: IndexSet, to destination: Int) {
        var order = monitorSectionOrder
        order.move(fromOffsets: source, toOffset: destination)
        monitorSectionOrder = order
    }

    func deleteWorkspaceLayout(_ id: SavedWorkspaceLayout.ID) {
        savedLayouts.removeAll { $0.id == id }
    }

    func closeTab(_ tabID: WorkspaceTab.ID, in paneID: WorkspacePane.ID) {
        guard tabs.contains(where: { $0.id == tabID }) else { return }
        stopTerminalSession(for: tabID)
        terminalInputBuffers.removeValue(forKey: tabID)
        terminalInputCursorOffsets.removeValue(forKey: tabID)
        terminalLogs.removeValue(forKey: tabID)
        terminalRawOutputs.removeValue(forKey: tabID)
        terminalOutputData.removeValue(forKey: tabID)
        terminalWorkingDirectories.removeValue(forKey: tabID)
        fileBrowserPaths.removeValue(forKey: tabID)
        clearFileBrowserHistory(for: tabID)
        remoteFileItems.removeValue(forKey: tabID)
        fileBrowserErrors.removeValue(forKey: tabID)
        tabs.removeAll { $0.id == tabID }
        updatePane(paneID) { pane in
            pane.tabIDs.removeAll { $0 == tabID }
            if pane.selectedTabID == tabID {
                pane.selectedTabID = pane.tabIDs.first
            }
        }
        repairSelection(preferredPaneID: paneID)
    }

    func closePane(_ paneID: WorkspacePane.ID) {
        guard paneID != rootSinglePaneID else {
            updatePane(paneID) { pane in
                pane.tabIDs.forEach { tabID in
                    stopTerminalSession(for: tabID)
                    terminalInputBuffers.removeValue(forKey: tabID)
                    terminalInputCursorOffsets.removeValue(forKey: tabID)
                    terminalLogs.removeValue(forKey: tabID)
                    terminalRawOutputs.removeValue(forKey: tabID)
                    terminalOutputData.removeValue(forKey: tabID)
                    terminalWorkingDirectories.removeValue(forKey: tabID)
                    fileBrowserPaths.removeValue(forKey: tabID)
                    clearFileBrowserHistory(for: tabID)
                    remoteFileItems.removeValue(forKey: tabID)
                    fileBrowserErrors.removeValue(forKey: tabID)
                    tabs.removeAll { $0.id == tabID }
                }
                pane.tabIDs = []
                pane.selectedTabID = nil
            }
            repairSelection(preferredPaneID: paneID)
            return
        }

        let removedTabIDs = Set(pane(with: paneID, in: workspaceRoot)?.tabIDs ?? [])
        removedTabIDs.forEach { tabID in
            stopTerminalSession(for: tabID)
            terminalInputBuffers.removeValue(forKey: tabID)
            terminalInputCursorOffsets.removeValue(forKey: tabID)
            terminalLogs.removeValue(forKey: tabID)
            terminalRawOutputs.removeValue(forKey: tabID)
            terminalOutputData.removeValue(forKey: tabID)
            terminalWorkingDirectories.removeValue(forKey: tabID)
            fileBrowserPaths.removeValue(forKey: tabID)
            clearFileBrowserHistory(for: tabID)
            remoteFileItems.removeValue(forKey: tabID)
            fileBrowserErrors.removeValue(forKey: tabID)
        }
        tabs.removeAll { removedTabIDs.contains($0.id) }

        var root = workspaceRoot
        if removePane(paneID, from: &root) {
            workspaceRoot = root
            repairSelection(preferredPaneID: nil)
        }
    }

    func saveConnection(_ draft: ConnectionDraft, mode: ConnectionEditorMode) {
        switch mode {
        case .add:
            guard var server = draft.makeServer() else { return }
            server.sortIndex = servers.count
            servers.append(server)
            savePasswordIfNeeded(draft, for: server)
            selectedServerID = server.id
            selectedSidebarItem = .server(server.id)
            ensureTerminalTab(for: server.id)
        case .edit(let id):
            guard let index = servers.firstIndex(where: { $0.id == id }) else { return }
            guard let updated = draft.makeServer(existing: servers[index]) else { return }
            servers[index] = updated
            savePasswordIfNeeded(draft, for: updated)
            selectedServerID = updated.id
            selectedSidebarItem = .server(updated.id)
            updateTabTitles(for: updated)
        }
    }

    func openTerminalForSelectedServer() {
        guard let serverID = selectedServer?.id else { return }
        createTab(for: serverID, kind: .terminal, in: activePaneID, select: true)
    }

    func openConnectedTerminalForSelectedServer() {
        guard let serverID = selectedServer?.id,
              let tab = createTab(for: serverID, kind: .terminal, in: activePaneID, select: true)
        else { return }
        connectServer(serverID, preferredTerminalTabID: tab.id)
    }

    func splitPane(_ paneID: WorkspacePane.ID, axis: WorkspaceSplitAxis) {
        guard let selectedTab = selectedTab(in: paneID) ?? selectedTab,
              let newTab = makeTabCopy(from: selectedTab)
        else { return }

        let shouldConnectNewTerminal = selectedTab.kind == .terminal && shouldAutoConnectTabs(for: selectedTab.serverID)
        tabs.append(newTab)
        if newTab.kind == .terminal {
            terminalWorkingDirectories[newTab.id] = terminalWorkingDirectory(for: selectedTab.id, server: selectedTab.serverID)
        } else if newTab.kind == .files {
            fileBrowserPaths[newTab.id] = fileBrowserPath(for: selectedTab.id, server: selectedTab.serverID)
            fileBrowserBackHistory[newTab.id] = fileBrowserBackHistory[selectedTab.id]
            fileBrowserForwardHistory[newTab.id] = fileBrowserForwardHistory[selectedTab.id]
        }
        let newPane = WorkspacePane(id: UUID(), tabIDs: [newTab.id], selectedTabID: newTab.id)
        var root = workspaceRoot
        if splitPane(paneID, axis: axis, newPane: newPane, in: &root) {
            workspaceRoot = root
            activePaneID = newPane.id
            selectedTabID = newTab.id
            selectedServerID = newTab.serverID
            selectedSidebarItem = .server(newTab.serverID)
            if shouldConnectNewTerminal {
                connect(tabID: newTab.id)
            } else if newTab.kind == .files && shouldAutoConnectTabs(for: newTab.serverID) {
                refreshFileBrowser(tabID: newTab.id)
            } else if newTab.kind == .files {
                markFileBrowserDisconnected(tabID: newTab.id)
            }
        }
    }

    func beginRenamingTab(_ tabID: WorkspaceTab.ID) {
        guard let tab = tabs.first(where: { $0.id == tabID }) else { return }
        tabRenameDraft = TabRenameDraft(id: tab.id, title: tab.title)
    }

    func commitTabRename(_ tabID: WorkspaceTab.ID, title: String) {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty,
              let index = tabs.firstIndex(where: { $0.id == tabID })
        else {
            tabRenameDraft = nil
            return
        }

        tabs[index].title = trimmedTitle
        tabRenameDraft = nil
    }

    func cancelTabRename() {
        tabRenameDraft = nil
    }

    func connectSelectedServer() {
        guard let serverID = selectedServer?.id else { return }
        if isServerDisconnectable(serverID) {
            disconnectServer(serverID)
        } else {
            connectServer(serverID)
        }
    }

    func isTerminalConnected(_ tabID: WorkspaceTab.ID) -> Bool {
        terminalSessions[tabID]?.isRunning == true && authenticatedTerminalTabs.contains(tabID)
    }

    func isTerminalSessionRunning(_ tabID: WorkspaceTab.ID) -> Bool {
        terminalSessions[tabID]?.isRunning == true
    }

    func isServerConnected(_ serverID: ServerProfile.ID) -> Bool {
        tabs.contains { tab in
            tab.serverID == serverID && isTerminalConnected(tab.id)
        } || (serverConnectionRequests.contains(serverID) && hasRecentSuccessfulProbe(serverID))
    }

    func isServerConnecting(_ serverID: ServerProfile.ID) -> Bool {
        tabs.contains { tab in
            tab.serverID == serverID &&
                terminalSessions[tab.id]?.isRunning == true &&
                !authenticatedTerminalTabs.contains(tab.id)
        }
    }

    func isServerDisconnectable(_ serverID: ServerProfile.ID) -> Bool {
        serverConnectionRequests.contains(serverID) || isServerConnected(serverID) || isServerConnecting(serverID)
    }

    func disconnectSelectedServer() {
        guard let serverID = selectedServer?.id else { return }
        disconnectServer(serverID)
    }

    func disconnect(tabID: WorkspaceTab.ID) {
        guard let tab = tabs.first(where: { $0.id == tabID }) else { return }
        disconnectServer(tab.serverID)
    }

    func connect(to serverID: ServerProfile.ID) {
        connectServer(serverID)
    }

    func connectServer(_ serverID: ServerProfile.ID, preferredTerminalTabID: WorkspaceTab.ID? = nil) {
        guard let server = servers.first(where: { $0.id == serverID }) else { return }
        serverConnectionRequests.insert(serverID)
        touchServer(serverID)
        updateServer(serverID) { server in
            if server.status != .online {
                server.status = .connecting
                server.latencyMilliseconds = nil
            }
        }

        var terminalTabs = tabs.filter { $0.serverID == serverID && $0.kind == .terminal }
        if terminalTabs.isEmpty,
           let tab = createTab(for: serverID, kind: .terminal, in: activePaneID, select: true) {
            terminalTabs = [tab]
        }

        if let preferredTerminalTabID,
           let preferredIndex = terminalTabs.firstIndex(where: { $0.id == preferredTerminalTabID }) {
            let preferredTab = terminalTabs.remove(at: preferredIndex)
            terminalTabs.insert(preferredTab, at: 0)
        }

        for tab in terminalTabs where terminalSessions[tab.id]?.isRunning != true {
            connect(tabID: tab.id, requestServerConnection: false)
        }

        refreshOpenFileBrowsers(for: serverID)
        refreshMetrics(for: serverID)
        refreshServerConnectionState(serverID)
        appendDebugLog(level: .info, category: "SSH", message: "Server-level connect requested for \(server.name).")
    }

    func disconnectServer(_ serverID: ServerProfile.ID) {
        guard let server = servers.first(where: { $0.id == serverID }) else { return }
        serverConnectionRequests.remove(serverID)
        serverLastSuccessfulProbe.removeValue(forKey: serverID)
        remoteDirectoryRefreshInFlight = remoteDirectoryRefreshInFlight.filter { $0.serverID != serverID }
        remoteDirectoryPreparationRetries = remoteDirectoryPreparationRetries.filter { $0.key.serverID != serverID }
        remoteDirectoryTransientRetries = remoteDirectoryTransientRetries.filter { $0.key.serverID != serverID }
        fileServiceReadyServers.remove(serverID)

        for tab in tabs where tab.serverID == serverID {
            switch tab.kind {
            case .terminal:
                let hadSession = terminalSessions[tab.id]?.isRunning == true
                stopTerminalSession(for: tab.id)
                if hadSession || terminalLogs[tab.id] != nil {
                    appendTerminalLines(for: tab.id, ["", "[server disconnected]"])
                }
            case .files:
                markFileBrowserDisconnected(tabID: tab.id)
            case .monitor:
                break
            }
        }

        metricErrors.removeValue(forKey: serverID)
        metricSnapshots.removeValue(forKey: serverID)
        metricRefreshInFlight.remove(serverID)
        updateServer(serverID) { server in
            server.status = .offline
            server.latencyMilliseconds = nil
        }
        appendDebugLog(level: .info, category: "SSH", message: "Disconnected all sessions for \(server.name).")
    }

    func connect(tabID: WorkspaceTab.ID, requestServerConnection: Bool = true) {
        guard let tab = tabs.first(where: { $0.id == tabID }),
              tab.kind == .terminal,
              let server = servers.first(where: { $0.id == tab.serverID })
        else { return }
        let serverID = server.id
        if requestServerConnection {
            serverConnectionRequests.insert(serverID)
        }
        stopTerminalSession(for: tabID)
        terminalInputBuffers[tabID] = ""
        terminalInputCursorOffsets[tabID] = 0
        hiddenTerminalEchoes.removeValue(forKey: tabID)
        hiddenTerminalEchoBuffers.removeValue(forKey: tabID)
        updateServer(serverID) { server in
            server.status = .connecting
            server.latencyMilliseconds = nil
        }
        let workingDirectory = terminalWorkingDirectory(for: tabID, server: server.id)
        setTerminalLines(for: tabID, [
            "SShell interactive OpenSSH session",
            "$ \(sshClient.commandString(for: server))",
            "Authentication: \(server.authMethod.rawValue)",
            "Path: \(workingDirectory)",
            "",
            "Starting /usr/bin/ssh with a PTY. Password prompts can be answered in the terminal input below."
        ])
        appendDebugLog(
            level: .info,
            category: "SSH",
            message: """
            Starting interactive OpenSSH session.
            Tag: \(tab.title)
            Server: \(server.name)
            Target: \(server.connectionString)
            Command: \(sshClient.commandString(for: server))
            PTY: enabled
            """
        )

        let startedAt = Date()
        let savedPassword = passwordIfAvailable(for: server)
        if server.authMethod == .password {
            appendDebugLog(
                level: .info,
                category: "SSH",
                message: savedPassword == nil
                    ? "No saved Keychain password for \(server.name). Type the password directly into the terminal when OpenSSH prompts."
                    : "Using saved Keychain password for \(server.name) when OpenSSH prompts."
            )
        }
        let session = PTYSSHSession(server: server, password: savedPassword)
        session.onOutputData = { [weak self] outputData in
            DispatchQueue.main.async {
                self?.handleTerminalOutputData(outputData, tabID: tabID, serverID: serverID, workingDirectory: workingDirectory, startedAt: startedAt)
            }
        }
        session.onExit = { [weak self] exitCode, exitOutput in
            DispatchQueue.main.async {
                guard let self else { return }
                self.terminalSessions.removeValue(forKey: tabID)
                self.authenticatedTerminalTabs.remove(tabID)
                self.hiddenTerminalEchoes.removeValue(forKey: tabID)
                self.hiddenTerminalEchoBuffers.removeValue(forKey: tabID)
                let stillRunning = self.hasRunningTerminalSession(for: serverID)
                if exitCode != 0 && !stillRunning {
                    self.serverConnectionRequests.remove(serverID)
                }
                self.refreshServerConnectionState(serverID)
                let pendingCommands = self.pendingTerminalCommandsAfterConnect.removeValue(forKey: tabID) ?? []
                var exitLines = [
                    "",
                    "[ssh exited with code \(exitCode)]"
                ]
                if exitCode != 0 {
                    let trimmedOutput = exitOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmedOutput.isEmpty {
                        exitLines.append("OpenSSH closed before a usable terminal session was established, and did not return an error message.")
                    }
                    if !pendingCommands.isEmpty {
                        exitLines.append("Pending command not run: \(pendingCommands.joined(separator: "; "))")
                    }
                    exitLines.append("Reconnect this tag before running interactive commands.")
                }
                self.appendTerminalLines(for: tabID, exitLines)

                var debugMessage = "Interactive SSH session exited with code \(exitCode)."
                let trimmedOutput = exitOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedOutput.isEmpty {
                    debugMessage += "\n\nRecent SSH output:\n\(trimmedOutput)"
                }
                if trimmedOutput.localizedCaseInsensitiveContains("host key verification failed") {
                    self.recordHostKeyVerificationFailure(serverID: serverID)
                } else if trimmedOutput.localizedCaseInsensitiveContains("permission denied") {
                    self.recordAuthenticationFailure(serverID: serverID)
                }
                if !pendingCommands.isEmpty {
                    debugMessage += "\n\nPending command not run:\n\(pendingCommands.joined(separator: "\n"))"
                }
                self.appendDebugLog(level: exitCode == 0 ? .info : .error, category: "SSH", message: debugMessage)
            }
        }

        do {
            try session.start()
            terminalSessions[tabID] = session
            appendDebugLog(level: .info, category: "SSH", message: "Interactive SSH process started.")
        } catch {
            if !hasRunningTerminalSession(for: serverID) {
                serverConnectionRequests.remove(serverID)
            }
            updateServer(serverID) { server in
                server.status = .offline
                server.latencyMilliseconds = nil
            }
            appendTerminalLines(for: tabID, [
                "",
                "Unable to start interactive OpenSSH session.",
                error.localizedDescription
            ])
            appendDebugLog(level: .error, category: "SSH", message: "Unable to start interactive OpenSSH session.\n\(error.localizedDescription)")
        }
    }

    func copySSHCommand(for serverID: ServerProfile.ID) {
        guard let server = servers.first(where: { $0.id == serverID }) else { return }
        let command = sshClient.commandString(for: server)
        ClipboardService.copy(command)
        lastCommandMessage = "Copied \(command)"
        if let selectedTab, selectedTab.serverID == serverID, selectedTab.kind == .terminal {
            appendTerminalLines(for: selectedTab.id, ["Copied SSH command: \(command)"])
        }
        appendDebugLog(level: .info, category: "Clipboard", message: "Copied SSH command: \(command)")
    }

    func runTerminalCommand(_ command: String, on serverID: ServerProfile.ID) {
        if let selectedTab, selectedTab.kind == .terminal, selectedTab.serverID == serverID {
            runTerminalCommand(command, in: selectedTab.id)
            return
        }
        guard let tab = createTab(for: serverID, kind: .terminal, in: activePaneID, select: true) else { return }
        runTerminalCommand(command, in: tab.id)
    }

    func runTerminalCommand(_ command: String, in tabID: WorkspaceTab.ID) {
        let trimmedCommand = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCommand.isEmpty,
              let tab = tabs.first(where: { $0.id == tabID }),
              tab.kind == .terminal,
              let server = servers.first(where: { $0.id == tab.serverID })
        else { return }

        if let session = terminalSessions[tabID],
           session.isRunning,
           authenticatedTerminalTabs.contains(tabID) {
            updateWorkingDirectoryIfNeeded(from: trimmedCommand, tabID: tabID, server: server)
            session.send(trimmedCommand + "\n")
            appendDebugLog(level: .info, category: "Terminal", message: "Sent input to interactive SSH session on \(server.name).")
            return
        }

        if terminalSessions[tabID]?.isRunning == true {
            pendingTerminalCommandsAfterConnect[tabID, default: []].append(trimmedCommand)
            appendTerminalLines(for: tabID, [
                "",
                "[queued until SSH login completes] \(trimmedCommand)"
            ])
            appendDebugLog(level: .info, category: "Terminal", message: "Queued command until SSH login completes on \(server.name): \(trimmedCommand)")
            return
        }

        appendDebugLog(level: .info, category: "Terminal", message: "Terminal is disconnected; reconnecting before command on \(server.name): \(trimmedCommand)")
        connectServer(tab.serverID, preferredTerminalTabID: tabID)
        pendingTerminalCommandsAfterConnect[tabID, default: []].append(trimmedCommand)
    }

    func terminalLines(for server: ServerProfile) -> [String] {
        if let selectedTab, selectedTab.serverID == server.id {
            return terminalLines(for: selectedTab, server: server)
        }
        return terminalPreviewLines(for: server)
    }

    func terminalLines(for tab: WorkspaceTab, server: ServerProfile) -> [String] {
        if let lines = terminalLogs[tab.id] {
            return lines
        }
        return terminalPreviewLines(for: server)
    }

    func terminalRawOutput(for tab: WorkspaceTab, server: ServerProfile) -> String {
        if let output = terminalRawOutputs[tab.id] {
            return output
        }
        return Self.terminalRawText(from: terminalPreviewLines(for: server))
    }

    func terminalOutputData(for tab: WorkspaceTab, server: ServerProfile) -> Data {
        if let data = terminalOutputData[tab.id] {
            return data
        }
        return Self.terminalRawData(from: terminalPreviewLines(for: server))
    }

    private func terminalPreviewLines(for server: ServerProfile) -> [String] {
        return [
            "SShell terminal preview",
            "Target: \(server.connectionString)",
            "Command: \(sshClient.commandString(for: server))",
            "Authentication: \(server.authMethod.rawValue)",
            "",
            "Click Connect to run a real OpenSSH connection check.",
            "Type a command below to run it through OpenSSH."
        ]
    }

    func clearTerminal(for tabID: WorkspaceTab.ID) {
        let preservedLine = lastVisibleTerminalLine(for: tabID)
        if preservedLine.isEmpty {
            terminalLogs[tabID] = []
            terminalRawOutputs[tabID] = ""
            terminalOutputData[tabID] = Data()
        } else {
            terminalLogs[tabID] = [preservedLine]
            terminalRawOutputs[tabID] = preservedLine
            terminalOutputData[tabID] = Data(preservedLine.utf8)
        }
        hiddenTerminalEchoes.removeValue(forKey: tabID)
        hiddenTerminalEchoBuffers.removeValue(forKey: tabID)
        appendDebugLog(level: .info, category: "Terminal", message: "Cleared terminal output for \(tabID.uuidString).")
    }

    private func lastVisibleTerminalLine(for tabID: WorkspaceTab.ID) -> String {
        if let lines = terminalLogs[tabID], !lines.isEmpty {
            if let lastContentLine = lines.last(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                return lastContentLine
            }
            return lines.last ?? ""
        }

        let rawOutput = terminalRawOutputs[tabID] ?? terminalOutputData[tabID].flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let plainOutput = Self.plainTerminalText(from: rawOutput)
        let lines = plainOutput
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        return lines.last(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? ""
    }

    func clearDebugLog() {
        debugLogEntries = []
    }

    func copyDebugLog() {
        ClipboardService.copy(debugLogText)
    }

    func focusDebugConsole(for serverID: ServerProfile.ID) {
        debugConsoleServerID = serverID
        if let server = servers.first(where: { $0.id == serverID }) {
            appendDebugLog(level: .info, category: "Debug", message: "Debug Console focused for \(server.name) (\(server.connectionString)).")
        }
    }

    func removeKnownHostForDebugConsoleServer() {
        guard let serverID = debugConsoleServerID else { return }
        removeKnownHost(for: serverID)
    }

    func editPasswordForDebugConsoleServer() {
        guard let serverID = debugConsoleServerID else { return }
        connectionEditorMode = .edit(serverID)
    }

    func forgetPasswordForDebugConsoleServer() {
        guard let serverID = debugConsoleServerID else { return }
        forgetSavedPassword(for: serverID)
    }

    func forgetSavedPassword(for serverID: ServerProfile.ID) {
        guard let server = server(for: serverID) else { return }
        passwordStore.deletePassword(for: serverID)
        cachedPasswords.removeValue(forKey: serverID)
        passwordCacheMisses.insert(serverID)
        authenticationRepairServerIDs.remove(serverID)
        appendDebugLog(
            level: .info,
            category: "Keychain",
            message: "Forgot saved password for \(server.name). Reconnect and type the password at the SSH prompt, or edit the connection to save a new password."
        )
    }

    func removeKnownHost(for serverID: ServerProfile.ID) {
        guard let server = server(for: serverID),
              !hostKeyRepairInFlight.contains(serverID)
        else { return }

        let targets = Self.knownHostRemovalTargets(for: server)
        hostKeyRepairInFlight.insert(serverID)
        appendDebugLog(
            level: .warning,
            category: "SSH",
            message: """
            Removing old known_hosts entries for \(server.name) (\(server.connectionString)).
            Targets:
            \(targets.joined(separator: "\n"))
            """
        )

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let results = targets.map(Self.runKnownHostRemoval)
            DispatchQueue.main.async {
                guard let self else { return }
                self.hostKeyRepairInFlight.remove(serverID)
                let failedResults = results.filter { $0.exitCode != 0 }
                let resultText = results
                    .map { result in
                        var parts = [
                            "Command: \(result.command)",
                            "Exit code: \(result.exitCode)"
                        ]
                        if !result.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            parts.append("stdout:\n\(result.output.trimmingCharacters(in: .whitespacesAndNewlines))")
                        }
                        if !result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            parts.append("stderr:\n\(result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines))")
                        }
                        return parts.joined(separator: "\n")
                    }
                    .joined(separator: "\n\n")

                if failedResults.isEmpty {
                    self.hostKeyRepairServerIDs.remove(serverID)
                    self.appendDebugLog(
                        level: .info,
                        category: "SSH",
                        message: """
                        Removed old known_hosts entries for \(server.name). Reconnect the server so OpenSSH can verify the current host key.

                        \(resultText)
                        """
                    )
                } else {
                    self.appendDebugLog(
                        level: .error,
                        category: "SSH",
                        message: """
                        Failed to remove one or more known_hosts entries for \(server.name).

                        \(resultText)
                        """
                    )
                }
            }
        }
    }

    var debugConsoleEntries: [DebugLogEntry] {
        guard let debugConsoleServerID,
              let server = servers.first(where: { $0.id == debugConsoleServerID })
        else { return debugLogEntries }

        let filtered = debugLogEntries.filter { entry in
            entry.message.localizedCaseInsensitiveContains(server.name) ||
                entry.message.localizedCaseInsensitiveContains(server.host) ||
                entry.message.localizedCaseInsensitiveContains(server.connectionString)
        }

        return filtered.isEmpty ? debugLogEntries : filtered
    }

    var debugLogText: String {
        debugLogEntries.map { entry in
            "[\(entry.timestamp)] [\(entry.level.rawValue)] [\(entry.category)] \(entry.message)"
        }
        .joined(separator: "\n\n")
    }

    func openFilesForSelectedServer() {
        guard let server = selectedServer else { return }
        openFilesForPath(preferredFileBrowserPath(for: server), serverID: server.id)
    }

    func openMonitorForSelectedServer() {
        guard selectedServer != nil else { return }
        inspectorMode = .monitor
        isInspectorVisible = true
    }

    func runQuickCommand(_ snippet: CommandSnippet) {
        guard let selectedTab else { return }
        switch selectedTab.kind {
        case .terminal:
            runTerminalCommand(snippet.command, in: selectedTab.id)
        case .files:
            setFileBrowserPath(snippet.command, for: selectedTab.id)
        case .monitor:
            break
        }
    }

    func addQuickCommand() {
        snippets.append(CommandSnippet(id: UUID(), title: "New Command", command: "uptime", tags: ["custom"]))
    }

    func addQuickCommand(title: String, command: String, tags: [String]) {
        snippets.append(CommandSnippet(id: UUID(), title: title, command: command, tags: tags))
    }

    func deleteQuickCommand(_ id: CommandSnippet.ID) {
        snippets.removeAll { $0.id == id }
    }

    func recentFileLocations(for server: ServerProfile) -> [String] {
        [
            Self.homePath(for: server),
            "/var/log",
            "/tmp",
            "/etc"
        ]
    }

    func saveCurrentLayout() {
        let name = "Layout \(savedLayouts.count + 1)"
        let layout = SavedWorkspaceLayout(
            id: UUID(),
            name: name,
            root: workspaceRoot,
            tabs: tabs,
            activePaneID: activePaneID,
            selectedTabID: selectedTabID
        )
        savedLayouts.append(layout)
        appendDebugLog(level: .info, category: "Workspace", message: "Saved workspace layout: \(name).")
    }

    func restoreLayout(_ layoutID: SavedWorkspaceLayout.ID) {
        guard let layout = savedLayouts.first(where: { $0.id == layoutID }) else { return }
        terminalSessions.values.forEach { $0.stop() }
        terminalSessions.removeAll()
        authenticatedTerminalTabs.removeAll()
        serverConnectionRequests.removeAll()
        terminalInputBuffers.removeAll()
        terminalInputCursorOffsets.removeAll()
        hiddenTerminalEchoes.removeAll()
        hiddenTerminalEchoBuffers.removeAll()
        terminalLogs.removeAll()
        terminalRawOutputs.removeAll()
        terminalOutputData.removeAll()
        terminalWorkingDirectories.removeAll()
        fileBrowserPaths.removeAll()
        fileBrowserBackHistory.removeAll()
        fileBrowserForwardHistory.removeAll()
        remoteFileItems.removeAll()
        fileBrowserErrors.removeAll()
        fileBrowserSelectionRequests.removeAll()
        remoteDirectoryRefreshInFlight.removeAll()
        remoteDirectoryPreparationRetries.removeAll()
        remoteDirectoryTransientRetries.removeAll()
        fileServiceReadyServers.removeAll()

        tabs = layout.tabs
        workspaceRoot = layout.root
        activePaneID = layout.activePaneID
        selectedTabID = layout.selectedTabID
        if let selectedTab = selectedTab {
            selectedServerID = selectedTab.serverID
            selectedSidebarItem = .server(selectedTab.serverID)
        }
        appendDebugLog(level: .info, category: "Workspace", message: "Restored workspace layout: \(layout.name).")
    }

    func terminalWorkingDirectory(for tabID: WorkspaceTab.ID, server serverID: ServerProfile.ID) -> String {
        guard let server = servers.first(where: { $0.id == serverID }) else { return "~" }
        if let path = terminalWorkingDirectories[tabID] {
            if let sanitizedPath = Self.sanitizedTerminalDirectory(path, server: server) {
                if sanitizedPath != path {
                    setTerminalWorkingDirectoryValue(sanitizedPath, for: tabID)
                }
                return sanitizedPath
            }
            setTerminalWorkingDirectoryValue(Self.homePath(for: server), for: tabID)
            return Self.homePath(for: server)
        }
        return Self.homePath(for: server)
    }

    func fileBrowserPath(for tabID: WorkspaceTab.ID, server serverID: ServerProfile.ID) -> String {
        if let path = fileBrowserPaths[tabID] {
            return path
        }
        guard let server = servers.first(where: { $0.id == serverID }) else { return "~" }
        return Self.homePath(for: server)
    }

    private func setTerminalWorkingDirectoryValue(_ path: String, for tabID: WorkspaceTab.ID) {
        guard terminalWorkingDirectories[tabID] != path else { return }
        var directories = terminalWorkingDirectories
        directories[tabID] = path
        terminalWorkingDirectories = directories
    }

    private func setFileBrowserPathValue(_ path: String, for tabID: WorkspaceTab.ID) {
        guard fileBrowserPaths[tabID] != path else { return }
        var paths = fileBrowserPaths
        paths[tabID] = path
        fileBrowserPaths = paths
    }

    func setFileBrowserPath(_ path: String, for tabID: WorkspaceTab.ID) {
        setFileBrowserPath(path, for: tabID, recordingHistory: true)
    }

    func canNavigateFileBrowserBack(tabID: WorkspaceTab.ID?) -> Bool {
        guard let tabID else { return false }
        return fileBrowserBackHistory[tabID]?.isEmpty == false
    }

    func canNavigateFileBrowserForward(tabID: WorkspaceTab.ID?) -> Bool {
        guard let tabID else { return false }
        return fileBrowserForwardHistory[tabID]?.isEmpty == false
    }

    func navigateFileBrowserBack(tabID: WorkspaceTab.ID) {
        guard var backStack = fileBrowserBackHistory[tabID],
              !backStack.isEmpty
        else { return }

        let targetPath = backStack.removeLast()
        let currentPath = currentFileBrowserPath(for: tabID)
        if currentPath != targetPath {
            fileBrowserForwardHistory[tabID] = Self.historyStack(
                fileBrowserForwardHistory[tabID] ?? [],
                appending: currentPath
            )
        }
        fileBrowserBackHistory[tabID] = backStack
        setFileBrowserPath(targetPath, for: tabID, recordingHistory: false)
    }

    func navigateFileBrowserForward(tabID: WorkspaceTab.ID) {
        guard var forwardStack = fileBrowserForwardHistory[tabID],
              !forwardStack.isEmpty
        else { return }

        let targetPath = forwardStack.removeLast()
        let currentPath = currentFileBrowserPath(for: tabID)
        if currentPath != targetPath {
            fileBrowserBackHistory[tabID] = Self.historyStack(
                fileBrowserBackHistory[tabID] ?? [],
                appending: currentPath
            )
        }
        fileBrowserForwardHistory[tabID] = forwardStack
        setFileBrowserPath(targetPath, for: tabID, recordingHistory: false)
    }

    private func setFileBrowserPath(_ path: String, for tabID: WorkspaceTab.ID, recordingHistory: Bool) {
        let trimmedPath: String
        if let tab = tabs.first(where: { $0.id == tabID }),
           let server = servers.first(where: { $0.id == tab.serverID }) {
            let basePath = currentFileBrowserPath(for: tabID)
            trimmedPath = normalizedRemoteBrowserPath(path, server: server, currentPath: basePath)
        } else {
            trimmedPath = Self.normalizedRemotePath(path)
        }
        guard !trimmedPath.isEmpty else { return }
        let currentPath = currentFileBrowserPath(for: tabID)
        if recordingHistory && !currentPath.isEmpty && currentPath != trimmedPath {
            fileBrowserBackHistory[tabID] = Self.historyStack(
                fileBrowserBackHistory[tabID] ?? [],
                appending: currentPath
            )
            fileBrowserForwardHistory[tabID] = []
        }
        setFileBrowserPathValue(trimmedPath, for: tabID)
        refreshFileBrowser(tabID: tabID)
    }

    func changeDirectory(_ path: String, in tabID: WorkspaceTab.ID) {
        let rawPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawPath.isEmpty,
              let tab = tabs.first(where: { $0.id == tabID }),
              tab.kind == .terminal,
              let server = servers.first(where: { $0.id == tab.serverID })
        else { return }
        if let displayPath = Self.resolvedDirectoryPath(rawPath, currentPath: terminalWorkingDirectory(for: tabID, server: server.id), server: server) {
            setTerminalWorkingDirectoryValue(displayPath, for: tabID)
        }
        runTerminalCommand("cd \(Self.shellEscaped(rawPath))", in: tabID)
    }

    func setTerminalWorkingDirectory(_ path: String, for tabID: WorkspaceTab.ID) {
        guard let tab = tabs.first(where: { $0.id == tabID }),
              let server = servers.first(where: { $0.id == tab.serverID }),
              let sanitizedPath = Self.sanitizedTerminalDirectory(path, server: server)
        else { return }

        let currentPath = terminalWorkingDirectories[tabID]
            .flatMap { Self.sanitizedTerminalDirectory($0, server: server) } ?? Self.homePath(for: server)
        if sanitizedPath == "/",
           currentPath != "/" {
            return
        }

        setTerminalWorkingDirectoryValue(sanitizedPath, for: tabID)
    }

    func sendTerminalInput(_ input: String, in tabID: WorkspaceTab.ID) {
        guard !input.isEmpty,
              let tab = tabs.first(where: { $0.id == tabID }),
              tab.kind == .terminal,
              let server = servers.first(where: { $0.id == tab.serverID }),
              let session = terminalSessions[tabID],
              session.isRunning
        else { return }

        trackInteractiveTerminalInput(input, tabID: tabID, server: server)
        session.send(input)
    }

    func sendTerminalData(_ data: Data, in tabID: WorkspaceTab.ID) {
        guard !data.isEmpty,
              let tab = tabs.first(where: { $0.id == tabID }),
              tab.kind == .terminal,
              let server = servers.first(where: { $0.id == tab.serverID }),
              let session = terminalSessions[tabID],
              session.isRunning
        else { return }

        let input = String(decoding: data, as: UTF8.self)
        trackInteractiveTerminalInput(input, tabID: tabID, server: server)
        session.send(data)
    }

    func resizeTerminal(tabID: WorkspaceTab.ID, columns: Int, rows: Int) {
        terminalSessions[tabID]?.resize(columns: columns, rows: rows)
    }

    func openFilesForPath(_ path: String, serverID: ServerProfile.ID) {
        guard let server = servers.first(where: { $0.id == serverID }) else { return }
        let trimmedPath = normalizedRemoteBrowserPath(path, server: server, currentPath: preferredFileBrowserPath(for: server))
        guard !trimmedPath.isEmpty else { return }

        if let selectedTab,
           selectedTab.kind == .files,
           selectedTab.serverID == serverID {
            setFileBrowserPath(trimmedPath, for: selectedTab.id)
            return
        }

        guard let tab = createTab(for: serverID, kind: .files, in: activePaneID, select: true) else { return }
        setFileBrowserPath(trimmedPath, for: tab.id)
    }

    private func preferredFileBrowserPath(for server: ServerProfile) -> String {
        if let activeTab = selectedTab(in: activePaneID),
           activeTab.serverID == server.id {
            switch activeTab.kind {
            case .terminal:
                return terminalWorkingDirectory(for: activeTab.id, server: server.id)
            case .files:
                return fileBrowserPath(for: activeTab.id, server: server.id)
            case .monitor:
                break
            }
        }

        if let selectedTab,
           selectedTab.serverID == server.id {
            switch selectedTab.kind {
            case .terminal:
                return terminalWorkingDirectory(for: selectedTab.id, server: server.id)
            case .files:
                return fileBrowserPath(for: selectedTab.id, server: server.id)
            case .monitor:
                break
            }
        }

        return Self.homePath(for: server)
    }

    private func normalizedRemoteBrowserPath(_ path: String, server: ServerProfile, currentPath: String? = nil) -> String {
        let basePath = currentPath.flatMap { Self.sanitizedTerminalDirectory($0, server: server) } ?? Self.homePath(for: server)

        let cleanedPath = Self.sanitizedTerminalText(path)
            .split(separator: "\n", omittingEmptySubsequences: true)
            .last
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? path

        if let url = URL(string: cleanedPath),
           url.scheme == "file",
           !url.path.isEmpty {
            return Self.normalizedRemotePath(url.path)
        }

        if let absolutePath = Self.leadingAbsolutePath(from: cleanedPath, server: server) {
            return Self.normalizedRemotePath(absolutePath)
        }

        if let promptPath = Self.promptDirectory(from: cleanedPath, server: server) {
            return Self.normalizedRemotePath(promptPath)
        }

        guard !cleanedPath.contains("\u{1B}"),
              !cleanedPath.contains("\(server.username)@"),
              !cleanedPath.contains("[00m"),
              !cleanedPath.contains("[01;")
        else {
            return Self.sanitizedTerminalDirectory(path, server: server) ?? ""
        }

        if let resolvedPath = Self.resolvedDirectoryPath(
            cleanedPath,
            currentPath: basePath,
            server: server
        ) {
            return Self.normalizedRemotePath(resolvedPath)
        }

        return Self.normalizedRemotePath(cleanedPath)
    }

    func retargetTab(_ tabID: WorkspaceTab.ID, to serverID: ServerProfile.ID) {
        guard let server = servers.first(where: { $0.id == serverID }),
              let index = tabs.firstIndex(where: { $0.id == tabID })
        else { return }

        let kind = tabs[index].kind
        if kind == .terminal {
            stopTerminalSession(for: tabID)
            terminalLogs.removeValue(forKey: tabID)
            terminalRawOutputs.removeValue(forKey: tabID)
            terminalOutputData.removeValue(forKey: tabID)
            terminalWorkingDirectories[tabID] = Self.homePath(for: server)
        }
        if kind == .files {
            fileBrowserPaths[tabID] = Self.homePath(for: server)
            clearFileBrowserHistory(for: tabID)
            remoteFileItems.removeValue(forKey: tabID)
            fileBrowserErrors.removeValue(forKey: tabID)
        }

        tabs[index].serverID = serverID
        selectedServerID = serverID
        selectedSidebarItem = .server(serverID)
        refreshServerConnectionState(serverID)

        if shouldAutoConnectTabs(for: serverID) {
            if kind == .terminal {
                connect(tabID: tabID, requestServerConnection: false)
            } else if kind == .files {
                refreshFileBrowser(tabID: tabID)
            }
        } else if kind == .files {
            markFileBrowserDisconnected(tabID: tabID)
        }
    }

    func remoteFiles(for tabID: WorkspaceTab.ID, server: ServerProfile) -> [RemoteFileItem] {
        if let files = remoteFileItems[tabID] {
            return files
        }
        return []
    }

    func fileBrowserError(for tabID: WorkspaceTab.ID) -> String? {
        fileBrowserErrors[tabID]
    }

    func clearFileBrowserSelectionRequest(tabID: WorkspaceTab.ID) {
        fileBrowserSelectionRequests.removeValue(forKey: tabID)
    }

    private func shouldAutoConnectTabs(for serverID: ServerProfile.ID) -> Bool {
        serverConnectionRequests.contains(serverID) || hasRunningTerminalSession(for: serverID)
    }

    private func hasRunningTerminalSession(for serverID: ServerProfile.ID) -> Bool {
        tabs.contains { tab in
            tab.serverID == serverID &&
                tab.kind == .terminal &&
                terminalSessions[tab.id]?.isRunning == true
        }
    }

    private func refreshOpenFileBrowsers(for serverID: ServerProfile.ID) {
        for tab in tabs where tab.serverID == serverID && tab.kind == .files {
            refreshFileBrowser(tabID: tab.id)
        }
    }

    private func markFileBrowserDisconnected(tabID: WorkspaceTab.ID) {
        remoteFileItems[tabID] = []
        fileBrowserErrors[tabID] = "Server disconnected. Click Connect to browse remote files."
    }

    private func applyFileBrowserCache(_ entry: RemoteDirectoryCacheEntry, to tabID: WorkspaceTab.ID) {
        remoteFileItems[tabID] = entry.items
        if let error = entry.error {
            fileBrowserErrors[tabID] = error
        } else {
            fileBrowserErrors.removeValue(forKey: tabID)
        }
    }

    private func applyFileBrowserCache(_ entry: RemoteDirectoryCacheEntry, toTabsMatching cacheKey: RemoteDirectoryCacheKey) {
        for tab in tabs where tab.kind == .files && tab.serverID == cacheKey.serverID {
            let tabPath = Self.normalizedRemotePath(fileBrowserPath(for: tab.id, server: tab.serverID))
            guard tabPath == cacheKey.path else { continue }
            applyFileBrowserCache(entry, to: tab.id)
        }
    }

    func loadFileBrowser(tabID: WorkspaceTab.ID) {
        refreshFileBrowser(tabID: tabID, force: false)
    }

    func refreshFileBrowser(tabID: WorkspaceTab.ID) {
        refreshFileBrowser(tabID: tabID, force: true)
    }

    private func refreshFileBrowser(tabID: WorkspaceTab.ID, force: Bool) {
        guard let tab = tabs.first(where: { $0.id == tabID }),
              tab.kind == .files,
              let server = servers.first(where: { $0.id == tab.serverID })
        else { return }
        guard shouldAutoConnectTabs(for: server.id) else {
            markFileBrowserDisconnected(tabID: tabID)
            return
        }

        let path = Self.normalizedRemotePath(fileBrowserPath(for: tabID, server: server.id))
        let cacheKey = RemoteDirectoryCacheKey(serverID: server.id, path: path)
        let cachedEntry = remoteDirectoryCache[cacheKey]
        if let cachedEntry {
            applyFileBrowserCache(cachedEntry, to: tabID)
        } else {
            remoteFileItems[tabID] = []
            fileBrowserErrors[tabID] = "Loading remote directory \(path)..."
        }
        if !force,
           let cachedEntry,
           Date().timeIntervalSince(cachedEntry.refreshedAt) < fileBrowserRefreshIntervalSeconds {
            return
        }
        guard !remoteDirectoryRefreshInFlight.contains(cacheKey) else { return }

        remoteDirectoryRefreshInFlight.insert(cacheKey)
        fileBrowserErrors.removeValue(forKey: tabID)
        let client = sshClient
        let password = passwordIfAvailable(for: server)

        Task {
            do {
                let result = try await client.runCommand(Self.remoteFileListCommand(for: path), on: server, password: password)
                await MainActor.run {
                    self.remoteDirectoryRefreshInFlight.remove(cacheKey)
                    guard self.shouldAutoConnectTabs(for: server.id) else {
                        if self.tabs.contains(where: { $0.id == tabID }) {
                            self.markFileBrowserDisconnected(tabID: tabID)
                        }
                        return
                    }
                    let refreshedAt = Date()
                    if result.succeeded {
                        self.fileServiceReadyServers.insert(server.id)
                        self.remoteDirectoryPreparationRetries.removeValue(forKey: cacheKey)
                        self.remoteDirectoryTransientRetries.removeValue(forKey: cacheKey)
                        let entry = RemoteDirectoryCacheEntry(
                            items: Self.parseRemoteListing(result.output, basePath: path),
                            error: nil,
                            refreshedAt: refreshedAt
                        )
                        self.remoteDirectoryCache[cacheKey] = entry
                        self.applyFileBrowserCache(entry, toTabsMatching: cacheKey)
                        self.markServerReachable(server.id, latencyMilliseconds: result.latencyMilliseconds)
                    } else {
                        if Self.isFileServicePreparationFailure(result),
                           !self.fileServiceReadyServers.contains(server.id) {
                            let retryCount = (self.remoteDirectoryPreparationRetries[cacheKey] ?? 0) + 1
                            self.remoteDirectoryPreparationRetries[cacheKey] = retryCount

                            if retryCount <= Self.fileServiceMaxPreparationRetries {
                                let entry = RemoteDirectoryCacheEntry(
                                    items: cachedEntry?.items ?? [],
                                    error: Self.fileServicePreparationMessage(path: path, retryCount: retryCount),
                                    refreshedAt: refreshedAt
                                )
                                self.remoteDirectoryCache[cacheKey] = entry
                                self.applyFileBrowserCache(entry, toTabsMatching: cacheKey)
                                self.scheduleFileBrowserRetry(
                                    cacheKey: cacheKey,
                                    preferredTabID: tabID,
                                    retryCount: retryCount
                                )
                            } else {
                                let entry = RemoteDirectoryCacheEntry(
                                    items: cachedEntry?.items ?? [],
                                    error: Self.fileServiceFinalFailureMessage(result: result, path: path),
                                    refreshedAt: refreshedAt
                                )
                                self.remoteDirectoryCache[cacheKey] = entry
                                self.applyFileBrowserCache(entry, toTabsMatching: cacheKey)
                            }
                        } else if Self.isTransientRemoteFileListFailure(result) {
                            self.remoteDirectoryPreparationRetries.removeValue(forKey: cacheKey)
                            let retainedItems = cachedEntry?.items ?? self.remoteFileItems[tabID] ?? []
                            let retryCount = (self.remoteDirectoryTransientRetries[cacheKey] ?? 0) + 1
                            self.remoteDirectoryTransientRetries[cacheKey] = retryCount

                            if retryCount <= Self.fileBrowserTransientMaxRetries {
                                let entry = RemoteDirectoryCacheEntry(
                                    items: retainedItems,
                                    error: retainedItems.isEmpty ? Self.fileBrowserTransientMessage(path: path, retryCount: retryCount) : nil,
                                    refreshedAt: refreshedAt
                                )
                                self.remoteDirectoryCache[cacheKey] = entry
                                self.applyFileBrowserCache(entry, toTabsMatching: cacheKey)
                                self.scheduleFileBrowserRetry(
                                    cacheKey: cacheKey,
                                    preferredTabID: tabID,
                                    retryCount: retryCount
                                )
                            } else {
                                let entry = RemoteDirectoryCacheEntry(
                                    items: retainedItems,
                                    error: retainedItems.isEmpty ? Self.remoteFileListDiagnosticMessage(result: result, path: path, parsedItemCount: 0) : nil,
                                    refreshedAt: refreshedAt
                                )
                                self.remoteDirectoryCache[cacheKey] = entry
                                self.applyFileBrowserCache(entry, toTabsMatching: cacheKey)
                            }
                        } else {
                            self.remoteDirectoryPreparationRetries.removeValue(forKey: cacheKey)
                            self.remoteDirectoryTransientRetries.removeValue(forKey: cacheKey)
                            let parsedItems = Self.parseRemoteListing(result.output, basePath: path)
                            let message = Self.remoteFileListDiagnosticMessage(
                                result: result,
                                path: path,
                                parsedItemCount: parsedItems.count
                            )
                            let entry = RemoteDirectoryCacheEntry(
                                items: cachedEntry?.items ?? [],
                                error: message,
                                refreshedAt: refreshedAt
                            )
                            self.remoteDirectoryCache[cacheKey] = entry
                            self.applyFileBrowserCache(entry, toTabsMatching: cacheKey)
                        }
                    }
                    self.appendDebugLog(
                        level: result.succeeded ? .info : .warning,
                        category: "Files",
                        message: self.debugMessage(for: result)
                    )
                }
            } catch {
                await MainActor.run {
                    self.remoteDirectoryRefreshInFlight.remove(cacheKey)
                    guard self.shouldAutoConnectTabs(for: server.id) else {
                        if self.tabs.contains(where: { $0.id == tabID }) {
                            self.markFileBrowserDisconnected(tabID: tabID)
                        }
                        return
                    }
                    let retainedItems = cachedEntry?.items ?? self.remoteFileItems[tabID] ?? []
                    let entry = RemoteDirectoryCacheEntry(
                        items: retainedItems,
                        error: retainedItems.isEmpty ? error.localizedDescription : nil,
                        refreshedAt: Date()
                    )
                    self.remoteDirectoryCache[cacheKey] = entry
                    self.applyFileBrowserCache(entry, toTabsMatching: cacheKey)
                    self.appendDebugLog(level: .error, category: "Files", message: error.localizedDescription)
                }
            }
        }
    }

    private func scheduleFileBrowserRetry(
        cacheKey: RemoteDirectoryCacheKey,
        preferredTabID: WorkspaceTab.ID,
        retryCount: Int
    ) {
        let delay = min(1.0 + Double(retryCount) * 0.6, 4.0)

        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self,
                  self.shouldAutoConnectTabs(for: cacheKey.serverID),
                  !self.remoteDirectoryRefreshInFlight.contains(cacheKey)
            else { return }

            if self.tabs.contains(where: { $0.id == preferredTabID && $0.kind == .files }) {
                self.refreshFileBrowser(tabID: preferredTabID)
                return
            }

            if let fallbackTab = self.tabs.first(where: { tab in
                guard tab.kind == .files,
                      tab.serverID == cacheKey.serverID
                else { return false }
                let tabPath = Self.normalizedRemotePath(self.fileBrowserPath(for: tab.id, server: tab.serverID))
                return tabPath == cacheKey.path
            }) {
                self.refreshFileBrowser(tabID: fallbackTab.id)
            }
        }
    }

    func navigateFileBrowserUp(tabID: WorkspaceTab.ID) {
        guard let tab = tabs.first(where: { $0.id == tabID }),
              let server = servers.first(where: { $0.id == tab.serverID })
        else { return }
        let currentPath = fileBrowserPath(for: tabID, server: server.id)
        let parentPath = URL(fileURLWithPath: currentPath)
            .deletingLastPathComponent()
            .standardizedFileURL
            .path
        setFileBrowserPath(parentPath.isEmpty ? "/" : parentPath, for: tabID)
    }

    func openRemoteDirectory(_ path: String, in tabID: WorkspaceTab.ID) {
        setFileBrowserPath(path, for: tabID)
    }

    func createRemoteFolder(tabID: WorkspaceTab.ID) {
        guard let context = fileBrowserContext(tabID: tabID) else { return }
        let name = Self.uniqueName(baseName: "New Folder", fileExtension: nil, existingNames: context.existingNames)
        let targetPath = Self.joinedRemotePath(context.path, name)
        let command = "mkdir \(Self.shellEscaped(targetPath))"
        runRemoteFileMutation(
            command,
            tabID: tabID,
            server: context.server,
            refreshPath: context.path,
            selectionPath: targetPath,
            pendingMessage: "Creating folder \(name)...",
            successMessage: "Created folder \(targetPath).",
            failurePrefix: "Unable to create folder"
        )
    }

    func createRemoteTextFile(tabID: WorkspaceTab.ID) {
        guard let context = fileBrowserContext(tabID: tabID) else { return }
        let name = Self.uniqueName(baseName: "New File", fileExtension: "txt", existingNames: context.existingNames)
        let targetPath = Self.joinedRemotePath(context.path, name)
        let command = ": > \(Self.shellEscaped(targetPath))"
        runRemoteFileMutation(
            command,
            tabID: tabID,
            server: context.server,
            refreshPath: context.path,
            selectionPath: targetPath,
            pendingMessage: "Creating text file \(name)...",
            successMessage: "Created text file \(targetPath).",
            failurePrefix: "Unable to create text file"
        )
    }

    func deleteRemoteItem(_ item: RemoteFileItem, tabID: WorkspaceTab.ID) {
        guard let context = fileBrowserContext(tabID: tabID),
              item.path != "/"
        else { return }

        let command = "rm -rf -- \(Self.shellEscaped(item.path))"
        runRemoteFileMutation(
            command,
            tabID: tabID,
            server: context.server,
            refreshPath: context.path,
            pendingMessage: "Deleting \(item.name)...",
            successMessage: "Deleted \(item.path).",
            failurePrefix: "Unable to delete \(item.name)"
        )
    }

    func renameRemoteItem(_ item: RemoteFileItem, to newName: String, tabID: WorkspaceTab.ID) {
        guard let context = fileBrowserContext(tabID: tabID),
              item.path != "/"
        else { return }

        let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty,
              !trimmedName.contains("/"),
              !trimmedName.contains("\u{0}")
        else {
            fileBrowserErrors[tabID] = "Rename failed: enter a valid file or folder name."
            return
        }

        guard trimmedName != item.name else { return }
        if context.existingNames.contains(trimmedName) {
            fileBrowserErrors[tabID] = "Rename failed: \(trimmedName) already exists."
            return
        }

        let targetPath = Self.joinedRemotePath(context.path, trimmedName)
        let command = """
        if [ -e \(Self.shellEscaped(targetPath)) ]; then printf 'Target already exists: %s\\n' \(Self.shellEscaped(targetPath)) >&2; exit 1; fi; mv -- \(Self.shellEscaped(item.path)) \(Self.shellEscaped(targetPath))
        """
        runRemoteFileMutation(
            command,
            tabID: tabID,
            server: context.server,
            refreshPath: context.path,
            selectionPath: targetPath,
            pendingMessage: "Renaming \(item.name)...",
            successMessage: "Renamed \(item.path) to \(targetPath).",
            failurePrefix: "Unable to rename \(item.name)"
        )
    }

    func moveRemoteItems(_ sourcePaths: [RemoteFileItem.ID], into targetDirectory: RemoteFileItem.ID, tabID: WorkspaceTab.ID) {
        guard let context = fileBrowserContext(tabID: tabID) else { return }

        let targetPath = Self.normalizedRemotePath(targetDirectory)
        let normalizedSources = Array(Set(sourcePaths.map(Self.normalizedRemotePath)))
            .filter { !$0.isEmpty && $0 != "/" }
            .sorted()
        guard !normalizedSources.isEmpty,
              !targetPath.isEmpty
        else { return }

        if normalizedSources.contains(where: { sourcePath in
            sourcePath == targetPath || targetPath.hasPrefix(sourcePath + "/")
        }) {
            fileBrowserErrors[tabID] = "Cannot move a folder into itself or one of its children."
            return
        }

        let sources = normalizedSources.map(Self.shellEscaped).joined(separator: " ")
        let command = "mv -- \(sources) \(Self.shellEscaped(targetPath))"
        let itemCount = normalizedSources.count
        runRemoteFileMutation(
            command,
            tabID: tabID,
            server: context.server,
            refreshPath: context.path,
            selectionPath: targetPath,
            pendingMessage: "Moving \(itemCount) item\(itemCount == 1 ? "" : "s")...",
            successMessage: "Moved \(itemCount) item\(itemCount == 1 ? "" : "s") into \(targetPath).",
            failurePrefix: "Unable to move remote item"
        )
    }

    private func refreshStaleFileBrowsers() {
        let now = Date()
        for tab in tabs where tab.kind == .files {
            guard shouldAutoConnectTabs(for: tab.serverID) else { continue }
            guard !hasActiveFileTransfer(for: tab.serverID) else { continue }
            let path = Self.normalizedRemotePath(fileBrowserPath(for: tab.id, server: tab.serverID))
            let cacheKey = RemoteDirectoryCacheKey(serverID: tab.serverID, path: path)
            if let cachedEntry = remoteDirectoryCache[cacheKey],
               now.timeIntervalSince(cachedEntry.refreshedAt) < fileBrowserRefreshIntervalSeconds {
                continue
            }
            refreshFileBrowser(tabID: tab.id, force: false)
        }
    }

    func noteFinderUpload(localPaths: [String], to remotePath: String, tabID: WorkspaceTab.ID?) {
        guard !localPaths.isEmpty,
              let server = fileTransferServer(tabID: tabID)
        else { return }
        let names = localPaths.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ", ")
        appendDebugLog(level: .info, category: "Files", message: "Upload requested to \(remotePath): \(names)")
        for path in localPaths {
            let fileName = URL(fileURLWithPath: path).lastPathComponent
            startFileTransfer(
                direction: .upload,
                fileName: fileName,
                sourcePath: path,
                destinationPath: Self.joinedRemotePath(remotePath, fileName),
                server: server,
                isDirectory: Self.isLocalDirectory(path),
                tabID: tabID
            )
        }
    }

    func noteFinderDownload(item: RemoteFileItem, to localPath: String, tabID: WorkspaceTab.ID?) {
        guard let server = fileTransferServer(tabID: tabID) else { return }
        appendDebugLog(level: .info, category: "Files", message: "Download requested from \(item.path) to \(localPath).")
        startFileTransfer(
            direction: .download,
            fileName: item.name,
            sourcePath: item.path,
            destinationPath: localPath,
            server: server,
            isDirectory: item.isDirectory,
            tabID: nil
        )
    }

    func noteFinderDownloadArchive(item: RemoteFileItem, to localPath: String, tabID: WorkspaceTab.ID?) {
        guard item.isDirectory,
              let server = fileTransferServer(tabID: tabID)
        else {
            noteFinderDownload(item: item, to: localPath, tabID: tabID)
            return
        }

        let archiveName = Self.archiveFileName(for: item.name)
        let remoteArchivePath = "/tmp/sshell-\(UUID().uuidString)-\(archiveName)"
        let archiveCommand = Self.remoteArchiveCommand(
            directoryPath: item.path,
            archivePath: remoteArchivePath
        )
        let password = passwordIfAvailable(for: server)
        let client = sshClient

        appendDebugLog(level: .info, category: "Files", message: "Archive download requested from \(item.path) to \(localPath).")

        Task {
            do {
                let result = try await client.runCommand(archiveCommand, on: server, password: password)
                await MainActor.run {
                    self.appendDebugLog(
                        level: result.succeeded ? .info : .error,
                        category: "Files",
                        message: self.debugMessage(for: result)
                    )

                    guard result.succeeded else {
                        self.fileTransfers.append(FileTransferProgress(
                            id: UUID(),
                            direction: .download,
                            fileName: archiveName,
                            sourcePath: item.path,
                            destinationPath: localPath,
                            progress: 0,
                            speedText: "--",
                            etaText: "Failed",
                            isActive: false,
                            errorMessage: Self.archiveCreationMessage(result: result, path: item.path)
                        ))
                        return
                    }

                    self.startFileTransfer(
                        direction: .download,
                        fileName: archiveName,
                        sourcePath: remoteArchivePath,
                        destinationPath: localPath,
                        server: server,
                        isDirectory: false,
                        tabID: nil,
                        onFinish: { _ in
                            Task {
                                _ = try? await client.runCommand("rm -f \(Self.shellEscaped(remoteArchivePath))", on: server, password: password)
                            }
                        }
                    )
                }
            } catch {
                await MainActor.run {
                    self.appendDebugLog(level: .error, category: "Files", message: "Archive download failed for \(item.name): \(error.localizedDescription)")
                    self.fileTransfers.append(FileTransferProgress(
                        id: UUID(),
                        direction: .download,
                        fileName: archiveName,
                        sourcePath: item.path,
                        destinationPath: localPath,
                        progress: 0,
                        speedText: "--",
                        etaText: "Failed",
                        isActive: false,
                        errorMessage: error.localizedDescription
                    ))
                }
            }
        }
    }

    var activeFileTransfers: [FileTransferProgress] {
        fileTransfers.filter(\.isActive)
    }

    func cancelFileTransfer(_ id: FileTransferProgress.ID) {
        guard let index = fileTransfers.firstIndex(where: { $0.id == id }) else { return }
        if let handle = fileTransferProcesses[id],
           handle.process.isRunning {
            handle.process.terminate()
        }
        fileTransferProcesses.removeValue(forKey: id)
        fileTransferServers.removeValue(forKey: id)
        fileTransfers[index].isActive = false
        fileTransfers[index].speedText = "--"
        fileTransfers[index].etaText = "Stopped"
        appendDebugLog(level: .info, category: "Files", message: "Stopped transfer: \(fileTransfers[index].fileName).")
    }

    private func fileTransferServer(tabID: WorkspaceTab.ID?) -> ServerProfile? {
        if let tabID,
           let tab = tabs.first(where: { $0.id == tabID }),
           let server = servers.first(where: { $0.id == tab.serverID }) {
            return server
        }
        if let selectedServerID {
            return servers.first { $0.id == selectedServerID }
        }
        return nil
    }

    private func startFileTransfer(
        direction: FileTransferDirection,
        fileName: String,
        sourcePath: String,
        destinationPath: String,
        server: ServerProfile,
        isDirectory: Bool,
        tabID: WorkspaceTab.ID?,
        onFinish: ((Bool) -> Void)? = nil
    ) {
        let id = UUID()
        let transfer = FileTransferProgress(
            id: id,
            direction: direction,
            fileName: fileName,
            sourcePath: sourcePath,
            destinationPath: destinationPath,
            progress: 0.02,
            speedText: "--",
            etaText: "Starting",
            isActive: true,
            errorMessage: nil
        )
        fileTransfers.append(transfer)
        fileTransferServers[id] = server.id

        let request = SCPTransferRequest(
            direction: direction,
            server: server,
            sourcePath: sourcePath,
            destinationPath: destinationPath,
            isDirectory: isDirectory
        )
        let password = passwordIfAvailable(for: server)
        let client = scpTransferClient

        Task {
            let maxAttempts = 3
            var lastError: Error?

            for attempt in 1...maxAttempts {
                let shouldContinue = await MainActor.run {
                    self.fileTransfers.first(where: { $0.id == id })?.isActive == true
                }
                guard shouldContinue else { return }

                if attempt > 1 {
                    await MainActor.run {
                        guard let index = self.fileTransfers.firstIndex(where: { $0.id == id }),
                              self.fileTransfers[index].isActive
                        else { return }
                        self.fileTransfers[index].speedText = "--"
                        self.fileTransfers[index].etaText = "Retrying \(attempt)/\(maxAttempts)"
                        self.fileTransfers[index].errorMessage = nil
                    }
                }

                do {
                    try await client.transfer(
                        request,
                        password: password,
                        onProcessStarted: { process in
                            let handle = FileTransferProcessHandle(process: process)
                            DispatchQueue.main.async {
                                self.fileTransferProcesses[id] = handle
                            }
                        },
                        onProgress: { update in
                            DispatchQueue.main.async {
                                guard let index = self.fileTransfers.firstIndex(where: { $0.id == id }),
                                      self.fileTransfers[index].isActive
                                else { return }
                                if let progress = update.progress {
                                    self.fileTransfers[index].progress = progress
                                }
                                if let speedText = update.speedText {
                                    self.fileTransfers[index].speedText = speedText
                                }
                                if let etaText = update.etaText {
                                    self.fileTransfers[index].etaText = etaText
                                }
                            }
                        }
                    )
                    await MainActor.run {
                        guard let index = self.fileTransfers.firstIndex(where: { $0.id == id }),
                              self.fileTransfers[index].isActive
                        else { return }
                        self.fileTransferProcesses.removeValue(forKey: id)
                        self.fileTransferServers.removeValue(forKey: id)
                        self.fileTransfers[index].progress = 1
                        self.fileTransfers[index].speedText = "Complete"
                        self.fileTransfers[index].etaText = "Done"
                        self.fileTransfers[index].isActive = false
                        self.markServerReachable(server.id, latencyMilliseconds: nil)
                        self.appendDebugLog(level: .info, category: "Files", message: "\(direction.rawValue) finished: \(fileName).")
                        if direction == .upload, let tabID {
                            self.refreshFileBrowser(tabID: tabID)
                        }
                        onFinish?(true)
                    }
                    return
                } catch {
                    lastError = error
                    await MainActor.run {
                        _ = self.fileTransferProcesses.removeValue(forKey: id)
                    }
                    guard Self.isRetryableFileTransferError(error),
                          attempt < maxAttempts
                    else {
                        break
                    }
                    try? await Task.sleep(nanoseconds: UInt64(Double(attempt) * 1_000_000_000))
                }
            }

            let errorDescription = Self.fileTransferUserMessage(lastError)
            let debugDescription = Self.fileTransferDebugMessage(lastError)
            await MainActor.run {
                self.fileTransferProcesses.removeValue(forKey: id)
                self.fileTransferServers.removeValue(forKey: id)
                guard let index = self.fileTransfers.firstIndex(where: { $0.id == id }) else { return }
                if self.fileTransfers[index].etaText == "Stopped" {
                    onFinish?(false)
                    return
                }
                self.fileTransfers[index].isActive = false
                self.fileTransfers[index].speedText = "--"
                self.fileTransfers[index].etaText = "Failed"
                self.fileTransfers[index].errorMessage = errorDescription
                self.appendDebugLog(level: .error, category: "Files", message: "\(direction.rawValue) failed for \(fileName): \(debugDescription)")
                onFinish?(false)
            }
        }
    }

    private func hasActiveFileTransfer(for serverID: ServerProfile.ID) -> Bool {
        fileTransfers.contains { transfer in
            transfer.isActive && fileTransferServers[transfer.id] == serverID
        }
    }

    private static func isRetryableFileTransferError(_ error: Error) -> Bool {
        let message = error.localizedDescription.lowercased()
        return message.contains("connection closed") ||
            message.contains("connection reset") ||
            message.contains("broken pipe") ||
            message.contains("operation timed out") ||
            message.contains("connection timed out")
    }

    private static func fileTransferUserMessage(_ error: Error?) -> String {
        error?.localizedDescription ?? "Unknown transfer error."
    }

    private static func fileTransferDebugMessage(_ error: Error?) -> String {
        guard let error else { return "Unknown transfer error." }
        if let transferError = error as? SCPTransferError,
           case .commandFailed(let command, let output, let exitCode) = transferError {
            return """
            Command: \(command)
            Exit code: \(exitCode)
            \(output)
            """
        }
        return error.localizedDescription
    }

    private static func isLocalDirectory(_ path: String) -> Bool {
        var isDirectory = ObjCBool(false)
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    private func fileBrowserContext(tabID: WorkspaceTab.ID) -> FileBrowserContext? {
        guard let tab = tabs.first(where: { $0.id == tabID }),
              tab.kind == .files,
              let server = servers.first(where: { $0.id == tab.serverID })
        else { return nil }
        let path = Self.normalizedRemotePath(fileBrowserPath(for: tabID, server: server.id))
        let existingNames = Set((remoteFileItems[tabID] ?? []).map(\.name))
        return FileBrowserContext(tab: tab, server: server, path: path, existingNames: existingNames)
    }

    private func runRemoteFileMutation(
        _ command: String,
        tabID: WorkspaceTab.ID?,
        server: ServerProfile,
        refreshPath: String,
        selectionPath: RemoteFileItem.ID? = nil,
        pendingMessage: String,
        successMessage: String,
        failurePrefix: String
    ) {
        guard shouldAutoConnectTabs(for: server.id) else {
            if let tabID {
                markFileBrowserDisconnected(tabID: tabID)
            }
            return
        }

        if let tabID {
            fileBrowserErrors[tabID] = pendingMessage
        }
        let client = sshClient
        let password = passwordIfAvailable(for: server)

        Task {
            do {
                let result = try await client.runCommand(command, on: server, password: password)
                await MainActor.run {
                    self.appendDebugLog(
                        level: result.succeeded ? .info : .error,
                        category: "Files",
                        message: self.debugMessage(for: result)
                    )
                    guard result.succeeded else {
                        if let tabID {
                            let details = result.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                            self.fileBrowserErrors[tabID] = details.isEmpty ? "\(failurePrefix). SSH exit code: \(result.exitCode)." : "\(failurePrefix): \(details)"
                        }
                        return
                    }

                    self.markServerReachable(server.id, latencyMilliseconds: result.latencyMilliseconds)
                    if let tabID {
                        self.fileBrowserErrors.removeValue(forKey: tabID)
                        if let selectionPath {
                            self.fileBrowserSelectionRequests[tabID] = selectionPath
                        }
                        let cacheKey = RemoteDirectoryCacheKey(serverID: server.id, path: Self.normalizedRemotePath(refreshPath))
                        self.remoteDirectoryCache.removeValue(forKey: cacheKey)
                        self.remoteDirectoryRefreshInFlight.remove(cacheKey)
                        self.refreshFileBrowser(tabID: tabID)
                    }
                    self.appendDebugLog(level: .info, category: "Files", message: successMessage)
                }
            } catch {
                await MainActor.run {
                    if let tabID {
                        self.fileBrowserErrors[tabID] = "\(failurePrefix): \(error.localizedDescription)"
                    }
                    self.appendDebugLog(level: .error, category: "Files", message: "\(failurePrefix): \(error.localizedDescription)")
                }
            }
        }
    }

    private static func uniqueName(baseName: String, fileExtension: String?, existingNames: Set<String>) -> String {
        let firstName = fileExtension.map { "\(baseName).\($0)" } ?? baseName
        guard existingNames.contains(firstName) else { return firstName }
        for index in 2...999 {
            let candidate = fileExtension.map { "\(baseName) \(index).\($0)" } ?? "\(baseName) \(index)"
            if !existingNames.contains(candidate) {
                return candidate
            }
        }
        return fileExtension.map { "\(baseName) \(UUID().uuidString.prefix(8)).\($0)" } ?? "\(baseName) \(UUID().uuidString.prefix(8))"
    }

    private static func clipboardPathEntries(from text: String) -> [String] {
        text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func looksLikeRemotePath(_ path: String) -> Bool {
        path.hasPrefix("/") || path.hasPrefix("~/")
    }

    private static func remoteCopyCommand(sources: [String], targetDirectory: String) -> String {
        let sourceLines = sources.map { "copy_one \(shellEscaped($0))" }.joined(separator: "\n")
        return """
        SSHELL_TARGET=\(shellEscaped(targetDirectory))
        if [ ! -d "$SSHELL_TARGET" ]; then
          printf 'SShell: target is not a directory: %s\\n' "$SSHELL_TARGET" >&2
          exit 2
        fi
        unique_dest() {
          dir=$1
          name=$2
          base=$name
          ext=
          case "$name" in
            .*)
              base=$name
              ext=
              ;;
            *.*)
              base=${name%.*}
              ext=.${name##*.}
              ;;
          esac
          candidate="$dir/$name"
          if [ ! -e "$candidate" ]; then
            printf '%s\\n' "$candidate"
            return 0
          fi
          i=2
          while true; do
            candidate="$dir/$base copy $i$ext"
            if [ ! -e "$candidate" ]; then
              printf '%s\\n' "$candidate"
              return 0
            fi
            i=$((i + 1))
          done
        }
        copy_one() {
          src=$1
          case "$src" in
            "~/"*)
              src="$HOME/${src#~/}"
              ;;
          esac
          if [ ! -e "$src" ]; then
            printf 'SShell: source does not exist: %s\\n' "$src" >&2
            return 1
          fi
          name=$(basename "$src")
          dest=$(unique_dest "$SSHELL_TARGET" "$name")
          cp -a "$src" "$dest"
          printf 'SSHELL_COPIED\\t%s\\t%s\\n' "$src" "$dest"
        }
        \(sourceLines)
        """
    }

    func pasteClipboard(intoRemoteDirectory remotePath: String, tabID: WorkspaceTab.ID?) {
        guard let text = ClipboardService.readString(),
              let server = fileTransferServer(tabID: tabID)
        else { return }

        let entries = Self.clipboardPathEntries(from: text)
        guard !entries.isEmpty else { return }
        let localPaths = entries.filter { FileManager.default.fileExists(atPath: $0) }
        let remoteSources = entries
            .filter { !FileManager.default.fileExists(atPath: $0) }
            .filter { Self.looksLikeRemotePath($0) }

        if !localPaths.isEmpty {
            noteFinderUpload(localPaths: localPaths, to: remotePath, tabID: tabID)
        }

        guard !remoteSources.isEmpty else {
            if localPaths.isEmpty, let tabID {
                fileBrowserErrors[tabID] = "Clipboard does not contain a local file path or remote absolute path."
            }
            return
        }

        let command = Self.remoteCopyCommand(sources: remoteSources, targetDirectory: remotePath)
        appendDebugLog(level: .info, category: "Files", message: "Remote paste requested into \(remotePath): \(remoteSources.joined(separator: ", "))")
        runRemoteFileMutation(
            command,
            tabID: tabID,
            server: server,
            refreshPath: remotePath,
            pendingMessage: "Copying \(remoteSources.count) remote item(s)...",
            successMessage: "Copied \(remoteSources.count) remote item(s) into \(remotePath).",
            failurePrefix: "Unable to paste remote item"
        )
    }

    func metrics(for server: ServerProfile) -> ServerMetricSnapshot {
        metricSnapshots[server.id] ?? Self.unknownMetrics
    }

    func metricError(for serverID: ServerProfile.ID) -> String? {
        metricErrors[serverID]
    }

    private func refreshMetricsForVisibleServers() {
        guard isInspectorVisible || selectedTab?.kind == .monitor else { return }
        guard let serverID = selectedServerID else { return }
        guard shouldAutoConnectTabs(for: serverID) else { return }
        refreshMetrics(for: serverID)
    }

    private func refreshMetrics(for serverID: ServerProfile.ID) {
        guard !metricRefreshInFlight.contains(serverID),
              !hasActiveFileTransfer(for: serverID),
              let server = servers.first(where: { $0.id == serverID })
        else { return }

        metricRefreshInFlight.insert(serverID)
        let client = sshClient
        let password = passwordIfAvailable(for: server)

        Task {
            do {
                let result = try await client.runCommand(Self.remoteMetricsCommand, on: server, password: password)
                await MainActor.run {
                    self.metricRefreshInFlight.remove(serverID)
                    guard self.shouldAutoConnectTabs(for: serverID) else { return }
                    let snapshot = Self.parseMetricSnapshot(result.output) ?? Self.parseMetricSnapshot(result.combinedOutput)
                    if result.succeeded,
                       let snapshot {
                        self.metricSnapshots[serverID] = snapshot
                        self.metricErrors.removeValue(forKey: serverID)
                        self.markServerReachable(serverID, latencyMilliseconds: result.latencyMilliseconds)
                    } else {
                        let combinedOutput = result.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                        if combinedOutput.isEmpty,
                           self.metricSnapshots[serverID] != nil,
                           self.hasRecentSuccessfulProbe(serverID) {
                            self.metricErrors.removeValue(forKey: serverID)
                        } else {
                            self.metricErrors[serverID] = combinedOutput.isEmpty
                                ? "Unable to read remote metrics."
                                : combinedOutput
                        }
                        self.updateServer(serverID) { server in
                            if !self.isServerConnected(serverID) &&
                                !self.isServerConnecting(serverID) &&
                                !self.hasRecentSuccessfulProbe(serverID) {
                                server.status = .warning
                                server.latencyMilliseconds = nil
                            }
                        }
                    }
                    self.appendDebugLog(
                        level: result.succeeded ? .info : .warning,
                        category: "Monitor",
                        message: self.debugMessage(for: result)
                    )
                }
            } catch {
                await MainActor.run {
                    self.metricRefreshInFlight.remove(serverID)
                    guard self.shouldAutoConnectTabs(for: serverID) else { return }
                    self.metricErrors[serverID] = error.localizedDescription
                    self.appendDebugLog(level: .error, category: "Monitor", message: error.localizedDescription)
                }
            }
        }
    }

    private static var unknownMetrics: ServerMetricSnapshot {
        ServerMetricSnapshot(
            cpuModel: "Not collected",
            cpuCores: 0,
            cpu: 0,
            memoryModel: "Not collected",
            memory: 0,
            memoryUsedGB: 0,
            memoryTotalGB: 0,
            diskModel: "Not collected",
            disk: 0,
            disks: [],
            networkModel: "Not collected",
            inboundKBps: 0,
            outboundKBps: 0,
            networkInterfaces: [],
            gpus: [],
            processes: []
        )
    }

    private static var remoteMetricsCommand: String {
        """
        cpu_model=$(awk -F: '/model name|Hardware|Processor/ {gsub(/^[ \t]+/, "", $2); print $2; exit}' /proc/cpuinfo 2>/dev/null)
        [ -n "$cpu_model" ] || cpu_model=$(uname -m 2>/dev/null)
        cores=$(getconf _NPROCESSORS_ONLN 2>/dev/null || nproc 2>/dev/null || echo 0)
        cpu_sample_one=$(awk '/^cpu[0-9]+ / {idle=$5+$6; total=0; for(i=2;i<=NF;i++) total+=$i; print $1,total,idle}' /proc/stat 2>/dev/null)
        sleep 0.2
        cpu_sample_two=$(awk '/^cpu[0-9]+ / {idle=$5+$6; total=0; for(i=2;i<=NF;i++) total+=$i; print $1,total,idle}' /proc/stat 2>/dev/null)
        cpu_usage=$(printf '%s\\n--\\n%s\\n' "$cpu_sample_one" "$cpu_sample_two" | awk 'BEGIN{second=0} $0=="--"{second=1; next} !second{total[$1]=$2; idle[$1]=$3; next} second && ($1 in total){dt=$2-total[$1]; di=$3-idle[$1]; if(dt>0){u=1-(di/dt); if(u<0)u=0; if(u>1)u=1; sum+=u; n++}} END{if(n>0){printf "%.4f", sum/n}else{printf "0"}}')
        mem_total=$(awk '/MemTotal:/ {print $2}' /proc/meminfo 2>/dev/null)
        mem_avail=$(awk '/MemAvailable:/ {print $2}' /proc/meminfo 2>/dev/null)
        [ -n "$mem_total" ] || mem_total=0
        [ -n "$mem_avail" ] || mem_avail=0
        mem_used=$((mem_total - mem_avail))
        net_sample_one=$(awk -F: 'NR>2 {iface=$1; gsub(/^[ \t]+|[ \t]+$/,"",iface); if(iface!="lo"){split($2,a," "); print iface,a[1],a[9]}}' /proc/net/dev 2>/dev/null)
        sleep 0.2
        net_sample_two=$(awk -F: 'NR>2 {iface=$1; gsub(/^[ \t]+|[ \t]+$/,"",iface); if(iface!="lo"){split($2,a," "); print iface,a[1],a[9]}}' /proc/net/dev 2>/dev/null)
        net_rates=$(printf '%s\\n--\\n%s\\n' "$net_sample_one" "$net_sample_two" | awk 'BEGIN{second=0} $0=="--"{second=1; next} !second{rx[$1]=$2; tx[$1]=$3; next} second && ($1 in rx){drx=$2-rx[$1]; dtx=$3-tx[$1]; if(drx<0)drx=0; if(dtx<0)dtx=0; printf "%s %.2f %.2f\\n", $1, drx/1024/0.2, dtx/1024/0.2}')
        net_rx=$(printf '%s\\n' "$net_rates" | awk '{sum+=$2} END{printf "%.2f", sum+0}')
        net_tx=$(printf '%s\\n' "$net_rates" | awk '{sum+=$3} END{printf "%.2f", sum+0}')
        printf 'SSHELL_METRICS_V1\\n'
        printf 'CPU\\t%s\\t%s\\t%s\\n' "$cpu_model" "$cores" "$cpu_usage"
        printf 'MEM\\t%s\\t%s\\n' "$mem_total" "$mem_used"
        printf 'NET\\t%s\\t%s\\t%s\\n' "Remote network interfaces" "$net_rx" "$net_tx"
        printf '%s\\n' "$net_rates" | while read -r iface rx_kbps tx_kbps; do
          [ -n "$iface" ] || continue
          speed=$(cat "/sys/class/net/$iface/speed" 2>/dev/null)
          case "$speed" in ''|*[!0-9]* ) speed=0 ;; esac
          driver_path=$(readlink "/sys/class/net/$iface/device/driver" 2>/dev/null)
          driver=""
          [ -n "$driver_path" ] && driver=$(basename "$driver_path")
          device_path=$(readlink -f "/sys/class/net/$iface/device" 2>/dev/null)
          bus_id=$(basename "$device_path" 2>/dev/null)
          model=""
          if [ -n "$bus_id" ] && command -v lspci >/dev/null 2>&1; then
            model=$(lspci -s "$bus_id" 2>/dev/null | sed 's/^[^:]*: //')
          fi
          [ -n "$model" ] || model="$driver"
          [ -n "$model" ] || model="$iface"
          ipv4=$(ip -o -4 addr show dev "$iface" 2>/dev/null | awk '{split($4,a,"/"); print a[1]; exit}')
          printf 'NETIF\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\n' "$iface" "$model" "$speed" "$rx_kbps" "$tx_kbps" "$ipv4"
        done
        if command -v lsblk >/dev/null 2>&1; then
          idx=0
          lsblk -b -P -o NAME,TYPE,SIZE,MODEL 2>/dev/null | while IFS= read -r row; do
            NAME=""; TYPE=""; SIZE="0"; MODEL=""
            eval "$row"
            [ "$TYPE" = "disk" ] || continue
            used_kb=$(lsblk -nr -o MOUNTPOINT "/dev/$NAME" 2>/dev/null | awk 'NF>0' | while IFS= read -r mountpoint; do df -kP "$mountpoint" 2>/dev/null | awk 'NR==2{print $3}'; done | awk '{sum+=$1} END{printf "%.0f", sum+0}')
            used_gb=$(awk -v v="$used_kb" 'BEGIN{printf "%.3f", v/1048576}')
            total_gb=$(awk -v v="$SIZE" 'BEGIN{printf "%.3f", v/1073741824}')
            used_pct=$(awk -v u="$used_gb" -v t="$total_gb" 'BEGIN{if(t>0){printf "%.4f", u/t}else{printf "0"}}')
            [ -n "$MODEL" ] || MODEL="$NAME"
            printf 'DISK\\t%s\\t%s\\t%s\\t%s\\t%s\\n' "$idx" "$MODEL" "$used_gb" "$total_gb" "$used_pct"
            idx=$((idx+1))
          done
        else
          df -kP -x tmpfs -x devtmpfs -x squashfs -x overlay 2>/dev/null | awk 'NR>1 {pct=$5; gsub(/%/,"",pct); printf "DISK\\t%d\\t%s\\t%.3f\\t%.3f\\t%.4f\\n", NR-2, $1, $3/1048576, $2/1048576, pct/100}'
        fi
        if command -v nvidia-smi >/dev/null 2>&1; then
          cuda_version=$(nvidia-smi 2>/dev/null | sed -n 's/.*CUDA Version: *\\([^ |]*\\).*/\\1/p' | head -1)
          nvidia-smi --query-gpu=index,name,utilization.gpu,memory.used,memory.total --format=csv,noheader,nounits 2>/dev/null | awk -F, -v cuda="$cuda_version" '{for(i=1;i<=NF;i++){gsub(/^[ \t]+|[ \t]+$/,"",$i)} printf "GPU\\t%s\\t%s\\t%s\\t%.4f\\t%.3f\\t%.3f\\n", $1, $2, cuda, $3/100, $4/1024, $5/1024}'
        fi
        ps -eo pid=,comm=,pcpu=,pmem= --sort=-pcpu 2>/dev/null | awk 'NR<=10 {printf "PROC\\t%s\\t%s\\t%.4f\\t%.4f\\n", $1, $2, $3/100, $4/100}'
        """
    }

    private static func parseMetricSnapshot(_ output: String) -> ServerMetricSnapshot? {
        guard output.contains("SSHELL_METRICS_V1") else { return nil }

        var cpuModel = "Unknown CPU"
        var cpuCores = 0
        var cpuUsage = 0.0
        var memoryUsedGB = 0.0
        var memoryTotalGB = 0.0
        var inboundKBps = 0.0
        var outboundKBps = 0.0
        var networkModel = "Remote network interfaces"
        var networkInterfaces: [NetworkInterfaceMetricSnapshot] = []
        var disks: [DiskMetricSnapshot] = []
        var gpus: [GPUMetricSnapshot] = []
        var processes: [ProcessMetricSnapshot] = []

        for line in output.split(separator: "\n").map(String.init) {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard let recordType = parts.first else { continue }
            switch recordType {
            case "CPU" where parts.count >= 4:
                cpuModel = parts[1].isEmpty ? "Unknown CPU" : parts[1]
                cpuCores = Int(parts[2]) ?? 0
                cpuUsage = clampedMetric(Double(parts[3]) ?? 0)
            case "MEM" where parts.count >= 3:
                let totalKB = Double(parts[1]) ?? 0
                let usedKB = Double(parts[2]) ?? 0
                memoryTotalGB = totalKB / 1024 / 1024
                memoryUsedGB = usedKB / 1024 / 1024
            case "NET" where parts.count >= 4:
                networkModel = parts[1].isEmpty ? "Remote network interfaces" : parts[1]
                inboundKBps = max(0, Double(parts[2]) ?? 0)
                outboundKBps = max(0, Double(parts[3]) ?? 0)
            case "NETIF" where parts.count >= 6:
                networkInterfaces.append(NetworkInterfaceMetricSnapshot(
                    id: parts[1],
                    model: parts[2].isEmpty ? parts[1] : parts[2],
                    speedMbps: max(0, Double(parts[3]) ?? 0),
                    inboundKBps: max(0, Double(parts[4]) ?? 0),
                    outboundKBps: max(0, Double(parts[5]) ?? 0),
                    ipv4Address: parts.count >= 7 && !parts[6].isEmpty ? parts[6] : nil
                ))
            case "DISK" where parts.count >= 6:
                let id = Int(parts[1]) ?? disks.count
                let usedGB = Double(parts[3]) ?? 0
                let totalGB = Double(parts[4]) ?? 0
                let used = totalGB > 0 ? usedGB / totalGB : (Double(parts[5]) ?? 0)
                disks.append(DiskMetricSnapshot(
                    id: id,
                    model: parts[2],
                    used: clampedMetric(used),
                    usedGB: usedGB,
                    totalGB: totalGB
                ))
            case "GPU" where parts.count >= 7:
                gpus.append(GPUMetricSnapshot(
                    id: Int(parts[1]) ?? gpus.count,
                    model: parts[2],
                    cudaVersion: parts[3].isEmpty ? nil : parts[3],
                    load: clampedMetric(Double(parts[4]) ?? 0),
                    memoryUsedGB: Double(parts[5]) ?? 0,
                    memoryTotalGB: Double(parts[6]) ?? 0
                ))
            case "PROC" where parts.count >= 5:
                processes.append(ProcessMetricSnapshot(
                    id: Int(parts[1]) ?? processes.count,
                    name: parts[2].isEmpty ? "unknown" : parts[2],
                    cpu: clampedMetric(Double(parts[3]) ?? 0),
                    memory: clampedMetric(Double(parts[4]) ?? 0)
                ))
            default:
                continue
            }
        }

        let memoryUsage = memoryTotalGB > 0 ? memoryUsedGB / memoryTotalGB : 0
        let primaryDisk = disks.first
        if networkInterfaces.isEmpty && (inboundKBps > 0 || outboundKBps > 0) {
            networkInterfaces.append(NetworkInterfaceMetricSnapshot(
                id: "net0",
                model: networkModel,
                speedMbps: 0,
                inboundKBps: inboundKBps,
                outboundKBps: outboundKBps,
                ipv4Address: nil
            ))
        }
        let primaryNetwork = networkInterfaces.first
        return ServerMetricSnapshot(
            cpuModel: cpuModel,
            cpuCores: cpuCores,
            cpu: clampedMetric(cpuUsage),
            memoryModel: memoryTotalGB > 0 ? String(format: "%.0f GB memory", memoryTotalGB) : "Unknown memory",
            memory: clampedMetric(memoryUsage),
            memoryUsedGB: memoryUsedGB,
            memoryTotalGB: memoryTotalGB,
            diskModel: primaryDisk?.model ?? "No mounted disk",
            disk: primaryDisk?.used ?? 0,
            disks: disks,
            networkModel: primaryNetwork?.displayName ?? networkModel,
            inboundKBps: primaryNetwork?.inboundKBps ?? inboundKBps,
            outboundKBps: primaryNetwork?.outboundKBps ?? outboundKBps,
            networkInterfaces: networkInterfaces,
            gpus: gpus,
            processes: processes
        )
    }

    private func retargetWorkspace(to serverID: ServerProfile.ID) {
        guard let server = servers.first(where: { $0.id == serverID }) else { return }
        let homePath = Self.homePath(for: server)
        var terminalOrdinal = 0
        var fileOrdinal = 0
        var monitorOrdinal = 0

        for index in tabs.indices {
            let tabID = tabs[index].id
            let kind = tabs[index].kind

            if tabs[index].serverID != serverID {
                stopTerminalSession(for: tabID)
                terminalLogs.removeValue(forKey: tabID)
                terminalRawOutputs.removeValue(forKey: tabID)
                terminalOutputData.removeValue(forKey: tabID)
                remoteFileItems.removeValue(forKey: tabID)
                fileBrowserErrors.removeValue(forKey: tabID)
                clearFileBrowserHistory(for: tabID)
            }

            tabs[index].serverID = serverID
            tabs[index].isPinned = false

            switch kind {
            case .terminal:
                terminalOrdinal += 1
                tabs[index].title = terminalOrdinal == 1 ? server.name : "\(server.name) \(terminalOrdinal)"
                terminalWorkingDirectories[tabID] = homePath
            case .files:
                fileOrdinal += 1
                tabs[index].title = fileOrdinal == 1 ? server.name : "\(server.name) \(fileOrdinal)"
                fileBrowserPaths[tabID] = homePath
                clearFileBrowserHistory(for: tabID)
                refreshFileBrowser(tabID: tabID)
            case .monitor:
                monitorOrdinal += 1
                tabs[index].title = monitorOrdinal == 1 ? "Monitor" : "Monitor \(monitorOrdinal)"
            }
        }

        refreshServerConnectionState(serverID)
    }

    private func startRefreshTimer() {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            DispatchQueue.main.async {
                self?.refreshRuntimeState()
            }
        }
        refreshTimer?.tolerance = 0.15
    }

    private func refreshRuntimeState() {
        metricRefreshTick = Date()
        let serverIDs = servers.map(\.id)
        for serverID in serverIDs {
            refreshServerConnectionState(serverID)
        }
        disconnectIdleServers()
        if Date().timeIntervalSince(lastMetricRefreshAt) >= monitorRefreshIntervalSeconds {
            lastMetricRefreshAt = Date()
            refreshMetricsForVisibleServers()
        }
        refreshStaleFileBrowsers()
    }

    private func refreshServerConnectionState(_ serverID: ServerProfile.ID) {
        let connected = isServerConnected(serverID)
        let connecting = isServerConnecting(serverID)
        let recentlyReachable = hasRecentSuccessfulProbe(serverID)
        updateServer(serverID) { server in
            if connected {
                server.status = .online
                server.latencyMilliseconds = server.latencyMilliseconds ?? 1
                server.lastConnectedAt = server.lastConnectedAt ?? Date()
            } else if connecting {
                server.status = .connecting
                server.latencyMilliseconds = nil
            } else if recentlyReachable {
                server.status = .online
                server.lastConnectedAt = server.lastConnectedAt ?? serverLastSuccessfulProbe[serverID]
            } else if server.status == .connecting {
                server.status = .offline
                server.latencyMilliseconds = nil
            } else if server.status == .online {
                server.status = .offline
                server.latencyMilliseconds = nil
            }
        }
    }

    private func markServerReachable(_ serverID: ServerProfile.ID, latencyMilliseconds: Int?) {
        serverLastSuccessfulProbe[serverID] = Date()
        updateServer(serverID) { server in
            server.status = .online
            server.latencyMilliseconds = latencyMilliseconds ?? server.latencyMilliseconds
            server.lastConnectedAt = Date()
        }
    }

    private func touchServer(_ serverID: ServerProfile.ID) {
        updateServer(serverID) { server in
            server.lastSelectedAt = Date()
        }
    }

    private func disconnectIdleServers() {
        guard idleDisconnectSeconds > 0 else { return }
        let now = Date()
        for server in servers {
            guard server.id != selectedServerID,
                  isServerDisconnectable(server.id),
                  let lastInteraction = server.lastSelectedAt ?? server.lastConnectedAt,
                  now.timeIntervalSince(lastInteraction) > idleDisconnectSeconds
            else { continue }

            disconnectServer(server.id)
            appendDebugLog(level: .info, category: "SSH", message: "Disconnected idle server \(server.name).")
        }
    }

    private func hasRecentSuccessfulProbe(_ serverID: ServerProfile.ID) -> Bool {
        guard let lastSuccess = serverLastSuccessfulProbe[serverID] else { return false }
        let ttl = idleDisconnectSeconds > 0 ? idleDisconnectSeconds : 24 * 60 * 60
        return Date().timeIntervalSince(lastSuccess) <= ttl
    }

    private static func clampedMetric(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }

    private static func remoteFileListCommand(for path: String) -> String {
        let pythonScript = """
        import os
        import stat
        import sys

        try:
            sys.stdout.reconfigure(encoding="utf-8", errors="backslashreplace")
            sys.stderr.reconfigure(encoding="utf-8", errors="backslashreplace")
        except Exception:
            pass

        root = sys.argv[1]
        try:
            names = os.listdir(root)
        except Exception as exc:
            sys.stderr.write("SShell: unable to list {0}: {1}\\n".format(root, exc))
            sys.exit(2)

        for name in sorted(names, key=lambda value: value.lower()):
            if name in (".", ".."):
                continue
            path = os.path.join(root, name)
            try:
                item_stat = os.lstat(path)
            except Exception as exc:
                sys.stderr.write("SShell: unable to stat {0}: {1}\\n".format(path, exc))
                continue

            mode = item_stat.st_mode
            if stat.S_ISDIR(mode):
                kind = "d"
            elif stat.S_ISLNK(mode):
                kind = "l"
            else:
                kind = "f"

            safe_name = name.replace("\\t", " ").replace("\\n", " ")
            safe_path = path.replace("\\t", " ").replace("\\n", " ")
            sys.stdout.write("{0}\\t{1}\\t{2}\\t{3}\\t{4}\\t{5}\\n".format(
                safe_name,
                safe_path,
                item_stat.st_size,
                item_stat.st_mtime,
                kind,
                stat.filemode(mode)
            ))
        """

        return """
        SSHELL_TARGET=\(shellEscaped(path))
        if command -v python3 >/dev/null 2>&1; then
          PYTHONIOENCODING=UTF-8 python3 -c \(shellEscaped(pythonScript)) "$SSHELL_TARGET"
        else
          if [ ! -d "$SSHELL_TARGET" ]; then
            printf 'SShell: not a directory: %s\\n' "$SSHELL_TARGET" >&2
            exit 2
          fi
          LC_ALL=C find "$SSHELL_TARGET" -maxdepth 1 -mindepth 1 -printf '%f\\t%p\\t%s\\t%T@\\t%y\\t%M\\n' | sort
        fi
        """
    }

    private static func isFileServicePreparationFailure(_ result: SSHExecutionResult) -> Bool {
        let details = result.combinedOutput.lowercased()
        return result.exitCode == 255 ||
            details.contains("traceback (most recent call last)") ||
            details.contains("connection closed") ||
            details.contains("connection reset") ||
            details.contains("broken pipe")
    }

    private static func isTransientRemoteFileListFailure(_ result: SSHExecutionResult) -> Bool {
        let details = result.combinedOutput.lowercased()
        return result.exitCode == 255 ||
            details.contains("connection closed") ||
            details.contains("connection reset") ||
            details.contains("broken pipe") ||
            details.contains("operation timed out") ||
            details.contains("connection timed out")
    }

    private static func fileServicePreparationMessage(path: String, retryCount: Int) -> String {
        "Preparing remote file service for \(path). Retrying automatically (\(retryCount)/\(fileServiceMaxPreparationRetries))..."
    }

    private static func fileBrowserTransientMessage(path: String, retryCount: Int) -> String {
        "Refreshing remote directory \(path). Retrying automatically (\(retryCount)/\(fileBrowserTransientMaxRetries))..."
    }

    private static func fileServiceFinalFailureMessage(result: SSHExecutionResult, path: String) -> String {
        let details = result.combinedOutput.lowercased()
        if details.contains("traceback (most recent call last)") {
            return "Remote file service failed while listing \(path). Check Debug Console for the remote traceback."
        }
        return "Remote file service is not ready for \(path). Check Debug Console for details. SSH exit code: \(result.exitCode)."
    }

    private static func remoteFileListDiagnosticMessage(
        result: SSHExecutionResult,
        path: String,
        parsedItemCount: Int
    ) -> String? {
        let details = result.combinedOutput
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
            .filter { !isRemoteFileListLine($0) }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")

        if !details.isEmpty {
            if details.lowercased().contains("traceback (most recent call last)") {
                return "Remote file service failed while listing \(path). Check Debug Console for the remote traceback."
            }
            return details
        }
        if parsedItemCount > 0 {
            return nil
        }
        return "Unable to list remote directory \(path). SSH exit code: \(result.exitCode)."
    }

    private static func isRemoteFileListLine(_ line: String) -> Bool {
        let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 6,
              Int64(parts[2]) != nil,
              TimeInterval(parts[3]) != nil,
              ["d", "f", "l"].contains(parts[4])
        else {
            return false
        }
        return parts[5].hasPrefix("d") ||
            parts[5].hasPrefix("-") ||
            parts[5].hasPrefix("l")
    }

    private static func parseRemoteListing(_ output: String, basePath: String) -> [RemoteFileItem] {
        output
            .split(separator: "\n")
            .compactMap { line -> RemoteFileItem? in
                let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                guard parts.count >= 6 else { return nil }
                let name = parts[0]
                guard name != "." && name != ".." else { return nil }
                let path = parts[1].isEmpty ? joinedRemotePath(basePath, name) : parts[1]
                let size = Int64(parts[2]) ?? 0
                let timestamp = TimeInterval(parts[3]) ?? Date().timeIntervalSince1970
                let type = parts[4]
                let permissions = parts[5]
                return RemoteFileItem(
                    name: name,
                    path: path,
                    size: size,
                    isDirectory: type == "d" || permissions.hasPrefix("d"),
                    permissions: permissions,
                    modifiedAt: Date(timeIntervalSince1970: timestamp)
                )
            }
    }

    private static func archiveFileName(for directoryName: String) -> String {
        let cleanedName = directoryName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        let baseName = cleanedName.isEmpty ? "remote-folder" : cleanedName
        return baseName.hasSuffix(".tar.gz") ? baseName : baseName + ".tar.gz"
    }

    private static func remoteArchiveCommand(directoryPath: String, archivePath: String) -> String {
        let parentPath = URL(fileURLWithPath: directoryPath)
            .deletingLastPathComponent()
            .path
        let directoryName = URL(fileURLWithPath: directoryPath).lastPathComponent

        return """
        SSHELL_ARCHIVE=\(shellEscaped(archivePath))
        SSHELL_PARENT=\(shellEscaped(parentPath.isEmpty ? "/" : parentPath))
        SSHELL_NAME=\(shellEscaped(directoryName))
        rm -f "$SSHELL_ARCHIVE"
        tar -C "$SSHELL_PARENT" -czf "$SSHELL_ARCHIVE" "$SSHELL_NAME"
        printf 'SSHELL_ARCHIVE_READY\\t%s\\n' "$SSHELL_ARCHIVE"
        """
    }

    private static func archiveCreationMessage(result: SSHExecutionResult, path: String) -> String {
        let details = result.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        if details.isEmpty {
            return "Unable to create remote archive for \(path). SSH exit code: \(result.exitCode)."
        }
        return details
    }

    private static func joinedRemotePath(_ basePath: String, _ child: String) -> String {
        let trimmedBase = basePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmedBase.isEmpty {
            return "/\(child)"
        }
        return "/\(trimmedBase)/\(child)"
    }

    private static func normalizedRemotePath(_ path: String) -> String {
        let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPath.isEmpty else { return "" }
        if trimmedPath == "/" { return "/" }

        var normalizedPath = trimmedPath
        while normalizedPath.count > 1 && normalizedPath.hasSuffix("/") {
            normalizedPath.removeLast()
        }
        return normalizedPath
    }

    private static func historyStack(_ stack: [String], appending path: String) -> [String] {
        let normalizedPath = normalizedRemotePath(path)
        guard !normalizedPath.isEmpty else { return stack }
        var updatedStack = stack
        if updatedStack.last != normalizedPath {
            updatedStack.append(normalizedPath)
        }
        if updatedStack.count > fileBrowserHistoryLimit {
            updatedStack.removeFirst(updatedStack.count - fileBrowserHistoryLimit)
        }
        return updatedStack
    }

    private func currentFileBrowserPath(for tabID: WorkspaceTab.ID) -> String {
        if let tab = tabs.first(where: { $0.id == tabID }) {
            return Self.normalizedRemotePath(fileBrowserPath(for: tabID, server: tab.serverID))
        }
        return Self.normalizedRemotePath(fileBrowserPaths[tabID] ?? "")
    }

    private func clearFileBrowserHistory(for tabID: WorkspaceTab.ID) {
        fileBrowserBackHistory.removeValue(forKey: tabID)
        fileBrowserForwardHistory.removeValue(forKey: tabID)
    }

    private func ensureTerminalTab(for serverID: ServerProfile.ID) {
        ensureTab(for: serverID, kind: .terminal)
    }

    @discardableResult
    private func createTab(
        for serverID: ServerProfile.ID,
        kind: WorkspaceTabKind,
        in paneID: WorkspacePane.ID,
        select: Bool
    ) -> WorkspaceTab? {
        guard let server = servers.first(where: { $0.id == serverID }) else { return nil }
        let tab = WorkspaceTab(
            id: UUID(),
            title: defaultTitle(for: kind, server: server),
            serverID: serverID,
            kind: kind,
            isPinned: kind == .terminal && !tabs.contains { $0.serverID == serverID && $0.kind == .terminal }
        )
        tabs.append(tab)
        switch kind {
        case .terminal:
            terminalWorkingDirectories[tab.id] = Self.homePath(for: server)
        case .files:
            fileBrowserPaths[tab.id] = Self.homePath(for: server)
        case .monitor:
            break
        }
        appendTab(tab.id, to: paneID, select: select)
        if shouldAutoConnectTabs(for: serverID) {
            switch kind {
            case .terminal:
                connect(tabID: tab.id, requestServerConnection: false)
            case .files:
                refreshFileBrowser(tabID: tab.id)
            case .monitor:
                break
            }
        } else if kind == .files {
            markFileBrowserDisconnected(tabID: tab.id)
        }
        return tab
    }

    private func ensureTab(for serverID: ServerProfile.ID, kind: WorkspaceTabKind) {
        let paneID = activePaneID
        if let pane = pane(with: paneID, in: workspaceRoot),
           let existingID = pane.tabIDs.first(where: { id in
            tabs.contains { $0.id == id && $0.serverID == serverID && $0.kind == kind }
           }) {
            selectTab(existingID, in: paneID)
            return
        }

        createTab(for: serverID, kind: kind, in: paneID, select: true)
    }

    private func updateTabTitles(for server: ServerProfile) {
        for index in tabs.indices where tabs[index].serverID == server.id && tabs[index].kind == .terminal {
            tabs[index].title = server.name
        }
    }

    private func makeTabCopy(from tab: WorkspaceTab) -> WorkspaceTab? {
        guard let server = servers.first(where: { $0.id == tab.serverID }) else { return nil }
        return WorkspaceTab(
            id: UUID(),
            title: defaultTitle(for: tab.kind, server: server),
            serverID: tab.serverID,
            kind: tab.kind,
            isPinned: false
        )
    }

    private func defaultTitle(for kind: WorkspaceTabKind, server: ServerProfile) -> String {
        let existingCount = tabs.filter { $0.serverID == server.id && $0.kind == kind }.count
        switch kind {
        case .terminal:
            return existingCount == 0 ? server.name : "\(server.name) \(existingCount + 1)"
        case .files:
            return existingCount == 0 ? server.name : "\(server.name) \(existingCount + 1)"
        case .monitor:
            return existingCount == 0 ? "Monitor" : "Monitor \(existingCount + 1)"
        }
    }

    private func appendTab(_ tabID: WorkspaceTab.ID, to paneID: WorkspacePane.ID, select: Bool) {
        updatePane(paneID) { pane in
            if !pane.tabIDs.contains(tabID) {
                pane.tabIDs.append(tabID)
            }
            if select {
                pane.selectedTabID = tabID
            }
        }

        if select, let tab = tabs.first(where: { $0.id == tabID }) {
            activePaneID = paneID
            selectedTabID = tabID
            selectedServerID = tab.serverID
            selectedSidebarItem = .server(tab.serverID)
            touchServer(tab.serverID)
        }
    }

    private func pane(with paneID: WorkspacePane.ID, in node: WorkspaceSplitNode) -> WorkspacePane? {
        switch node {
        case .pane(let pane):
            return pane.id == paneID ? pane : nil
        case .split(let group):
            for child in group.children {
                if let pane = pane(with: paneID, in: child) {
                    return pane
                }
            }
            return nil
        }
    }

    private var rootSinglePaneID: WorkspacePane.ID? {
        if case .pane(let pane) = workspaceRoot {
            return pane.id
        }
        return nil
    }

    private func firstPane(in node: WorkspaceSplitNode) -> WorkspacePane? {
        switch node {
        case .pane(let pane):
            return pane
        case .split(let group):
            return group.children.compactMap { firstPane(in: $0) }.first
        }
    }

    private func stopTerminalSession(for tabID: WorkspaceTab.ID) {
        terminalSessions[tabID]?.stop()
        terminalSessions.removeValue(forKey: tabID)
        authenticatedTerminalTabs.remove(tabID)
        terminalInputBuffers.removeValue(forKey: tabID)
        terminalInputCursorOffsets.removeValue(forKey: tabID)
        pendingTerminalCommandsAfterConnect.removeValue(forKey: tabID)
        hiddenTerminalEchoes.removeValue(forKey: tabID)
        hiddenTerminalEchoBuffers.removeValue(forKey: tabID)
    }

    private func repairSelection(preferredPaneID: WorkspacePane.ID?) {
        let repairedPane = preferredPaneID.flatMap { self.pane(with: $0, in: workspaceRoot) } ?? firstPane(in: workspaceRoot)
        guard let pane = repairedPane else {
            selectedTabID = nil
            return
        }
        activePaneID = pane.id
        if let selectedTab = selectedTab(in: pane.id) {
            selectedTabID = selectedTab.id
            selectedServerID = selectedTab.serverID
            selectedSidebarItem = .server(selectedTab.serverID)
        } else {
            selectedTabID = nil
        }
    }

    private func removingTabs(_ tabIDs: Set<WorkspaceTab.ID>, from node: WorkspaceSplitNode) -> WorkspaceSplitNode {
        switch node {
        case .pane(var pane):
            pane.tabIDs.removeAll { tabIDs.contains($0) }
            if let selectedTabID = pane.selectedTabID, tabIDs.contains(selectedTabID) {
                pane.selectedTabID = pane.tabIDs.first
            }
            return .pane(pane)
        case .split(var group):
            group.children = group.children.map { removingTabs(tabIDs, from: $0) }
            return .split(group)
        }
    }

    private func removePane(_ paneID: WorkspacePane.ID, from node: inout WorkspaceSplitNode) -> Bool {
        switch node {
        case .pane(let pane):
            return pane.id == paneID
        case .split(var group):
            var removed = false
            var updatedChildren: [WorkspaceSplitNode] = []
            for child in group.children {
                var candidate = child
                switch candidate {
                case .pane(let pane) where pane.id == paneID:
                    removed = true
                    continue
                default:
                    if removePane(paneID, from: &candidate) {
                        removed = true
                    }
                    updatedChildren.append(candidate)
                }
            }

            guard removed else { return false }
            group.children = updatedChildren
            if group.children.count == 1, let onlyChild = group.children.first {
                node = onlyChild
            } else {
                node = .split(group)
            }
            return true
        }
    }

    private func updatePane(_ paneID: WorkspacePane.ID, mutate: (inout WorkspacePane) -> Void) {
        var root = workspaceRoot
        if updatePane(paneID, in: &root, mutate: mutate) {
            workspaceRoot = root
        }
    }

    private func updatePane(
        _ paneID: WorkspacePane.ID,
        in node: inout WorkspaceSplitNode,
        mutate: (inout WorkspacePane) -> Void
    ) -> Bool {
        switch node {
        case .pane(var pane):
            guard pane.id == paneID else { return false }
            mutate(&pane)
            node = .pane(pane)
            return true
        case .split(var group):
            for index in group.children.indices {
                var child = group.children[index]
                if updatePane(paneID, in: &child, mutate: mutate) {
                    group.children[index] = child
                    node = .split(group)
                    return true
                }
            }
            return false
        }
    }

    private func splitPane(
        _ paneID: WorkspacePane.ID,
        axis: WorkspaceSplitAxis,
        newPane: WorkspacePane,
        in node: inout WorkspaceSplitNode
    ) -> Bool {
        switch node {
        case .pane(let pane):
            guard pane.id == paneID else { return false }
            node = .split(WorkspaceSplitGroup(
                id: UUID(),
                axis: axis,
                children: [.pane(pane), .pane(newPane)]
            ))
            return true
        case .split(var group):
            for index in group.children.indices {
                if case .pane(let pane) = group.children[index], pane.id == paneID {
                    if group.axis == axis {
                        group.children.insert(.pane(newPane), at: index + 1)
                    } else {
                        var child = group.children[index]
                        _ = splitPane(paneID, axis: axis, newPane: newPane, in: &child)
                        group.children[index] = child
                    }
                    node = .split(group)
                    return true
                }

                var child = group.children[index]
                if splitPane(paneID, axis: axis, newPane: newPane, in: &child) {
                    group.children[index] = child
                    node = .split(group)
                    return true
                }
            }
            return false
        }
    }

    private func handleConnectionFailure(_ error: SSHClientError, serverID: ServerProfile.ID) {
        switch error {
        case .commandFailed(let result):
            updateServer(serverID) { server in
                server.status = .offline
                server.latencyMilliseconds = result.latencyMilliseconds
            }
            let diagnostic = sshDiagnosticHint(for: result.combinedOutput)
            appendTerminalLines(for: serverID, [
                "",
                "Connection failed after \(result.latencyMilliseconds) ms. Exit code: \(result.exitCode)",
                result.combinedOutput,
                diagnostic
            ])
            appendDebugLog(level: .error, category: "SSH", message: debugMessage(for: result, diagnostic: diagnostic))
        case .launchFailed(let message):
            updateServer(serverID) { server in
                server.status = .offline
                server.latencyMilliseconds = nil
            }
            appendTerminalLines(for: serverID, [
                "",
                "Unable to start OpenSSH.",
                message
            ])
            appendDebugLog(level: .error, category: "SSH", message: "Unable to start OpenSSH.\n\(message)")
        }
    }

    private func savePasswordIfNeeded(_ draft: ConnectionDraft, for server: ServerProfile) {
        if draft.authMethod != .password {
            passwordStore.deletePassword(for: server.id)
            cachedPasswords.removeValue(forKey: server.id)
            passwordCacheMisses.insert(server.id)
            authenticationRepairServerIDs.remove(server.id)
            appendDebugLog(level: .info, category: "Keychain", message: "Removed saved password for \(server.name) because authentication is \(draft.authMethod.rawValue).")
            return
        }

        let trimmedPassword = draft.password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPassword.isEmpty else {
            appendDebugLog(level: .info, category: "Keychain", message: "Kept existing Keychain password for \(server.name).")
            return
        }

        if confirmBeforeSavingPasswords,
           !confirmPasswordSave(for: server) {
            appendDebugLog(level: .info, category: "Keychain", message: "Skipped saving password for \(server.name) after confirmation was cancelled.")
            return
        }

        do {
            try passwordStore.save(draft.password, for: server.id)
            cachedPasswords[server.id] = draft.password
            passwordCacheMisses.remove(server.id)
            authenticationRepairServerIDs.remove(server.id)
            appendDebugLog(level: .info, category: "Keychain", message: "Saved password for \(server.name) to macOS Keychain.")
        } catch {
            appendDebugLog(level: .error, category: "Keychain", message: "Failed to save password for \(server.name): \(error.localizedDescription)")
        }
    }

    private func confirmPasswordSave(for server: ServerProfile) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Save Password to Keychain?"
        alert.informativeText = "SShell will store the password for \(server.name) in macOS Keychain."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func passwordIfAvailable(for server: ServerProfile) -> String? {
        guard server.authMethod == .password else { return nil }
        if let cachedPassword = cachedPasswords[server.id] {
            return cachedPassword
        }
        if passwordCacheMisses.contains(server.id) {
            return nil
        }
        do {
            if let password = try passwordStore.password(for: server.id) {
                cachedPasswords[server.id] = password
                return password
            }
            passwordCacheMisses.insert(server.id)
            return nil
        } catch {
            passwordCacheMisses.insert(server.id)
            appendDebugLog(level: .error, category: "Keychain", message: "Failed to read password for \(server.name): \(error.localizedDescription)")
            return nil
        }
    }

    private func sshAuthenticationNotice(for server: ServerProfile) -> String {
        if server.authMethod == .password {
            if passwordStore.hasPassword(for: server.id) {
                return "Password is saved in Keychain. This non-interactive OpenSSH check cannot submit it yet; interactive PTY login is required for password prompts."
            }
            return "Password authentication selected, but no Keychain password is saved."
        }
        return "This check uses your system SSH configuration, ssh-agent, and known_hosts."
    }

    private func updateServer(_ id: ServerProfile.ID, mutate: (inout ServerProfile) -> Void) {
        guard let index = servers.firstIndex(where: { $0.id == id }) else { return }
        var updatedServers = servers
        let originalServer = updatedServers[index]
        mutate(&updatedServers[index])
        guard updatedServers[index] != originalServer else { return }
        servers = updatedServers
    }

    private func setTerminalLines(for tabID: WorkspaceTab.ID, _ lines: [String]) {
        var updatedLogs = terminalLogs
        updatedLogs[tabID] = lines
        terminalLogs = updatedLogs
        let rawText = Self.terminalRawText(from: lines)
        terminalRawOutputs[tabID] = rawText
        terminalOutputData[tabID] = Data(rawText.utf8)
    }

    private func appendTerminalLines(for tabID: WorkspaceTab.ID, _ lines: [String]) {
        var updatedLogs = terminalLogs
        var existingLines = updatedLogs[tabID] ?? []
        existingLines.append(contentsOf: lines)
        updatedLogs[tabID] = existingLines
        terminalLogs = updatedLogs
        let rawText = Self.terminalRawText(from: lines)
        terminalRawOutputs[tabID, default: ""] += rawText
        appendTerminalOutputBytes(Data(rawText.utf8), tabID: tabID)
    }

    private func handleTerminalOutputData(
        _ data: Data,
        tabID: WorkspaceTab.ID,
        serverID: ServerProfile.ID,
        workingDirectory: String,
        startedAt: Date
    ) {
        let output = String(decoding: data, as: UTF8.self)
        handleTerminalOutput(output, data: data, tabID: tabID, serverID: serverID, workingDirectory: workingDirectory, startedAt: startedAt)
    }

    private func handleTerminalOutput(
        _ output: String,
        data: Data? = nil,
        tabID: WorkspaceTab.ID,
        serverID: ServerProfile.ID,
        workingDirectory: String,
        startedAt: Date
    ) {
        if let server = servers.first(where: { $0.id == serverID }) {
            updateWorkingDirectoryFromTerminalOutput(in: output, tabID: tabID, server: server)
        }

        let visibleOutput = suppressHiddenTerminalEchoes(in: output, tabID: tabID)
        if !visibleOutput.isEmpty {
            if let data, visibleOutput == output {
                appendTerminalOutputData(data, decodedOutput: output, tabID: tabID)
            } else if data != nil {
                appendTerminalOutputData(Data(visibleOutput.utf8), decodedOutput: visibleOutput, tabID: tabID)
            } else {
                appendTerminalOutput(visibleOutput, tabID: tabID)
            }
        }

        let plainOutput = Self.plainTerminalText(from: output)
        let lowercasedOutput = plainOutput.lowercased()
        if Self.isTerminalFailureOutput(lowercasedOutput) {
            authenticatedTerminalTabs.remove(tabID)
            updateServer(serverID) { server in
                server.status = .warning
                server.latencyMilliseconds = nil
            }
            if lowercasedOutput.contains("host key verification failed") {
                recordHostKeyVerificationFailure(serverID: serverID)
            } else if lowercasedOutput.contains("permission denied") {
                recordAuthenticationFailure(serverID: serverID)
            }
            appendDebugLog(level: .error, category: "SSH", message: plainOutput.trimmingCharacters(in: .whitespacesAndNewlines))
            return
        }

        guard !authenticatedTerminalTabs.contains(tabID),
              Self.looksAuthenticatedTerminalOutput(plainOutput)
        else { return }

        authenticatedTerminalTabs.insert(tabID)
        markServerReachable(serverID, latencyMilliseconds: max(1, Int(Date().timeIntervalSince(startedAt) * 1000)))
        appendDebugLog(level: .info, category: "SSH", message: "Interactive SSH session authenticated.")

        guard let session = terminalSessions[tabID],
              let server = servers.first(where: { $0.id == serverID })
        else { return }

        installRemoteWorkingDirectoryTracking(on: session, tabID: tabID)

        if workingDirectory != Self.homePath(for: server) {
            session.send("cd \(Self.shellEscaped(workingDirectory))\n")
        }

        let pendingCommands = pendingTerminalCommandsAfterConnect.removeValue(forKey: tabID) ?? []
        for command in pendingCommands {
            updateWorkingDirectoryIfNeeded(from: command, tabID: tabID, server: server)
            session.send(command + "\n")
        }
        if !pendingCommands.isEmpty {
            appendDebugLog(level: .info, category: "Terminal", message: "Sent \(pendingCommands.count) queued command(s) after SSH login on \(server.name).")
        }
    }

    private func installRemoteWorkingDirectoryTracking(on session: PTYSSHSession, tabID: WorkspaceTab.ID) {
        let command = Self.remoteWorkingDirectoryTrackingCommand()
        hideTerminalEcho(command, for: tabID)
        session.send(command + "\n")
    }

    private static func remoteWorkingDirectoryTrackingCommand() -> String {
        "__ss_pwd(){ printf '\\033]7;file://%s%s\\007' \"${HOSTNAME:-remote}\" \"$PWD\"; }; if [ -n \"${ZSH_VERSION-}\" ]; then precmd_functions=\"${precmd_functions:+$precmd_functions }__ss_pwd\"; elif [ -n \"${BASH_VERSION-}\" ]; then PROMPT_COMMAND=\"__ss_pwd${PROMPT_COMMAND:+; $PROMPT_COMMAND}\"; fi; __ss_pwd"
    }

    private func hideTerminalEcho(_ text: String, for tabID: WorkspaceTab.ID) {
        guard !text.isEmpty else { return }
        hiddenTerminalEchoes[tabID, default: []].append(text)
    }

    private func suppressHiddenTerminalEchoes(in output: String, tabID: WorkspaceTab.ID) -> String {
        let filters = hiddenTerminalEchoes[tabID] ?? []
        var visibleOutput = (hiddenTerminalEchoBuffers[tabID] ?? "") + output
        let hookLineFilterResult = Self.removingRemoteWorkingDirectoryHookEchoes(from: visibleOutput)
        let removedHookLine = hookLineFilterResult.removed
        let pendingHookLine = hookLineFilterResult.pending
        visibleOutput = hookLineFilterResult.output

        var remainingFilters: [String] = []
        for filter in filters {
            let isWorkingDirectoryHook = Self.isRemoteWorkingDirectoryTrackingCommand(filter)
            if isWorkingDirectoryHook && removedHookLine && pendingHookLine.isEmpty {
                continue
            }
            if isWorkingDirectoryHook && !pendingHookLine.isEmpty {
                remainingFilters.append(filter)
                continue
            }
            if let range = visibleOutput.range(of: filter) {
                visibleOutput.removeSubrange(range)
            } else {
                remainingFilters.append(filter)
            }
        }

        if pendingHookLine.isEmpty {
            let pendingSuffix = Self.longestSuffixMatchingHiddenEchoPrefix(
                in: visibleOutput,
                filters: remainingFilters
            )
            if pendingSuffix.isEmpty {
                hiddenTerminalEchoBuffers.removeValue(forKey: tabID)
            } else {
                visibleOutput.removeLast(pendingSuffix.count)
                hiddenTerminalEchoBuffers[tabID] = pendingSuffix
            }
        } else {
            hiddenTerminalEchoBuffers[tabID] = pendingHookLine
        }

        if remainingFilters.isEmpty {
            hiddenTerminalEchoes.removeValue(forKey: tabID)
            if pendingHookLine.isEmpty {
                hiddenTerminalEchoBuffers.removeValue(forKey: tabID)
            }
        } else {
            hiddenTerminalEchoes[tabID] = remainingFilters
        }

        return visibleOutput
    }

    private static func isRemoteWorkingDirectoryTrackingCommand(_ command: String) -> Bool {
        command.contains("__ss_pwd(){") && command.contains("PROMPT_COMMAND")
    }

    private static func removingRemoteWorkingDirectoryHookEchoes(from output: String) -> (output: String, pending: String, removed: Bool) {
        let marker = "__ss_pwd(){"
        let terminator = "; __ss_pwd"
        var remainder = output
        var filteredOutput = ""
        var removed = false

        while let markerRange = remainder.range(of: marker) {
            let linePrefix = remainder[..<markerRange.lowerBound]
            let lineStart = linePrefix.lastIndex(where: { character in
                character == "\n" || character == "\r"
            }).map { remainder.index(after: $0) } ?? remainder.startIndex

            filteredOutput += remainder[..<lineStart]

            guard let terminatorRange = remainder.range(
                of: terminator,
                range: markerRange.upperBound..<remainder.endIndex
            ) else {
                return (filteredOutput, String(remainder[lineStart...]), removed)
            }

            var removeEnd = terminatorRange.upperBound
            while removeEnd < remainder.endIndex,
                  remainder[removeEnd] == " " || remainder[removeEnd] == "\t" {
                removeEnd = remainder.index(after: removeEnd)
            }
            if removeEnd < remainder.endIndex, remainder[removeEnd] == "\r" {
                removeEnd = remainder.index(after: removeEnd)
                if removeEnd < remainder.endIndex, remainder[removeEnd] == "\n" {
                    removeEnd = remainder.index(after: removeEnd)
                }
            } else if removeEnd < remainder.endIndex, remainder[removeEnd] == "\n" {
                removeEnd = remainder.index(after: removeEnd)
            }

            remainder = String(remainder[removeEnd...])
            removed = true
        }

        filteredOutput += remainder
        return (filteredOutput, "", removed)
    }

    private static func longestSuffixMatchingHiddenEchoPrefix(in text: String, filters: [String]) -> String {
        guard !text.isEmpty, !filters.isEmpty else { return "" }
        let maxLength = min(text.count, filters.map(\.count).max() ?? 0)
        guard maxLength > 0 else { return "" }

        for length in stride(from: maxLength, through: 1, by: -1) {
            let suffix = String(text.suffix(length))
            if filters.contains(where: { $0.hasPrefix(suffix) }) {
                return suffix
            }
        }
        return ""
    }

    private func appendTerminalOutput(_ output: String, tabID: WorkspaceTab.ID) {
        terminalRawOutputs[tabID, default: ""] += output
        if let currentOutput = terminalRawOutputs[tabID], currentOutput.count > 250_000 {
            terminalRawOutputs[tabID] = String(currentOutput.suffix(180_000))
        }
        appendTerminalOutputBytes(Data(output.utf8), tabID: tabID)

        let displayOutput = Self.plainTerminalText(from: output)
        appendPlainTerminalOutput(displayOutput, tabID: tabID)
    }

    private func appendTerminalOutputData(_ data: Data, decodedOutput output: String, tabID: WorkspaceTab.ID) {
        terminalRawOutputs[tabID, default: ""] += output
        if let currentOutput = terminalRawOutputs[tabID], currentOutput.count > 250_000 {
            terminalRawOutputs[tabID] = String(currentOutput.suffix(180_000))
        }
        appendTerminalOutputBytes(data, tabID: tabID)

        let displayOutput = Self.plainTerminalText(from: output)
        appendPlainTerminalOutput(displayOutput, tabID: tabID)
    }

    private func appendTerminalOutputBytes(_ data: Data, tabID: WorkspaceTab.ID) {
        guard !data.isEmpty else { return }
        var updatedData = terminalOutputData
        var currentData = updatedData[tabID] ?? Data()
        currentData.append(data)
        if currentData.count > 500_000 {
            currentData = Data(currentData.suffix(320_000))
        }
        updatedData[tabID] = currentData
        terminalOutputData = updatedData
    }

    private func appendPlainTerminalOutput(_ displayOutput: String, tabID: WorkspaceTab.ID) {
        var updatedLogs = terminalLogs
        var existingLines = updatedLogs[tabID] ?? []
        if existingLines.isEmpty {
            existingLines.append("")
        }

        for character in displayOutput {
            switch character {
            case "\n":
                existingLines.append("")
            case "\u{08}", "\u{7F}":
                guard !existingLines.isEmpty else { continue }
                if !existingLines[existingLines.count - 1].isEmpty {
                    existingLines[existingLines.count - 1].removeLast()
                }
            default:
                if existingLines.isEmpty {
                    existingLines.append(String(character))
                } else {
                    existingLines[existingLines.count - 1].append(character)
                }
            }
        }

        updatedLogs[tabID] = existingLines
        terminalLogs = updatedLogs
    }

    private static func terminalRawText(from lines: [String]) -> String {
        lines.joined(separator: "\r\n") + "\r\n"
    }

    private static func terminalRawData(from lines: [String]) -> Data {
        Data(terminalRawText(from: lines).utf8)
    }

    private func updateWorkingDirectoryIfNeeded(from command: String, tabID: WorkspaceTab.ID, server: ServerProfile) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed == "cd" || trimmed.hasPrefix("cd ") else { return }
        let target = trimmed == "cd" ? Self.homePath(for: server) : String(trimmed.dropFirst(3))
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        guard let resolvedPath = Self.resolvedDirectoryPath(
            target,
            currentPath: terminalWorkingDirectory(for: tabID, server: server.id),
            server: server
        ) else {
            return
        }
        setTerminalWorkingDirectoryValue(resolvedPath, for: tabID)
    }

    private func updateWorkingDirectoryFromTerminalOutput(in output: String, tabID: WorkspaceTab.ID, server: ServerProfile) {
        if !updateWorkingDirectoryFromOSC(in: output, tabID: tabID) {
            updateWorkingDirectoryFromPrompt(in: output, tabID: tabID, server: server)
        }
    }

    private func updateWorkingDirectoryFromOSC(in output: String, tabID: WorkspaceTab.ID) -> Bool {
        let pattern = #"\u{001B}\]7;file://[^\u{0007}\u{001B}/]*(/[^\u{0007}\u{001B}]*)(?:\u{0007}|\u{001B}\\)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }

        let range = NSRange(output.startIndex..<output.endIndex, in: output)
        let matches = regex.matches(in: output, range: range)
        for match in matches.reversed() {
            guard match.numberOfRanges > 1,
                  let pathRange = Range(match.range(at: 1), in: output)
            else { continue }

            let rawPath = String(output[pathRange])
            let decodedPath = rawPath.removingPercentEncoding ?? rawPath
            let normalizedPath = Self.normalizedRemotePath(decodedPath)
            guard !normalizedPath.isEmpty else { continue }
            setTerminalWorkingDirectoryValue(normalizedPath, for: tabID)
            return true
        }
        return false
    }

    private func updateWorkingDirectoryFromPrompt(in output: String, tabID: WorkspaceTab.ID, server: ServerProfile) {
        let plainOutput = Self.plainTerminalText(from: output)
        let lines = plainOutput
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)

        for line in lines.reversed() {
            guard let directory = Self.promptDirectory(from: line, server: server) else { continue }
            setTerminalWorkingDirectoryValue(directory, for: tabID)
            return
        }
    }

    private static func plainTerminalText(from output: String) -> String {
        output
            .replacingOccurrences(
                of: #"\u{001B}\][^\u{0007}\u{001B}]*(?:\u{0007}|\u{001B}\\)"#,
                with: "",
                options: .regularExpression
            )
            .replacingOccurrences(
                of: #"\u{001B}\[[0-9;?]*[ -/]*[@-~]"#,
                with: "",
                options: .regularExpression
            )
            .replacingOccurrences(
                of: #"\u{001B}[@-Z\\-_]"#,
                with: "",
                options: .regularExpression
            )
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    private static func sanitizedTerminalText(_ output: String) -> String {
        plainTerminalText(from: output)
            .replacingOccurrences(
                of: #"\[[0-9;?]*m"#,
                with: "",
                options: .regularExpression
            )
            .replacingOccurrences(
                of: #"\][0-9]+;[^\u{0007}\n\r]*"#,
                with: "",
                options: .regularExpression
            )
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    private static func sanitizedTerminalDirectory(_ rawPath: String, server: ServerProfile) -> String? {
        let cleanedPath = sanitizedTerminalText(rawPath)
            .split(separator: "\n", omittingEmptySubsequences: true)
            .last
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !cleanedPath.isEmpty else { return nil }

        if let url = URL(string: cleanedPath),
           url.scheme == "file",
           !url.path.isEmpty {
            return normalizedRemotePath(url.path)
        }

        if let absolutePath = leadingAbsolutePath(from: cleanedPath, server: server) {
            return absolutePath
        }

        if let promptPath = promptDirectory(from: cleanedPath, server: server) {
            return promptPath
        }

        guard !cleanedPath.contains("\u{1B}"),
              !cleanedPath.contains("\(server.username)@"),
              !cleanedPath.contains("[00m"),
              !cleanedPath.contains("[01;")
        else {
            return nil
        }

        return resolvedDirectoryPath(cleanedPath, currentPath: homePath(for: server), server: server)
    }

    private static func leadingAbsolutePath(from line: String, server: ServerProfile) -> String? {
        let escapedUsername = NSRegularExpression.escapedPattern(for: server.username)
        let pattern = #"^(/.*?)"# + escapedUsername + #"@[^:\s]+:"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }

        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        guard let match = regex.firstMatch(in: line, range: range),
              match.numberOfRanges > 1,
              let pathRange = Range(match.range(at: 1), in: line)
        else {
            return nil
        }

        let path = String(line[pathRange])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard path.hasPrefix("/") else { return nil }
        return normalizedRemotePath(path)
    }

    private static func promptDirectory(from line: String, server: ServerProfile) -> String? {
        let cleanedLine = sanitizedTerminalText(line).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedLine.isEmpty else { return nil }

        let escapedUsername = NSRegularExpression.escapedPattern(for: server.username)
        let pattern = #"(?:(?:\([^)]+\)\s*)?)"# + escapedUsername + #"@[^:\s]+:([^#$\n\r]+)(?:[#$]\s*)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }

        let range = NSRange(cleanedLine.startIndex..<cleanedLine.endIndex, in: cleanedLine)
        let matches = regex.matches(in: cleanedLine, range: range)
        guard let match = matches.last,
              match.numberOfRanges > 1,
              let pathRange = Range(match.range(at: 1), in: cleanedLine)
        else { return nil }

        let promptPath = String(cleanedLine[pathRange])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return resolvedDirectoryPath(promptPath, currentPath: homePath(for: server), server: server)
    }

    private static func resolvedDirectoryPath(_ rawPath: String, currentPath: String, server: ServerProfile) -> String? {
        let trimmedPath = rawPath
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        guard !trimmedPath.isEmpty else { return nil }

        if trimmedPath == "~" {
            return homePath(for: server)
        }
        if trimmedPath.hasPrefix("~/") {
            return normalizedRemotePath(homePath(for: server) + String(trimmedPath.dropFirst()))
        }
        if trimmedPath.hasPrefix("/") {
            return normalizedRemotePath(trimmedPath)
        }

        return URL(fileURLWithPath: currentPath)
            .appendingPathComponent(trimmedPath)
            .standardizedFileURL
            .path
    }

    private func trackInteractiveTerminalInput(_ input: String, tabID: WorkspaceTab.ID, server: ServerProfile) {
        let bytes = Array(input.utf8)
        guard !bytes.isEmpty else { return }

        var buffer = terminalInputBuffers[tabID] ?? ""
        var cursorOffset = min(max(terminalInputCursorOffsets[tabID] ?? buffer.count, 0), buffer.count)
        var pendingTextBytes: [UInt8] = []

        func clampCursor() {
            cursorOffset = min(max(cursorOffset, 0), buffer.count)
        }

        func insertText(_ text: String) {
            guard !text.isEmpty else { return }
            clampCursor()
            let index = buffer.index(buffer.startIndex, offsetBy: cursorOffset)
            buffer.insert(contentsOf: text, at: index)
            cursorOffset += text.count
        }

        func flushPendingText() {
            guard !pendingTextBytes.isEmpty else { return }
            insertText(String(decoding: pendingTextBytes, as: UTF8.self))
            pendingTextBytes.removeAll(keepingCapacity: true)
        }

        func removePreviousCharacter() {
            clampCursor()
            guard cursorOffset > 0 else { return }
            let end = buffer.index(buffer.startIndex, offsetBy: cursorOffset)
            let start = buffer.index(before: end)
            buffer.removeSubrange(start..<end)
            cursorOffset -= 1
        }

        func removeNextCharacter() {
            clampCursor()
            guard cursorOffset < buffer.count else { return }
            let start = buffer.index(buffer.startIndex, offsetBy: cursorOffset)
            let end = buffer.index(after: start)
            buffer.removeSubrange(start..<end)
        }

        func moveWordLeft() {
            clampCursor()
            guard cursorOffset > 0 else { return }
            var index = buffer.index(buffer.startIndex, offsetBy: cursorOffset)
            while index > buffer.startIndex {
                let previous = buffer.index(before: index)
                if !buffer[previous].isWhitespace { break }
                index = previous
            }
            while index > buffer.startIndex {
                let previous = buffer.index(before: index)
                if buffer[previous].isWhitespace { break }
                index = previous
            }
            cursorOffset = buffer.distance(from: buffer.startIndex, to: index)
        }

        func moveWordRight() {
            clampCursor()
            guard cursorOffset < buffer.count else { return }
            var index = buffer.index(buffer.startIndex, offsetBy: cursorOffset)
            while index < buffer.endIndex, !buffer[index].isWhitespace {
                index = buffer.index(after: index)
            }
            while index < buffer.endIndex, buffer[index].isWhitespace {
                index = buffer.index(after: index)
            }
            cursorOffset = buffer.distance(from: buffer.startIndex, to: index)
        }

        func finishLine() {
            updateWorkingDirectoryIfNeeded(from: buffer, tabID: tabID, server: server)
            buffer = ""
            cursorOffset = 0
        }

        func processEscapeSequence(startingAt startIndex: Int) -> Int {
            guard startIndex + 1 < bytes.count else { return startIndex + 1 }
            let next = bytes[startIndex + 1]

            if next == 0x62 {
                moveWordLeft()
                return startIndex + 2
            }
            if next == 0x66 {
                moveWordRight()
                return startIndex + 2
            }

            guard next == 0x5B else { return startIndex + 2 }
            var endIndex = startIndex + 2
            while endIndex < bytes.count {
                let byte = bytes[endIndex]
                if byte >= 0x40 && byte <= 0x7E { break }
                endIndex += 1
            }
            guard endIndex < bytes.count else { return bytes.count }

            let sequence = Array(bytes[startIndex...endIndex])
            switch sequence {
            case [0x1B, 0x5B, 0x44]:
                cursorOffset = max(cursorOffset - 1, 0)
            case [0x1B, 0x5B, 0x43]:
                cursorOffset = min(cursorOffset + 1, buffer.count)
            case [0x1B, 0x5B, 0x48], [0x1B, 0x5B, 0x31, 0x7E]:
                cursorOffset = 0
            case [0x1B, 0x5B, 0x46], [0x1B, 0x5B, 0x34, 0x7E]:
                cursorOffset = buffer.count
            case [0x1B, 0x5B, 0x33, 0x7E]:
                removeNextCharacter()
            default:
                break
            }
            return endIndex + 1
        }

        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            switch byte {
            case 0x1B:
                flushPendingText()
                index = processEscapeSequence(startingAt: index)
            case 0x0A, 0x0D:
                flushPendingText()
                finishLine()
                index += 1
            case 0x03, 0x04:
                flushPendingText()
                buffer = ""
                cursorOffset = 0
                index += 1
            case 0x01:
                flushPendingText()
                cursorOffset = 0
                index += 1
            case 0x05:
                flushPendingText()
                cursorOffset = buffer.count
                index += 1
            case 0x08, 0x7F:
                flushPendingText()
                removePreviousCharacter()
                index += 1
            case 0x0B:
                flushPendingText()
                clampCursor()
                let start = buffer.index(buffer.startIndex, offsetBy: cursorOffset)
                buffer.removeSubrange(start..<buffer.endIndex)
                index += 1
            case 0x15:
                flushPendingText()
                buffer = ""
                cursorOffset = 0
                index += 1
            default:
                pendingTextBytes.append(byte)
                index += 1
            }
        }

        flushPendingText()
        terminalInputBuffers[tabID] = buffer
        terminalInputCursorOffsets[tabID] = cursorOffset
    }

    private static func isTerminalFailureOutput(_ lowercasedOutput: String) -> Bool {
        lowercasedOutput.contains("permission denied") ||
            lowercasedOutput.contains("could not resolve hostname") ||
            lowercasedOutput.contains("no route to host") ||
            lowercasedOutput.contains("connection refused") ||
            lowercasedOutput.contains("connection timed out") ||
            lowercasedOutput.contains("operation timed out") ||
            lowercasedOutput.contains("host key verification failed") ||
            lowercasedOutput.contains("connection closed")
    }

    private static func looksAuthenticatedTerminalOutput(_ output: String) -> Bool {
        let lowercasedOutput = output.lowercased()
        if lowercasedOutput.contains("password:") ||
            lowercasedOutput.contains("verification code") ||
            lowercasedOutput.contains("are you sure you want to continue connecting") {
            return false
        }
        if lowercasedOutput.contains("last login") ||
            lowercasedOutput.contains("welcome") {
            return true
        }

        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return trimmed.hasSuffix("$") ||
            trimmed.hasSuffix("#") ||
            trimmed.hasSuffix("%") ||
            trimmed.contains(":~$") ||
            trimmed.contains(":~#")
    }

    private static func shellEscaped(_ value: String) -> String {
        if value.range(of: #"^[A-Za-z0-9_./:@=%+-]+$"#, options: .regularExpression) != nil {
            return value
        }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func recordHostKeyVerificationFailure(serverID: ServerProfile.ID) {
        guard let server = server(for: serverID),
              hostKeyRepairServerIDs.insert(serverID).inserted
        else { return }

        appendDebugLog(
            level: .error,
            category: "SSH",
            message: """
            Host key verification failed for \(server.name) (\(server.connectionString)).
            This usually means the host key saved in ~/.ssh/known_hosts no longer matches this server. Use "Remove Old Host Key" in this Debug Console, then reconnect and review the current host key.
            """
        )
    }

    private func recordAuthenticationFailure(serverID: ServerProfile.ID) {
        guard let server = server(for: serverID),
              server.authMethod == .password,
              authenticationRepairServerIDs.insert(serverID).inserted
        else { return }

        cachedPasswords.removeValue(forKey: serverID)
        passwordCacheMisses.remove(serverID)
        appendDebugLog(
            level: .error,
            category: "SSH",
            message: """
            Password authentication failed for \(server.name) (\(server.connectionString)).
            If the same ssh command works in Terminal, the most likely cause is a stale or wrong password saved in SShell's Keychain item. Update the password or forget the saved password from this Debug Console.
            """
        )
    }

    private static func knownHostRemovalTargets(for server: ServerProfile) -> [String] {
        var targets: [String] = []
        func appendUnique(_ target: String) {
            guard !targets.contains(target) else { return }
            targets.append(target)
        }

        appendUnique(server.host)
        appendUnique("[\(server.host)]:\(server.port)")
        return targets
    }

    private static func runKnownHostRemoval(target: String) -> LocalCommandResult {
        let executablePath = "/usr/bin/ssh-keygen"
        let arguments = ["-R", target]
        let command = ([executablePath] + arguments).map(shellEscaped).joined(separator: " ")
        let startedAt = Date()
        let process = Process()
        let standardOutput = Pipe()
        let standardError = Pipe()

        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.standardOutput = standardOutput
        process.standardError = standardError

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            let latency = max(1, Int(Date().timeIntervalSince(startedAt) * 1000))
            return LocalCommandResult(
                command: command,
                output: "",
                errorOutput: error.localizedDescription,
                exitCode: -1,
                latencyMilliseconds: latency
            )
        }

        let outputData = standardOutput.fileHandleForReading.readDataToEndOfFile()
        let errorData = standardError.fileHandleForReading.readDataToEndOfFile()
        let output = String(data: outputData, encoding: .utf8) ?? ""
        let errorOutput = String(data: errorData, encoding: .utf8) ?? ""
        let latency = max(1, Int(Date().timeIntervalSince(startedAt) * 1000))
        return LocalCommandResult(
            command: command,
            output: output,
            errorOutput: errorOutput,
            exitCode: process.terminationStatus,
            latencyMilliseconds: latency
        )
    }

    private func terminalOutputLines(from result: SSHExecutionResult) -> [String] {
        [result.output, result.errorOutput]
            .flatMap { output in
                output
                    .replacingOccurrences(of: "\r\n", with: "\n")
                    .replacingOccurrences(of: "\r", with: "\n")
                    .split(separator: "\n", omittingEmptySubsequences: false)
                    .map(String.init)
            }
            .filter { !$0.isEmpty }
    }

    private func appendDebugLog(level: DebugLogLevel, category: String, message: String) {
        guard !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        debugLogEntries.append(DebugLogEntry(level: level, category: category, message: message))
    }

    private func debugMessage(for result: SSHExecutionResult, diagnostic: String? = nil) -> String {
        var parts = [
            "Command: \(result.command)",
            "Exit code: \(result.exitCode)",
            "Latency: \(result.latencyMilliseconds) ms"
        ]

        let stdout = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        if !stdout.isEmpty {
            parts.append("stdout:\n\(stdout)")
        }

        let stderr = result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !stderr.isEmpty {
            parts.append("stderr:\n\(stderr)")
        }

        if let diagnostic, !diagnostic.isEmpty {
            parts.append("diagnostic:\n\(diagnostic)")
        }

        return parts.joined(separator: "\n\n")
    }

    private func appendNetworkDiagnostics(_ diagnostics: [LocalCommandResult], serverID: ServerProfile.ID) {
        guard !diagnostics.isEmpty else {
            appendDebugLog(level: .warning, category: "Network", message: "No network diagnostics were collected before SSH.")
            return
        }

        let message = diagnostics.map { result in
            var parts = [
                "Command: \(result.command)",
                "Exit code: \(result.exitCode)",
                "Latency: \(result.latencyMilliseconds) ms"
            ]
            let output = result.combinedOutput
            if !output.isEmpty {
                parts.append(output)
            }
            return parts.joined(separator: "\n")
        }
        .joined(separator: "\n\n")

        appendDebugLog(level: .info, category: "Network", message: message)

        let terminalSummary = diagnostics.map { result in
            let firstLine = result.combinedOutput
                .split(separator: "\n")
                .first
                .map(String.init) ?? "no output"
            return "[network] \(result.command) -> exit \(result.exitCode): \(firstLine)"
        }
        appendTerminalLines(for: serverID, terminalSummary)
    }

    private func sshDiagnosticHint(for output: String) -> String {
        let lowercasedOutput = output.lowercased()

        if lowercasedOutput.contains("no route to host") {
            return """
            Diagnostic: TCP cannot reach this host/port from the app process. This happens before SSH authentication, so the saved password is not involved.
            The route table can still show an interface such as en8; that only means macOS selected an outgoing interface. The failing nc/ssh connect means link-layer reachability, the server, firewall, or the selected interface is still blocking TCP port 22.
            Compare the Debug Console route/ifconfig/arp/ping/nc results. In Terminal, run the same nc command at the same time: nc -vz -G 3 <host> <port>
            """
        }

        if lowercasedOutput.contains("connection refused") {
            return """
            Diagnostic: the host is reachable, but port 22 refused the TCP connection. Check whether sshd is running and whether the configured port is correct.
            """
        }

        if lowercasedOutput.contains("operation timed out") || lowercasedOutput.contains("connection timed out") {
            return """
            Diagnostic: the host did not respond before the timeout. Check network/VPN reachability, firewall rules, and whether the server is reachable from this Mac.
            """
        }

        if lowercasedOutput.contains("permission denied") {
            return """
            Diagnostic: network routing worked, but authentication failed. Because this check uses BatchMode, password prompts are disabled; use SSH agent/key auth for now.
            """
        }

        if lowercasedOutput.contains("host key verification failed") {
            return """
            Diagnostic: OpenSSH rejected the server host key before authentication. This is usually a stale or changed ~/.ssh/known_hosts entry, not a username/password problem.
            Open the server Debug Console, click Remove Old Host Key, then reconnect and review the current host key prompt.
            """
        }

        return ""
    }
}
