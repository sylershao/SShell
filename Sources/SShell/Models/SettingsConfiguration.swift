import Foundation

struct AppSettingsConfiguration: Codable {
    var version: Int
    var exportedAt: Date
    var preferences: AppPreferencesConfiguration
    var servers: [ServerProfile]
    var snippets: [CommandSnippet]
    var savedLayouts: [SavedWorkspaceLayout]
    var groupOrder: [String]
    var monitorSectionOrder: [MonitorSectionKind]
}

struct AppPreferencesConfiguration: Codable {
    var terminalFontSize: Double
    var reducedGlass: Bool
    var showQuickCommands: Bool
    var quickCommandRows: Int
    var showConnectionFooter: Bool
    var preferSSHAgent: Bool
    var confirmBeforeSavingPasswords: Bool
    var monitorRefreshIntervalSeconds: Double
    var fileBrowserRefreshIntervalSeconds: Double
    var idleDisconnectSeconds: Double
}

enum SettingsConfigurationError: LocalizedError {
    case unreadableFile
    case invalidFormat
    case invalidPayload

    var errorDescription: String? {
        switch self {
        case .unreadableFile:
            return "Unable to read the selected settings file."
        case .invalidFormat:
            return "The selected file is not a valid SShell .conf settings file."
        case .invalidPayload:
            return "The settings payload could not be decoded."
        }
    }
}
