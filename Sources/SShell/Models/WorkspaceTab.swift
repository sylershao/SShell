import Foundation

enum WorkspaceTabKind: String, CaseIterable, Identifiable {
    case terminal = "Terminal"
    case files = "Files"
    case monitor = "Monitor"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .terminal:
            return "terminal"
        case .files:
            return "folder"
        case .monitor:
            return "waveform.path.ecg"
        }
    }
}

struct WorkspaceTab: Identifiable, Hashable {
    let id: UUID
    var title: String
    var serverID: ServerProfile.ID
    var kind: WorkspaceTabKind
    var isPinned: Bool
}

struct CommandSnippet: Identifiable, Hashable {
    let id: UUID
    var title: String
    var command: String
    var tags: [String]
}

enum SidebarItem: Hashable, Identifiable {
    case connections
    case favorites
    case recent
    case tunnels
    case scripts
    case group(String)
    case server(ServerProfile.ID)

    var id: String {
        switch self {
        case .connections:
            return "connections"
        case .favorites:
            return "favorites"
        case .recent:
            return "recent"
        case .tunnels:
            return "tunnels"
        case .scripts:
            return "scripts"
        case .group(let name):
            return "group-\(name)"
        case .server(let id):
            return "server-\(id.uuidString)"
        }
    }
}
