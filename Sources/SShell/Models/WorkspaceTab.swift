import Foundation

enum WorkspaceTabKind: String, CaseIterable, Identifiable, Codable {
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

struct WorkspaceTab: Identifiable, Hashable, Codable {
    let id: UUID
    var title: String
    var serverID: ServerProfile.ID
    var kind: WorkspaceTabKind
    var isPinned: Bool
}

enum WorkspaceSplitAxis: String, CaseIterable, Identifiable, Hashable, Codable {
    case horizontal = "Horizontal"
    case vertical = "Vertical"

    var id: String { rawValue }
}

struct WorkspacePane: Identifiable, Hashable, Codable {
    let id: UUID
    var tabIDs: [WorkspaceTab.ID]
    var selectedTabID: WorkspaceTab.ID?
}

struct WorkspaceSplitGroup: Identifiable, Hashable, Codable {
    let id: UUID
    var axis: WorkspaceSplitAxis
    var children: [WorkspaceSplitNode]
}

indirect enum WorkspaceSplitNode: Identifiable, Hashable, Codable {
    case pane(WorkspacePane)
    case split(WorkspaceSplitGroup)

    var id: UUID {
        switch self {
        case .pane(let pane):
            return pane.id
        case .split(let group):
            return group.id
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case pane
        case group
    }

    private enum NodeType: String, Codable {
        case pane
        case split
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(NodeType.self, forKey: .type)
        switch type {
        case .pane:
            self = .pane(try container.decode(WorkspacePane.self, forKey: .pane))
        case .split:
            self = .split(try container.decode(WorkspaceSplitGroup.self, forKey: .group))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .pane(let pane):
            try container.encode(NodeType.pane, forKey: .type)
            try container.encode(pane, forKey: .pane)
        case .split(let group):
            try container.encode(NodeType.split, forKey: .type)
            try container.encode(group, forKey: .group)
        }
    }
}

struct SavedWorkspaceLayout: Identifiable, Hashable, Codable {
    let id: UUID
    var name: String
    var root: WorkspaceSplitNode
    var tabs: [WorkspaceTab]
    var activePaneID: WorkspacePane.ID
    var selectedTabID: WorkspaceTab.ID?
}

enum InspectorMode: String, CaseIterable, Identifiable {
    case monitor = "Monitor"
    case details = "Info"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .monitor:
            return "waveform.path.ecg"
        case .details:
            return "info.circle"
        }
    }
}

struct TabRenameDraft: Identifiable, Hashable {
    let id: WorkspaceTab.ID
    var title: String
}

struct CommandSnippet: Identifiable, Hashable, Codable {
    let id: UUID
    var title: String
    var command: String
    var tags: [String]
}

enum MonitorSectionKind: String, CaseIterable, Identifiable, Codable {
    case cpu = "CPU"
    case memory = "Memory"
    case network = "Network"
    case disk = "Disk"
    case gpu = "GPU"
    case processes = "Processes"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .cpu:
            return "cpu"
        case .memory:
            return "memorychip"
        case .network:
            return "network"
        case .disk:
            return "internaldrive"
        case .gpu:
            return "display"
        case .processes:
            return "list.bullet.rectangle"
        }
    }
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case appearance
    case quickCommands
    case connection
    case files
    case workspace
    case importExport

    var id: String { rawValue }
}

enum FileTransferDirection: String, Codable {
    case upload = "Upload"
    case download = "Download"
}

struct FileTransferProgress: Identifiable, Hashable {
    let id: UUID
    var direction: FileTransferDirection
    var fileName: String
    var sourcePath: String
    var destinationPath: String
    var progress: Double
    var speedText: String
    var etaText: String
    var isActive: Bool
    var errorMessage: String?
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
