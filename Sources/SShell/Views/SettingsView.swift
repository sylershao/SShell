import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        TabView(selection: $store.selectedSettingsTab) {
            AppearanceSettingsTab()
                .tag(SettingsTab.appearance)
                .tabItem {
                    Label("Appearance", systemImage: "paintpalette")
                }

            QuickCommandsSettingsTab()
                .tag(SettingsTab.quickCommands)
                .tabItem {
                    Label("Quick Commands", systemImage: "chevron.right.square")
                }

            ConnectionSettingsTab()
                .tag(SettingsTab.connection)
                .tabItem {
                    Label("Connection", systemImage: "network")
                }

            FilesSettingsTab()
                .tag(SettingsTab.files)
                .tabItem {
                    Label("Files", systemImage: "folder")
                }

            WorkspaceSettingsTab()
                .tag(SettingsTab.workspace)
                .tabItem {
                    Label("Workspace", systemImage: "rectangle.split.2x1")
                }

            ImportExportSettingsTab()
                .tag(SettingsTab.importExport)
                .tabItem {
                    Label("Import / Export", systemImage: "square.and.arrow.up.on.square")
                }
        }
        .padding(18)
    }
}

private struct AppearanceSettingsTab: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        SettingsTabScroll {
            GlassSettingsSection(title: "Interface") {
                SettingsControlRow(
                    systemImage: "sparkles",
                    title: "Reduce glass intensity",
                    subtitle: "Use quieter materials in dense panes."
                ) {
                    Toggle("", isOn: $store.reducedGlass)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                SettingsControlRow(
                    systemImage: "textformat.size",
                    title: "Terminal font size",
                    subtitle: "Adjust terminal text and prompt size."
                ) {
                    HStack(spacing: 10) {
                        Slider(value: $store.terminalFontSize, in: 11...18, step: 1)
                            .frame(width: 160)
                        Text("\(Int(store.terminalFontSize))")
                            .font(.callout.monospacedDigit().weight(.medium))
                            .frame(width: 28, alignment: .trailing)
                    }
                }

                SettingsControlRow(
                    systemImage: "bolt.rectangle",
                    title: "Show Quick Commands",
                    subtitle: "Show quick actions in the inspector footer."
                ) {
                    Toggle("", isOn: $store.showQuickCommands)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                SettingsControlRow(
                    systemImage: "info.circle",
                    title: "Show Connection Footer",
                    subtitle: "Show compact connection details under quick commands."
                ) {
                    Toggle("", isOn: $store.showConnectionFooter)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }
        }
    }
}

private struct QuickCommandsSettingsTab: View {
    @EnvironmentObject private var store: AppStore

    private let recommendations: [(String, String, [String])] = [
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

    var body: some View {
        SettingsTabScroll {
            GlassSettingsSection(title: "Display") {
                SettingsControlRow(
                    systemImage: "bolt.rectangle",
                    title: "Show Quick Commands",
                    subtitle: "Show quick actions in the inspector footer."
                ) {
                    Toggle("", isOn: $store.showQuickCommands)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                SettingsControlRow(
                    systemImage: "rectangle.grid.2x2",
                    title: "Rows shown",
                    subtitle: "Limit how many quick command rows are visible."
                ) {
                    Picker("", selection: $store.quickCommandRows) {
                        ForEach(AppStore.quickCommandRowOptions, id: \.self) { rows in
                            Text("\(rows) \(rows == 1 ? "row" : "rows")").tag(rows)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 92)
                }
            }

            GlassSettingsSection(title: "Recommended") {
                ForEach(recommendations, id: \.0) { item in
                    HStack(spacing: 10) {
                        Image(systemName: "chevron.right.square")
                            .foregroundStyle(.secondary)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.0)
                            Text(item.1)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        let isAdded = store.snippets.contains { $0.command == item.1 }
                        Button {
                            store.addQuickCommand(title: item.0, command: item.1, tags: item.2)
                        } label: {
                            Image(systemName: isAdded ? "checkmark" : "plus")
                        }
                        .buttonStyle(.borderless)
                        .disabled(isAdded)
                    }
                }
            }

            GlassSettingsSection(title: "Custom") {
                ForEach($store.snippets) { $snippet in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            TextField("Title", text: $snippet.title)
                            Button {
                                store.deleteQuickCommand(snippet.id)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .help("Delete Command")
                        }
                        TextField("Command", text: $snippet.command)
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(Color.secondary.opacity(0.78))
                    }
                    .padding(.vertical, 6)
                }

                Button {
                    store.addQuickCommand()
                } label: {
                    Label("Add Command", systemImage: "plus")
                }
            }
        }
    }
}

private struct ConnectionSettingsTab: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        SettingsTabScroll {
            GlassSettingsSection(title: "Refresh") {
                SettingsControlRow(
                    systemImage: "arrow.clockwise",
                    title: "Monitor refresh",
                    subtitle: "How often the inspector reads live server metrics."
                ) {
                    HStack(spacing: 10) {
                        Slider(value: $store.monitorRefreshIntervalSeconds, in: 1...60, step: 1)
                            .frame(width: 160)
                        Text("\(Int(store.monitorRefreshIntervalSeconds)) s")
                            .font(.callout.monospacedDigit().weight(.medium))
                            .frame(width: 42, alignment: .trailing)
                    }
                }
            }

            GlassSettingsSection(title: "Idle Disconnect") {
                SettingsControlRow(
                    systemImage: "timer",
                    title: "Disconnect idle servers",
                    subtitle: "Close inactive SSH sessions after this duration."
                ) {
                    Picker("", selection: $store.idleDisconnectSeconds) {
                        Text("Never").tag(0.0)
                        Text("1 minute").tag(60.0)
                        Text("5 minutes").tag(300.0)
                        Text("15 minutes").tag(900.0)
                        Text("30 minutes").tag(1800.0)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 132)
                }
            }

            GlassSettingsSection(title: "Security") {
                SettingsControlRow(
                    systemImage: "key",
                    title: "Prefer SSH agent",
                    subtitle: "Use the system ssh-agent when available."
                ) {
                    Toggle("", isOn: $store.preferSSHAgent)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                SettingsControlRow(
                    systemImage: "lock.shield",
                    title: "Confirm before saving passwords",
                    subtitle: "Ask before writing password credentials to Keychain."
                ) {
                    Toggle("", isOn: $store.confirmBeforeSavingPasswords)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }
        }
    }
}

private struct FilesSettingsTab: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        SettingsTabScroll {
            GlassSettingsSection(title: "Remote Directory Cache") {
                SettingsControlRow(
                    systemImage: "arrow.clockwise.circle",
                    title: "Folder refresh",
                    subtitle: "How often open file panes re-read cached remote folders."
                ) {
                    Picker("", selection: $store.fileBrowserRefreshIntervalSeconds) {
                        ForEach(AppStore.fileBrowserRefreshIntervalOptions, id: \.self) { seconds in
                            Text(Self.label(for: seconds)).tag(seconds)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 112)
                }
            }
        }
    }

    private static func label(for seconds: Double) -> String {
        if seconds >= 60 {
            return "1 minute"
        }
        if seconds == 1 {
            return "1 second"
        }
        return "\(Int(seconds)) seconds"
    }
}

private struct WorkspaceSettingsTab: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        SettingsTabScroll {
            GlassSettingsSection(title: "Saved Layouts") {
                if store.savedLayouts.isEmpty {
                    Text("No saved layouts")
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                } else {
                    VStack(spacing: 7) {
                        ForEach(store.savedLayouts) { layout in
                            WorkspaceLayoutRow(layout: layout)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                }
            }
        }
    }
}

private struct WorkspaceLayoutRow: View {
    @EnvironmentObject private var store: AppStore
    let layout: SavedWorkspaceLayout

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "rectangle.3.group")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 20)

            Text(layout.name)
                .font(.callout)
                .lineLimit(1)

            Spacer(minLength: 16)

            HStack(spacing: 6) {
                Button {
                    store.restoreLayout(layout.id)
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.borderless)
                .help("Restore Layout")

                Button {
                    store.deleteWorkspaceLayout(layout.id)
                } label: {
                    Image(systemName: "trash")
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.borderless)
                .help("Delete Layout")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(
            Color(nsColor: .controlBackgroundColor).opacity(0.72),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(Color(nsColor: .separatorColor).opacity(0.28), lineWidth: 0.5)
        }
    }
}

private struct ImportExportSettingsTab: View {
    @EnvironmentObject private var store: AppStore
    @State private var statusMessage = "Ready"
    @State private var isError = false

    var body: some View {
        SettingsTabScroll {
            GlassSettingsSection(title: "Settings File") {
                SettingsControlRow(
                    systemImage: "square.and.arrow.up",
                    title: "Export settings",
                    subtitle: "Save preferences, servers, quick commands, and saved layouts as a .conf file."
                ) {
                    Button {
                        exportSettings()
                    } label: {
                        Label("Export", systemImage: "square.and.arrow.up")
                    }
                }

                SettingsControlRow(
                    systemImage: "square.and.arrow.down",
                    title: "Import settings",
                    subtitle: "Load a .conf file and replace current local settings. Passwords are not imported."
                ) {
                    Button {
                        importSettings()
                    } label: {
                        Label("Import", systemImage: "square.and.arrow.down")
                    }
                }
            }

            GlassSettingsSection(title: "Status") {
                HStack(spacing: 10) {
                    Image(systemName: isError ? "exclamationmark.triangle" : "checkmark.circle")
                        .foregroundStyle(isError ? Color.orange : Color.green)
                    Text(statusMessage)
                        .foregroundStyle(isError ? Color.orange : Color.secondary)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
        }
    }

    private func exportSettings() {
        let panel = NSSavePanel()
        panel.title = "Export SShell Settings"
        panel.nameFieldStringValue = "SShell.conf"
        panel.allowedContentTypes = [Self.confContentType]
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.exportSettings(to: url)
            isError = false
            statusMessage = "Exported settings to \(url.lastPathComponent)."
        } catch {
            isError = true
            statusMessage = error.localizedDescription
        }
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.title = "Import SShell Settings"
        panel.allowedContentTypes = [Self.confContentType]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.importSettings(from: url)
            store.selectedSettingsTab = .importExport
            isError = false
            statusMessage = "Imported settings from \(url.lastPathComponent). Passwords stay in Keychain and are not included in .conf files."
        } catch {
            isError = true
            statusMessage = error.localizedDescription
        }
    }

    private static var confContentType: UTType {
        UTType(filenameExtension: "conf") ?? .plainText
    }
}

private struct SettingsTabScroll<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                content()
            }
            .padding(.top, 10)
            .padding(.bottom, 16)
        }
    }
}

private struct GlassSettingsSection<Content: View>: View {
    @EnvironmentObject private var store: AppStore
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            VStack(spacing: 0) {
                content()
            }
            .padding(.vertical, 6)
            .background(
                store.reducedGlass ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor)) : AnyShapeStyle(.regularMaterial),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color(nsColor: .separatorColor).opacity(0.35), lineWidth: 0.5)
            }
        }
    }
}

private struct SettingsControlRow<Control: View>: View {
    let systemImage: String
    let title: String
    let subtitle: String
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.medium))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 18)

            control()
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }
}
