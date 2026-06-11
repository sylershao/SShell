import SwiftUI

struct MonitorView: View {
    @EnvironmentObject private var store: AppStore
    let server: ServerProfile

    var body: some View {
        let metrics = store.metrics(for: server)

        ScrollView {
            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    MetricTile(
                        title: "CPU",
                        subtitle: metrics.cpuModel,
                        value: DisplayFormatters.percent(metrics.cpu),
                        progress: metrics.cpu,
                        systemImage: "cpu"
                    )
                    MetricTile(
                        title: "Memory",
                        subtitle: metrics.memoryModel,
                        value: DisplayFormatters.percent(metrics.memory),
                        progress: metrics.memory,
                        systemImage: "memorychip"
                    )
                }
                GridRow {
                    MetricTile(
                        title: "Disk",
                        subtitle: metrics.diskModel,
                        value: DisplayFormatters.percent(metrics.disk),
                        progress: metrics.disk,
                        systemImage: "internaldrive"
                    )
                    MetricTile(
                        title: "Network",
                        subtitle: metrics.networkModel,
                        value: DisplayFormatters.networkRate(metrics.inboundKBps),
                        detail: "Out \(DisplayFormatters.networkRate(metrics.outboundKBps))",
                        progress: min(metrics.inboundKBps / 512, 1),
                        systemImage: "network"
                    )
                }
            }
            .padding(18)

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("GPU", systemImage: "display")
                        .font(.headline)
                    Spacer()
                    Text(metrics.gpus.isEmpty ? "No GPU detected" : "\(metrics.gpus.count) device\(metrics.gpus.count == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if metrics.gpus.isEmpty {
                    Text("GPU load and G-RAM usage will appear when a supported GPU is detected.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ForEach(metrics.gpus) { gpu in
                        GPURow(gpu: gpu)
                    }
                }
            }
            .padding(16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(.horizontal, 18)
            .padding(.bottom, 12)

            VStack(alignment: .leading, spacing: 10) {
                Text("Process Preview")
                    .font(.headline)
                ProcessRow(pid: "1428", name: "nginx", cpu: "2.8%", memory: "124 MB")
                ProcessRow(pid: "2174", name: "postgres", cpu: "8.3%", memory: "1.2 GB")
                ProcessRow(pid: "3051", name: "app-worker", cpu: "14.1%", memory: "640 MB")
            }
            .padding(16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
        }
    }
}

private struct MetricTile: View {
    let title: String
    let subtitle: String
    let value: String
    var detail: String?
    let progress: Double
    let systemImage: String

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
                    Text(value)
                        .font(.title3.weight(.semibold))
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

private struct GPURow: View {
    let gpu: GPUMetricSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("GPU \(gpu.id)")
                        .font(.headline)
                    Text(gpu.model)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(DisplayFormatters.percent(gpu.load))
                        .font(.title3.weight(.semibold))
                    Text(String(format: "G-RAM %.1f / %.0f GB", gpu.memoryUsedGB, gpu.memoryTotalGB))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 5) {
                LabeledProgress(label: "Load", value: gpu.load)
                LabeledProgress(label: "G-RAM", value: gpu.memoryUsage)
            }
        }
        .padding(12)
        .background(Color(nsColor: .textBackgroundColor).opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct LabeledProgress: View {
    let label: String
    let value: Double

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 46, alignment: .leading)
            ProgressView(value: value)
            Text(DisplayFormatters.percent(value))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 38, alignment: .trailing)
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
