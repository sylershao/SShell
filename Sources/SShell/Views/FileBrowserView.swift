import SwiftUI

struct FileBrowserView: View {
    let server: ServerProfile

    private let files = [
        RemoteFileItem(name: "projects", path: "/home/user/projects", size: 0, isDirectory: true, modifiedAt: Date(timeIntervalSinceNow: -1800)),
        RemoteFileItem(name: "logs", path: "/home/user/logs", size: 0, isDirectory: true, modifiedAt: Date(timeIntervalSinceNow: -4200)),
        RemoteFileItem(name: "notes.txt", path: "/home/user/notes.txt", size: 2340, isDirectory: false, modifiedAt: Date(timeIntervalSinceNow: -7200)),
        RemoteFileItem(name: "archive.tar.gz", path: "/home/user/archive.tar.gz", size: 18_240_000, isDirectory: false, modifiedAt: Date(timeIntervalSinceNow: -12600))
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ToolbarPillButton(title: "Back", systemImage: "chevron.left", showsTitle: false) {}
                ToolbarPillButton(title: "Forward", systemImage: "chevron.right", showsTitle: false) {}
                ToolbarPillButton(title: "Up One Level", systemImage: "arrow.up", showsTitle: false) {}

                ToolbarStaticPill(text: "/home/\(server.username)")

                Spacer()

                ToolbarPillButton(title: "New Folder", systemImage: "folder.badge.plus", showsTitle: false) {}
                ToolbarPillButton(title: "New TXT File", systemImage: "doc.badge.plus", showsTitle: false) {}

                ToolbarPillButton(title: "Upload", systemImage: "square.and.arrow.up") {}
                ToolbarPillButton(title: "Download", systemImage: "square.and.arrow.down") {}
            }
            .padding(12)
            .background(.bar)

            Table(files) {
                TableColumn("Name") { item in
                    Label(item.name, systemImage: item.isDirectory ? "folder" : "doc")
                }
                TableColumn("Path", value: \.path)
                TableColumn("Size") { item in
                    Text(item.isDirectory ? "--" : ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
                        .foregroundStyle(.secondary)
                }
                TableColumn("Modified") { item in
                    Text(DisplayFormatters.relativeDate.localizedString(for: item.modifiedAt, relativeTo: Date()))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
