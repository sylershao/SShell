import Foundation

enum ConnectionEditorMode: Identifiable, Equatable {
    case add
    case edit(ServerProfile.ID)

    var id: String {
        switch self {
        case .add:
            return "add"
        case .edit(let id):
            return "edit-\(id.uuidString)"
        }
    }

    var title: String {
        switch self {
        case .add:
            return "New Connection"
        case .edit:
            return "Edit Connection"
        }
    }
}

struct ConnectionDraft: Hashable {
    var id: ServerProfile.ID?
    var name: String
    var host: String
    var portText: String
    var username: String
    var group: String
    var tagsText: String
    var authMethod: AuthMethod
    var password: String
    var hasStoredPassword: Bool

    init(server: ServerProfile? = nil, hasStoredPassword: Bool = false, defaultAuthMethod: AuthMethod = .agent) {
        id = server?.id
        name = server?.name ?? ""
        host = server?.host ?? ""
        portText = server.map { String($0.port) } ?? "22"
        username = server?.username ?? NSUserName()
        group = server?.group ?? "Default"
        tagsText = server?.tags.joined(separator: ", ") ?? ""
        authMethod = server?.authMethod ?? defaultAuthMethod
        password = ""
        self.hasStoredPassword = hasStoredPassword
    }

    var normalizedTags: [String] {
        tagsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var parsedPort: Int? {
        Int(portText.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            parsedPort.map { (1...65535).contains($0) } == true &&
            passwordRequirementSatisfied
    }

    var passwordRequirementSatisfied: Bool {
        authMethod != .password ||
            hasStoredPassword ||
            !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func makeServer(existing: ServerProfile? = nil) -> ServerProfile? {
        guard let port = parsedPort else { return nil }
        return ServerProfile(
            id: existing?.id ?? id ?? UUID(),
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            host: host.trimmingCharacters(in: .whitespacesAndNewlines),
            port: port,
            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
            group: group.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Default" : group.trimmingCharacters(in: .whitespacesAndNewlines),
            tags: normalizedTags,
            authMethod: authMethod,
            status: existing?.status ?? .offline,
            latencyMilliseconds: existing?.latencyMilliseconds,
            lastConnectedAt: existing?.lastConnectedAt,
            lastSelectedAt: existing?.lastSelectedAt,
            isFavorite: existing?.isFavorite ?? false,
            sortIndex: existing?.sortIndex ?? 0
        )
    }
}
