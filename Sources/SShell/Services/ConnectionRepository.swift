import Foundation

struct ConnectionRepository {
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
        encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        decoder = JSONDecoder()
    }

    func load() -> [ServerProfile]? {
        let url = storageURL()
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? decoder.decode([ServerProfile].self, from: data)) ?? []
    }

    func save(_ servers: [ServerProfile]) {
        let url = storageURL()
        guard let data = try? encoder.encode(servers) else { return }
        try? fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: [.atomic])
    }

    private func storageURL() -> URL {
        let baseURL = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return baseURL
            .appendingPathComponent("SShell", isDirectory: true)
            .appendingPathComponent("connections.json")
    }
}
