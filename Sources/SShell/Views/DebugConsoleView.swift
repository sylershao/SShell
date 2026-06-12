import SwiftUI

struct DebugConsoleView: View {
    @EnvironmentObject private var store: AppStore

    private var displayEntries: [DebugLogEntry] {
        Array(store.debugConsoleEntries.reversed())
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Label(title, systemImage: "ladybug")
                    .font(.headline)
                Spacer()
                Button {
                    store.copyDebugLog()
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                Button(role: .destructive) {
                    store.clearDebugLog()
                } label: {
                    Label("Clear", systemImage: "trash")
                }
            }
            .padding(12)
            .background(.bar)

            Divider()

            if store.debugConsoleEntries.isEmpty {
                EmptyStateView(
                    title: "No Debug Output",
                    systemImage: "ladybug",
                    description: "SSH commands, stdout, stderr, and app diagnostics will appear here."
                )
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(displayEntries) { entry in
                            DebugLogRow(entry: entry)
                        }
                    }
                    .padding(14)
                }
                .background(Color(nsColor: .textBackgroundColor))
            }
        }
    }

    private var title: String {
        guard let serverID = store.debugConsoleServerID,
              let server = store.server(for: serverID)
        else { return "Debug Console" }
        return "Debug Console - \(server.name)"
    }
}

private struct DebugLogRow: View {
    let entry: DebugLogEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(entry.timestamp, style: .time)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(entry.level.rawValue)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(levelColor)
                Text(entry.category)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }

            Text(entry.message)
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var levelColor: Color {
        switch entry.level {
        case .info:
            return .secondary
        case .warning:
            return .orange
        case .error:
            return .red
        }
    }
}
