import Foundation

struct RemoteFileItem: Identifiable, Hashable {
    var id: String { path }
    var name: String
    var path: String
    var size: Int64
    var isDirectory: Bool
    var permissions: String
    var modifiedAt: Date
}
