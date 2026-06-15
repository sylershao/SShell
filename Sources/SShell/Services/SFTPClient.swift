import Foundation

struct RemoteFileItem: Identifiable, Hashable {
    let id = UUID()
    var name: String
    var path: String
    var size: Int64
    var isDirectory: Bool
    var modifiedAt: Date
}

protocol SFTPClient {
    func list(path: String, on server: ServerProfile) async throws -> [RemoteFileItem]
    func upload(localPath: String, remotePath: String, to server: ServerProfile) async throws
    func download(remotePath: String, localPath: String, from server: ServerProfile) async throws
}

struct MockSFTPClient: SFTPClient {
    func list(path: String, on server: ServerProfile) async throws -> [RemoteFileItem] {
        [
            RemoteFileItem(name: "projects", path: "\(path)/projects", size: 0, isDirectory: true, modifiedAt: Date()),
            RemoteFileItem(name: "notes.txt", path: "\(path)/notes.txt", size: 2340, isDirectory: false, modifiedAt: Date()),
            RemoteFileItem(name: "logs", path: "\(path)/logs", size: 0, isDirectory: true, modifiedAt: Date())
        ]
    }

    func upload(localPath: String, remotePath: String, to server: ServerProfile) async throws {}

    func download(remotePath: String, localPath: String, from server: ServerProfile) async throws {}
}
