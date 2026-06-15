import SwiftUI

struct InspectorView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let server = store.selectedServer {
                Picker("Inspector Mode", selection: $store.inspectorMode) {
                    ForEach(InspectorMode.allCases) { mode in
                        Label(mode.rawValue, systemImage: mode.systemImage)
                            .tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 12)
                .padding(.vertical, 10)

                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        switch store.inspectorMode {
                        case .monitor:
                            InspectorMonitorPanel(server: server)
                        case .details:
                            InspectorDetailsPanel(server: server)
                        }
                    }
                    .padding(14)
                }

                if store.showQuickCommands || store.showConnectionFooter {
                    Divider()
                }

                VStack(alignment: .leading, spacing: 14) {
                    if store.showQuickCommands {
                        QuickCommandsPanel(server: server)
                    }

                    if store.showConnectionFooter {
                        ConnectionFooter(server: server)
                    }
                }
                .padding(14)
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

private struct InspectorMonitorPanel: View {
    @EnvironmentObject private var store: AppStore
    let server: ServerProfile

    var body: some View {
        let metrics = store.metrics(for: server)

        DetailSection(title: "Monitor") {
            VStack(spacing: 10) {
                if let error = store.metricError(for: server.id) {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                InspectorMetricRow(
                    title: "CPU",
                    subtitle: metrics.cpuModel,
                    value: DisplayFormatters.percent(metrics.cpu),
                    rawValue: metrics.cpuCores > 0 ? String(format: "%.1f / %d cores", metrics.cpu * Double(metrics.cpuCores), metrics.cpuCores) : nil,
                    progress: metrics.cpu,
                    systemImage: "cpu"
                )
                InspectorMetricRow(
                    title: "Memory",
                    subtitle: metrics.memoryModel,
                    value: DisplayFormatters.percent(metrics.memory),
                    rawValue: metrics.memoryTotalGB > 0 ? String(format: "%.1f / %.0f GB", metrics.memoryUsedGB, metrics.memoryTotalGB) : nil,
                    progress: metrics.memory,
                    systemImage: "memorychip"
                )
                InspectorDiskGroup(disks: metrics.disks)
                InspectorNetworkMetricRow(metrics: metrics)

                InspectorGPUGroup(gpus: metrics.gpus)
            }
        }
    }
}

private struct InspectorDiskGroup: View {
    let disks: [DiskMetricSnapshot]
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: isExpanded ? 8 : 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 11, height: 17, alignment: .top)
                        .padding(.top, 2)
                    Label("Disk", systemImage: "internaldrive")
                        .font(.callout.weight(.medium))
                    Spacer()
                    if !isExpanded {
                        Text(disks.isEmpty ? "No disk detected" : "\(disks.count)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                if disks.isEmpty {
                    Text("No disk detected")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 8) {
                        ForEach(disks) { disk in
                            InspectorMetricRow(
                                title: "Disk \(disk.id)",
                                subtitle: disk.model,
                                value: DisplayFormatters.percent(disk.used),
                                rawValue: String(format: "%.0f / %.0f GB", disk.usedGB, disk.totalGB),
                                progress: disk.used,
                                systemImage: "internaldrive"
                            )
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(
            Color(nsColor: .textBackgroundColor).opacity(0.48),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
    }
}

private struct InspectorGPUGroup: View {
    let gpus: [GPUMetricSnapshot]
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: isExpanded ? 8 : 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 11, height: 17, alignment: .top)
                        .padding(.top, 2)
                    Label("GPU", systemImage: "display")
                        .font(.callout.weight(.medium))
                    Spacer()
                    if !isExpanded {
                        if gpus.isEmpty {
                            Text("No GPU detected")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            InspectorGPUCompactSummary(gpus: gpus)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                if gpus.isEmpty {
                    Text("No GPU detected")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 8) {
                        ForEach(gpus) { gpu in
                            InspectorGPURow(gpu: gpu)
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(
            Color(nsColor: .textBackgroundColor).opacity(0.48),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
    }
}

private struct InspectorMetricRow: View {
    let title: String
    let subtitle: String
    let value: String
    var detail: String?
    var rawValue: String?
    let progress: Double
    let systemImage: String
    @State private var showsRawValue = false

    private var displayValue: String {
        if showsRawValue, let rawValue {
            return rawValue
        }
        return value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label(title, systemImage: systemImage)
                    .font(.callout.weight(.medium))
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Button {
                        if rawValue != nil {
                            showsRawValue.toggle()
                        }
                    } label: {
                        Text(displayValue)
                            .font(.callout.monospacedDigit().weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .disabled(rawValue == nil)
                    if let detail {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            ProgressView(value: progress)
        }
        .padding(10)
        .background(
            Color(nsColor: .textBackgroundColor).opacity(0.48),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
    }
}

private struct InspectorNetworkMetricRow: View {
    let metrics: ServerMetricSnapshot
    @State private var selectedInterfaceIndex = 0

    private var selectedInterface: NetworkInterfaceMetricSnapshot? {
        guard !metrics.networkInterfaces.isEmpty else { return nil }
        return metrics.networkInterfaces[safeInterfaceIndex]
    }

    private var safeInterfaceIndex: Int {
        guard !metrics.networkInterfaces.isEmpty else { return 0 }
        return min(max(selectedInterfaceIndex, 0), metrics.networkInterfaces.count - 1)
    }

    var body: some View {
        let interface = selectedInterface
        let inbound = interface?.inboundKBps ?? metrics.inboundKBps
        let outbound = interface?.outboundKBps ?? metrics.outboundKBps
        let progress = interface?.utilization ?? min(max((inbound + outbound) / 512, 0), 1)
        let value = networkValue(for: interface)
        let interfaceSubtitle = [interface?.displayName ?? metrics.networkModel, interface?.ipv4Address].compactMap { value in
            guard let value, !value.isEmpty else { return nil }
            return value
        }.joined(separator: " · IPv4 ")

        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label("Network", systemImage: "network")
                    .font(.callout.weight(.medium))
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text(value)
                        .font(.callout.monospacedDigit().weight(.semibold))
                    Text("In \(DisplayFormatters.networkRate(inbound)) / Out \(DisplayFormatters.networkRate(outbound))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Text(interfaceSubtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                    cycleInterface()
                }
                .help(metrics.networkInterfaces.count < 2 ? "Network interface" : "Switch Network Interface")
            ProgressView(value: progress)
        }
        .padding(10)
        .background(
            Color(nsColor: .textBackgroundColor).opacity(0.48),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
    }

    private func cycleInterface() {
        let interfaces = metrics.networkInterfaces
        guard interfaces.count > 1 else { return }
        selectedInterfaceIndex = (safeInterfaceIndex + 1) % interfaces.count
    }

    private func networkValue(for interface: NetworkInterfaceMetricSnapshot?) -> String {
        guard let interface, interface.speedMbps > 0 else { return "N/A" }
        return DisplayFormatters.percent(interface.utilization)
    }
}

private struct InspectorGPUCompactSummary: View {
    let gpus: [GPUMetricSnapshot]

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            ForEach(gpus) { gpu in
                HStack(spacing: 5) {
                    Text("GPU \(gpu.id)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    ProgressView(value: gpu.load)
                        .frame(width: 54)
                    Text(DisplayFormatters.percent(gpu.load))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
            }
        }
    }
}

private struct InspectorGPURow: View {
    let gpu: GPUMetricSnapshot

    private var modelLine: String {
        guard let cudaVersion = gpu.cudaVersion else { return gpu.model }
        return "\(gpu.model) · CUDA \(cudaVersion)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: "display")
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("GPU \(gpu.id)")
                        .font(.callout.weight(.medium))
                    Text(modelLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text(DisplayFormatters.percent(gpu.load))
                    .font(.callout.monospacedDigit().weight(.semibold))
            }
            InspectorProgressRow(label: "Load", value: gpu.load)
            InspectorProgressRow(
                label: "G-RAM",
                value: gpu.memoryUsage,
                rawValue: String(format: "%.1f / %.0f GB", gpu.memoryUsedGB, gpu.memoryTotalGB)
            )
        }
        .padding(10)
        .background(
            Color(nsColor: .textBackgroundColor).opacity(0.48),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
    }
}

private struct InspectorProgressRow: View {
    let label: String
    let value: Double
    var rawValue: String?
    @State private var showsRawValue = false

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 42, alignment: .leading)
            ProgressView(value: value)
            Button {
                if rawValue != nil {
                    showsRawValue.toggle()
                }
            } label: {
                Text(showsRawValue ? rawValue ?? DisplayFormatters.percent(value) : DisplayFormatters.percent(value))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 78, alignment: .trailing)
            }
            .buttonStyle(.plain)
            .disabled(rawValue == nil)
        }
    }
}

private struct InspectorDetailsPanel: View {
    @EnvironmentObject private var store: AppStore
    let server: ServerProfile

    var body: some View {
        let metrics = store.metrics(for: server)

        VStack(alignment: .leading, spacing: 18) {
            DetailSection(title: "Connection") {
                InspectorField(label: "Status", value: server.status.label)
                InspectorField(label: "Target", value: server.connectionString)
                if let latency = server.latencyMilliseconds {
                    InspectorField(label: "Latency", value: "\(latency) ms")
                }
                if let error = store.metricError(for: server.id) {
                    InspectorField(label: "Metrics", value: error)
                }
            }

            DetailSection(title: "Tags") {
                FlowTags(tags: server.tags)
            }

            DetailSection(title: "Tunnels") {
                InspectorField(label: "Local", value: "127.0.0.1:5432")
                InspectorField(label: "Remote", value: "db.internal:5432")
                InspectorField(label: "Status", value: "Stopped")
            }

            DetailSection(title: "Top 10 Processes") {
                if metrics.processes.isEmpty {
                    Text("No process data")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 6) {
                        ForEach(metrics.processes.prefix(10)) { process in
                            TopProcessInfoRow(process: process)
                        }
                    }
                }
            }
        }
    }
}

private struct TopProcessInfoRow: View {
    let process: ProcessMetricSnapshot

    var body: some View {
        HStack(spacing: 8) {
            Text(String(process.id))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 48, alignment: .leading)
            Text(process.name)
                .lineLimit(1)
            Spacer()
            Text(DisplayFormatters.percent(process.cpu))
                .font(.caption.monospacedDigit())
                .frame(width: 42, alignment: .trailing)
            Text(DisplayFormatters.percent(process.memory))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 42, alignment: .trailing)
        }
        .font(.caption)
    }
}

private struct QuickCommandsPanel: View {
    @EnvironmentObject private var store: AppStore
    let server: ServerProfile

    private let columns = [
        GridItem(.flexible(minimum: 88), spacing: 8),
        GridItem(.flexible(minimum: 88), spacing: 8)
    ]

    private var displayLimit: Int {
        max(store.quickCommandRows, 1) * columns.count
    }

    var body: some View {
        DetailSection(title: "Quick Commands") {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                if store.selectedTab?.kind == .files {
                    ForEach(Array(store.recentFileLocations(for: server).prefix(displayLimit)), id: \.self) { path in
                        QuickPathTile(path: path) {
                            if let selectedTab = store.selectedTab {
                                store.setFileBrowserPath(path, for: selectedTab.id)
                            }
                        }
                    }
                } else {
                    ForEach(Array(store.snippets.prefix(displayLimit))) { snippet in
                        QuickCommandTile(snippet: snippet) {
                            store.runQuickCommand(snippet)
                        }
                    }
                }
            }
        }
    }
}

private struct QuickCommandTile: View {
    let snippet: CommandSnippet
    let action: () -> Void

    private var systemImage: String {
        if snippet.tags.contains("gpu") { return "display" }
        if snippet.tags.contains("disk") { return "externaldrive" }
        if snippet.tags.contains("memory") { return "memorychip" }
        if snippet.tags.contains("network") { return "network" }
        if snippet.tags.contains("logs") { return "doc.text.magnifyingglass" }
        if snippet.tags.contains("container") { return "shippingbox" }
        if snippet.tags.contains("process") { return "list.bullet.rectangle" }
        return "chevron.right.square"
    }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: systemImage)
                    .foregroundStyle(.secondary)
                    .frame(width: 14, height: 14)
                VStack(alignment: .leading, spacing: 2) {
                    Text(snippet.title)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(snippet.command)
                        .font(.caption2.monospaced())
                        .foregroundStyle(Color.secondary.opacity(0.72))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.55))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
            }
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(snippet.command)
    }
}

private struct QuickPathTile: View {
    let path: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: "folder")
                    .foregroundStyle(.secondary)
                    .frame(width: 14, height: 14)
                Text(path)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.55))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
            }
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(path)
    }
}

private struct ConnectionFooter: View {
    let server: ServerProfile

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DetailSection(title: "Connection") {
                InspectorField(label: "Target", value: server.connectionString)
                if let latency = server.latencyMilliseconds {
                    InspectorField(label: "Latency", value: "\(latency) ms")
                }
            }
        }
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
                .frame(width: 58, alignment: .leading)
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
