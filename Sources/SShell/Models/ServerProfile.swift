import Foundation

enum ServerStatus: String, CaseIterable, Identifiable, Codable {
    case connecting
    case online
    case offline
    case warning

    var id: String { rawValue }

    var label: String {
        switch self {
        case .connecting:
            return "Connecting"
        case .online:
            return "Online"
        case .offline:
            return "Offline"
        case .warning:
            return "Warning"
        }
    }
}

enum AuthMethod: String, CaseIterable, Identifiable, Codable {
    case sshKey = "SSH Key"
    case password = "Password"
    case agent = "SSH Agent"

    var id: String { rawValue }
}

struct ServerProfile: Identifiable, Hashable, Codable {
    let id: UUID
    var name: String
    var host: String
    var port: Int
    var username: String
    var group: String
    var tags: [String]
    var authMethod: AuthMethod
    var status: ServerStatus
    var latencyMilliseconds: Int?
    var lastConnectedAt: Date?
    var lastSelectedAt: Date?
    var isFavorite: Bool
    var sortIndex: Int

    var connectionString: String {
        "\(username)@\(host):\(port)"
    }

    init(
        id: UUID,
        name: String,
        host: String,
        port: Int,
        username: String,
        group: String,
        tags: [String],
        authMethod: AuthMethod,
        status: ServerStatus,
        latencyMilliseconds: Int?,
        lastConnectedAt: Date?,
        lastSelectedAt: Date? = nil,
        isFavorite: Bool = false,
        sortIndex: Int = 0
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
        self.username = username
        self.group = group
        self.tags = tags
        self.authMethod = authMethod
        self.status = status
        self.latencyMilliseconds = latencyMilliseconds
        self.lastConnectedAt = lastConnectedAt
        self.lastSelectedAt = lastSelectedAt
        self.isFavorite = isFavorite
        self.sortIndex = sortIndex
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case host
        case port
        case username
        case group
        case tags
        case authMethod
        case status
        case latencyMilliseconds
        case lastConnectedAt
        case lastSelectedAt
        case isFavorite
        case sortIndex
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        host = try container.decode(String.self, forKey: .host)
        port = try container.decode(Int.self, forKey: .port)
        username = try container.decode(String.self, forKey: .username)
        group = try container.decode(String.self, forKey: .group)
        tags = try container.decode([String].self, forKey: .tags)
        authMethod = try container.decode(AuthMethod.self, forKey: .authMethod)
        status = try container.decode(ServerStatus.self, forKey: .status)
        latencyMilliseconds = try container.decodeIfPresent(Int.self, forKey: .latencyMilliseconds)
        lastConnectedAt = try container.decodeIfPresent(Date.self, forKey: .lastConnectedAt)
        lastSelectedAt = try container.decodeIfPresent(Date.self, forKey: .lastSelectedAt)
        isFavorite = try container.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        sortIndex = try container.decodeIfPresent(Int.self, forKey: .sortIndex) ?? 0
    }
}

struct ServerMetricSnapshot: Hashable {
    var cpuModel: String
    var cpuCores: Int
    var cpu: Double
    var memoryModel: String
    var memory: Double
    var memoryUsedGB: Double
    var memoryTotalGB: Double
    var diskModel: String
    var disk: Double
    var disks: [DiskMetricSnapshot]
    var networkModel: String
    var inboundKBps: Double
    var outboundKBps: Double
    var networkInterfaces: [NetworkInterfaceMetricSnapshot]
    var gpus: [GPUMetricSnapshot]
    var processes: [ProcessMetricSnapshot]
}

struct DiskMetricSnapshot: Identifiable, Hashable {
    let id: Int
    var model: String
    var used: Double
    var usedGB: Double
    var totalGB: Double
}

struct NetworkInterfaceMetricSnapshot: Identifiable, Hashable {
    let id: String
    var model: String
    var speedMbps: Double
    var inboundKBps: Double
    var outboundKBps: Double
    var ipv4Address: String?

    var utilization: Double {
        guard speedMbps > 0 else { return 0 }
        let capacityKBps = speedMbps * 125
        guard capacityKBps > 0 else { return 0 }
        return min(max((inboundKBps + outboundKBps) / capacityKBps, 0), 1)
    }

    var displayName: String {
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty, trimmedModel != id else { return id }
        return trimmedModel
    }
}

struct ProcessMetricSnapshot: Identifiable, Hashable {
    let id: Int
    var name: String
    var cpu: Double
    var memory: Double
}

struct GPUMetricSnapshot: Identifiable, Hashable {
    let id: Int
    var model: String
    var cudaVersion: String?
    var load: Double
    var memoryUsedGB: Double
    var memoryTotalGB: Double

    var memoryUsage: Double {
        guard memoryTotalGB > 0 else { return 0 }
        return memoryUsedGB / memoryTotalGB
    }
}
