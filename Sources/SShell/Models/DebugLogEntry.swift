import Foundation

enum DebugLogLevel: String, CaseIterable, Identifiable {
    case info = "Info"
    case warning = "Warning"
    case error = "Error"

    var id: String { rawValue }
}

struct DebugLogEntry: Identifiable, Hashable {
    let id: UUID
    var timestamp: Date
    var level: DebugLogLevel
    var category: String
    var message: String

    init(level: DebugLogLevel, category: String, message: String, timestamp: Date = Date()) {
        id = UUID()
        self.timestamp = timestamp
        self.level = level
        self.category = category
        self.message = message
    }
}

