import SwiftUI

extension ServerStatus {
    var color: Color {
        switch self {
        case .online:
            return Color.green
        case .offline:
            return Color(nsColor: .secondaryLabelColor)
        case .warning:
            return Color.orange
        }
    }
}
