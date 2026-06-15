import AppKit
import SwiftTerm
import SwiftUI

enum TerminalTheme {
    static let nsBackground = NSColor(red: 0.068, green: 0.074, blue: 0.080, alpha: 1)
    static let nsForeground = NSColor(red: 0.83, green: 0.86, blue: 0.84, alpha: 1)
    static let nsSecondary = NSColor(red: 0.58, green: 0.63, blue: 0.60, alpha: 1)
    static let nsPrompt = NSColor(red: 0.58, green: 0.74, blue: 0.60, alpha: 1)
    static let nsAccent = NSColor(red: 0.55, green: 0.68, blue: 0.80, alpha: 1)
    static let nsError = NSColor(red: 0.78, green: 0.43, blue: 0.41, alpha: 1)
    static let nsWarning = NSColor(red: 0.76, green: 0.62, blue: 0.36, alpha: 1)
    static let nsNetwork = NSColor(red: 0.48, green: 0.66, blue: 0.74, alpha: 1)
    static let nsCommand = NSColor(red: 0.84, green: 0.87, blue: 0.84, alpha: 1)

    static let background = SwiftUI.Color(nsColor: nsBackground)
    static let foreground = SwiftUI.Color(nsColor: nsForeground)
    static let secondary = SwiftUI.Color(nsColor: nsSecondary)
    static let prompt = SwiftUI.Color(nsColor: nsPrompt)
    static let accent = SwiftUI.Color(nsColor: nsAccent)
    static let error = SwiftUI.Color(nsColor: nsError)
    static let warning = SwiftUI.Color(nsColor: nsWarning)
    static let network = SwiftUI.Color(nsColor: nsNetwork)
    static let command = SwiftUI.Color(nsColor: nsCommand)

    static let ansiNSColors: [NSColor] = [
        NSColor(red: 0.06, green: 0.07, blue: 0.08, alpha: 1),
        NSColor(red: 0.70, green: 0.36, blue: 0.34, alpha: 1),
        NSColor(red: 0.50, green: 0.66, blue: 0.48, alpha: 1),
        NSColor(red: 0.69, green: 0.58, blue: 0.34, alpha: 1),
        NSColor(red: 0.43, green: 0.57, blue: 0.70, alpha: 1),
        NSColor(red: 0.62, green: 0.49, blue: 0.68, alpha: 1),
        NSColor(red: 0.45, green: 0.65, blue: 0.66, alpha: 1),
        NSColor(red: 0.76, green: 0.79, blue: 0.77, alpha: 1),
        NSColor(red: 0.35, green: 0.39, blue: 0.38, alpha: 1),
        NSColor(red: 0.78, green: 0.47, blue: 0.44, alpha: 1),
        NSColor(red: 0.59, green: 0.72, blue: 0.56, alpha: 1),
        NSColor(red: 0.78, green: 0.68, blue: 0.43, alpha: 1),
        NSColor(red: 0.53, green: 0.65, blue: 0.76, alpha: 1),
        NSColor(red: 0.70, green: 0.57, blue: 0.76, alpha: 1),
        NSColor(red: 0.56, green: 0.72, blue: 0.72, alpha: 1),
        NSColor(red: 0.89, green: 0.91, blue: 0.89, alpha: 1)
    ]

    static var swiftTermANSIColors: [SwiftTerm.Color] {
        ansiNSColors.map(swiftTermColor)
    }

    private static func swiftTermColor(from color: NSColor) -> SwiftTerm.Color {
        guard let rgbColor = color.usingColorSpace(.deviceRGB) else {
            return SwiftTerm.Color(red: 0, green: 0, blue: 0)
        }

        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 1
        rgbColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha)

        return SwiftTerm.Color(
            red: UInt16(min(max(red, 0), 1) * 65535),
            green: UInt16(min(max(green, 0), 1) * 65535),
            blue: UInt16(min(max(blue, 0), 1) * 65535)
        )
    }
}
