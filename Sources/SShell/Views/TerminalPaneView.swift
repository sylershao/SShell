import SwiftUI

struct TerminalPaneView: View {
    @EnvironmentObject private var store: AppStore
    let server: ServerProfile

    private var terminalLines: [String] {
        [
            "Last login: Thu Jun 11 09:42:18 on ssh",
            "Connecting to \(server.connectionString)",
            "Authentication: \(server.authMethod.rawValue)",
            "",
            "\(server.username)@\(server.name):~$ uptime",
            " 09:44:31 up 24 days,  3:18,  2 users,  load average: 0.31, 0.42, 0.37",
            "\(server.username)@\(server.name):~$ systemctl status app",
            "● app.service - SShell preview service",
            "   Loaded: loaded (/etc/systemd/system/app.service; enabled)",
            "   Active: active (running) since Thu 2026-06-11 08:12:02 CST",
            "\(server.username)@\(server.name):~$"
        ]
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Label("/home/\(server.username)", systemImage: "folder")
                    .foregroundStyle(.secondary)
                Spacer()
                Button {} label: {
                    Label("Split", systemImage: "square.split.2x1")
                }
                Button {} label: {
                    Label("Clear", systemImage: "eraser")
                }
            }
            .font(.callout)
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.regularMaterial)

            ScrollView {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(terminalLines.enumerated()), id: \.offset) { _, line in
                        Text(line.isEmpty ? " " : line)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .font(.system(size: store.terminalFontSize, weight: .regular, design: .monospaced))
                .foregroundStyle(Color(red: 0.86, green: 0.93, blue: 0.88))
                .padding(16)
            }
            .background(Color(red: 0.06, green: 0.07, blue: 0.08))
        }
    }
}

