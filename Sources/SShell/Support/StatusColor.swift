import SwiftUI

extension ServerStatus {
    var color: Color {
        switch self {
        case .connecting:
            return Color.accentColor
        case .online:
            return Color.green
        case .offline:
            return Color(nsColor: .secondaryLabelColor)
        case .warning:
            return Color.orange
        }
    }
}
