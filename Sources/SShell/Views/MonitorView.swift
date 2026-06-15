import SwiftUI

struct MonitorView: View {
    @EnvironmentObject private var store: AppStore
    let server: ServerProfile

    var body: some View {
        let metrics = store.metrics(for: server)

        List {
            if let error = store.metricError(for: server.id) {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
            }

            ForEach(store.monitorSectionOrder) { section in
                MonitorSectionContent(section: section, metrics: metrics)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
            }
            .onMove { source, destination in
                store.moveMonitorSections(from: source, to: destination)
            }
        }
        .listStyle(.plain)
    }
}

private struct MonitorSectionContent: View {
    let section: MonitorSectionKind
    let metrics: ServerMetricSnapshot

    var body: some View {
        switch section {
        case .cpu:
            MetricTile(
                title: "CPU",
                subtitle: metrics.cpuModel,
                value: DisplayFormatters.percent(metrics.cpu),
                rawValue: metrics.cpuCores > 0 ? String(format: "%.1f / %d cores", metrics.cpu * Double(metrics.cpuCores), metrics.cpuCores) : nil,
                progress: metrics.cpu,
                systemImage: "cpu"
            )
        case .memory:
            MetricTile(
                title: "Memory",
                subtitle: metrics.memoryModel,
                value: DisplayFormatters.percent(metrics.memory),
                rawValue: metrics.memoryTotalGB > 0 ? String(format: "%.1f / %.0f GB", metrics.memoryUsedGB, metrics.memoryTotalGB) : nil,
                progress: metrics.memory,
                systemImage: "memorychip"
            )
        case .network:
            NetworkMetricTile(metrics: metrics)
        case .disk:
            CollapsibleDiskGroup(disks: metrics.disks)
        case .gpu:
            CollapsibleGPUGroup(gpus: metrics.gpus)
        case .processes:
            VStack(alignment: .leading, spacing: 10) {
                Label("Processes", systemImage: "list.bullet.rectangle")
                    .font(.headline)
                if metrics.processes.isEmpty {
                    Text("Top processes will appear when the server is connected.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(metrics.processes.prefix(10)) { process in
                        ProcessRow(
                            pid: String(process.id),
                            name: process.name,
                            cpu: DisplayFormatters.percent(process.cpu),
                            memory: DisplayFormatters.percent(process.memory)
                        )
                    }
                }
            }
            .padding(14)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}

private struct CollapsibleDiskGroup: View {
    let disks: [DiskMetricSnapshot]
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: isExpanded ? 10 : 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12, height: 18, alignment: .top)
                        .padding(.top, 2)
                    Label("Disk", systemImage: "internaldrive")
                        .font(.headline)
                    Spacer()
                    if !isExpanded {
                        Text(disks.isEmpty ? "No disk detected" : "\(disks.count) device\(disks.count == 1 ? "" : "s")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                if disks.isEmpty {
                    Text("Disk usage will appear when the server is connected.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(spacing: 10) {
                        ForEach(disks) { disk in
                            DiskRow(disk: disk)
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct CollapsibleGPUGroup: View {
    let gpus: [GPUMetricSnapshot]
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: isExpanded ? 10 : 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12, height: 18, alignment: .top)
                        .padding(.top, 2)
                    Label("GPU", systemImage: "display")
                        .font(.headline)
                    Spacer()
                    if !isExpanded {
                        if gpus.isEmpty {
                            Text("No GPU detected")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            GPUCompactSummary(gpus: gpus)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                if gpus.isEmpty {
                    Text("GPU load and G-RAM usage will appear when a supported GPU is detected.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(spacing: 10) {
                        ForEach(gpus) { gpu in
                            GPURow(gpu: gpu)
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct MetricTile: View {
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
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Label(title, systemImage: systemImage)
                        .font(.headline)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Button {
                        if rawValue != nil {
                            showsRawValue.toggle()
                        }
                    } label: {
                        Text(displayValue)
                            .font(.title3.weight(.semibold))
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
            ProgressView(value: progress)
            Text(progress > 0.8 ? "Needs attention" : "Normal")
                .font(.caption)
                .foregroundStyle(progress > 0.8 ? .orange : .secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 120)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct NetworkMetricTile: View {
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

    private var fallbackProgress: Double {
        min(max((metrics.inboundKBps + metrics.outboundKBps) / 512, 0), 1)
    }

    private var displayValue: String {
        guard let selectedInterface else {
            return DisplayFormatters.networkRate(metrics.inboundKBps + metrics.outboundKBps)
        }
        guard selectedInterface.speedMbps > 0 else { return "N/A" }
        return DisplayFormatters.percent(selectedInterface.utilization)
    }

    private var progress: Double {
        selectedInterface?.utilization ?? fallbackProgress
    }

    var body: some View {
        let interface = selectedInterface
        let inbound = interface?.inboundKBps ?? metrics.inboundKBps
        let outbound = interface?.outboundKBps ?? metrics.outboundKBps
        let hardwareName = interface?.displayName ?? metrics.networkModel
        let interfaceSubtitle = [hardwareName, interface?.ipv4Address].compactMap { value in
            guard let value, !value.isEmpty else { return nil }
            return value
        }.joined(separator: " · IPv4 ")

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Network", systemImage: "network")
                        .font(.headline)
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
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(displayValue)
                        .font(.title3.weight(.semibold))
                    Text("In \(DisplayFormatters.networkRate(inbound)) / Out \(DisplayFormatters.networkRate(outbound))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            ProgressView(value: progress)

            if let interface, interface.speedMbps > 0 {
                Text(String(format: "%.0f Mbps capacity", interface.speedMbps))
                    .font(.caption)
                    .foregroundStyle(progress > 0.8 ? .orange : .secondary)
            } else {
                Text("Unknown bandwidth")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 120)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func cycleInterface() {
        let interfaces = metrics.networkInterfaces
        guard interfaces.count > 1 else { return }
        selectedInterfaceIndex = (safeInterfaceIndex + 1) % interfaces.count
    }
}

private struct DiskRow: View {
    let disk: DiskMetricSnapshot
    @State private var showsRawValue = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Disk \(disk.id)")
                        .font(.headline)
                    Text(disk.model)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    showsRawValue.toggle()
                } label: {
                    Text(showsRawValue ? String(format: "%.0f / %.0f GB", disk.usedGB, disk.totalGB) : DisplayFormatters.percent(disk.used))
                        .font(.title3.weight(.semibold))
                }
                .buttonStyle(.plain)
            }

            LabeledProgress(
                label: "Used",
                value: disk.used,
                rawValue: String(format: "%.0f / %.0f GB", disk.usedGB, disk.totalGB)
            )
        }
        .padding(12)
        .background(Color(nsColor: .textBackgroundColor).opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct GPUCompactSummary: View {
    let gpus: [GPUMetricSnapshot]

    var body: some View {
        VStack(alignment: .trailing, spacing: 5) {
            ForEach(gpus) { gpu in
                HStack(spacing: 6) {
                    Text("GPU \(gpu.id)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(width: 42, alignment: .trailing)
                    ProgressView(value: gpu.load)
                        .frame(width: 72)
                    Text(DisplayFormatters.percent(gpu.load))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 36, alignment: .trailing)
                }
            }
        }
    }
}

private struct GPURow: View {
    let gpu: GPUMetricSnapshot

    private var modelLine: String {
        guard let cudaVersion = gpu.cudaVersion else { return gpu.model }
        return "\(gpu.model) · CUDA \(cudaVersion)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: "display")
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("GPU \(gpu.id)")
                        .font(.headline)
                    Text(modelLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text(DisplayFormatters.percent(gpu.load))
                    .font(.title3.weight(.semibold))
            }

            VStack(spacing: 5) {
                LabeledProgress(label: "Load", value: gpu.load)
                LabeledProgress(
                    label: "G-RAM",
                    value: gpu.memoryUsage,
                    rawValue: String(format: "%.1f / %.0f GB", gpu.memoryUsedGB, gpu.memoryTotalGB)
                )
            }
        }
        .padding(12)
        .background(Color(nsColor: .textBackgroundColor).opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct LabeledProgress: View {
    let label: String
    let value: Double
    var rawValue: String?
    @State private var showsRawValue = false

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 46, alignment: .leading)
            ProgressView(value: value)
            Button {
                if rawValue != nil {
                    showsRawValue.toggle()
                }
            } label: {
                Text(showsRawValue ? rawValue ?? DisplayFormatters.percent(value) : DisplayFormatters.percent(value))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 86, alignment: .trailing)
            }
            .buttonStyle(.plain)
            .disabled(rawValue == nil)
        }
    }
}

private struct ProcessRow: View {
    let pid: String
    let name: String
    let cpu: String
    let memory: String

    var body: some View {
        HStack {
            Text(pid)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .leading)
            Text(name)
            Spacer()
            Text(cpu)
                .frame(width: 54, alignment: .trailing)
            Text(memory)
                .foregroundStyle(.secondary)
                .frame(width: 76, alignment: .trailing)
        }
        .font(.callout)
    }
}
