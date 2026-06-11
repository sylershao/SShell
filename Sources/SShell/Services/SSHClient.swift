import Foundation

protocol SSHClient {
    func connect(to server: ServerProfile) async throws
    func disconnect(from server: ServerProfile) async
    func send(_ command: String, to server: ServerProfile) async throws -> String
}

struct MockSSHClient: SSHClient {
    func connect(to server: ServerProfile) async throws {}

    func disconnect(from server: ServerProfile) async {}

    func send(_ command: String, to server: ServerProfile) async throws -> String {
        "mock output for \(command)"
    }
}

