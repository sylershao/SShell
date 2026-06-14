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

            if let server = store.debugConsoleHostKeyRepairServer {
                HostKeyRepairBanner(
                    server: server,
                    isRunning: store.isHostKeyRepairRunning(for: server.id)
                ) {
                    store.removeKnownHostForDebugConsoleServer()
                }
                Divider()
            }

            if let server = store.debugConsoleAuthenticationRepairServer {
                AuthenticationRepairBanner(server: server) {
                    store.editPasswordForDebugConsoleServer()
                } onForgetPassword: {
                    store.forgetPasswordForDebugConsoleServer()
                }
                Divider()
            }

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

private struct AuthenticationRepairBanner: View {
    let server: ServerProfile
    let onUpdatePassword: () -> Void
    let onForgetPassword: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "lock.trianglebadge.exclamationmark")
                .font(.title3)
                .foregroundStyle(.red)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 3) {
                Text("Password authentication failed")
                    .font(.subheadline.weight(.semibold))
                Text("\(server.name) may be using an old saved password in Keychain.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            Button {
                onForgetPassword()
            } label: {
                Label("Forget Saved Password", systemImage: "key.slash")
            }

            Button {
                onUpdatePassword()
            } label: {
                Label("Update Password", systemImage: "square.and.pencil")
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.thinMaterial)
    }
}

private struct HostKeyRepairBanner: View {
    let server: ServerProfile
    let isRunning: Bool
    let action: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "key.horizontal")
                .font(.title3)
                .foregroundStyle(.orange)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 3) {
                Text("Host key verification failed")
                    .font(.subheadline.weight(.semibold))
                Text("\(server.name) (\(server.connectionString)) has an old or changed known_hosts entry.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            Button {
                action()
            } label: {
                if isRunning {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Label("Remove Old Host Key", systemImage: "trash")
                }
            }
            .disabled(isRunning)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.thinMaterial)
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
