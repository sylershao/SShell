import Foundation

enum DisplayFormatters {
    static let relativeDate: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter
    }()

    static func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }

    static func networkRate(_ value: Double) -> String {
        String(format: "%.1f KB/s", value)
    }
}

