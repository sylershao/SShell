import Foundation

enum ServerStatus: String, CaseIterable, Identifiable {
    case online
    case offline
    case warning

    var id: String { rawValue }

    var label: String {
        switch self {
        case .online:
            return "Online"
        case .offline:
            return "Offline"
        case .warning:
            return "Warning"
        }
    }
}

enum AuthMethod: String, CaseIterable, Identifiable {
    case sshKey = "SSH Key"
    case password = "Password"
    case agent = "SSH Agent"

    var id: String { rawValue }
}

struct ServerProfile: Identifiable, Hashable {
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

    var connectionString: String {
        "\(username)@\(host):\(port)"
    }
}

struct ServerMetricSnapshot: Hashable {
    var cpuModel: String
    var cpu: Double
    var memoryModel: String
    var memory: Double
    var diskModel: String
    var disk: Double
    var networkModel: String
    var inboundKBps: Double
    var outboundKBps: Double
    var gpus: [GPUMetricSnapshot]
}

struct GPUMetricSnapshot: Identifiable, Hashable {
    let id: Int
    var model: String
    var load: Double
    var memoryUsedGB: Double
    var memoryTotalGB: Double

    var memoryUsage: Double {
        guard memoryTotalGB > 0 else { return 0 }
        return memoryUsedGB / memoryTotalGB
    }
}
