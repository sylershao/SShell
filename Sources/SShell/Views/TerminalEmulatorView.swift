import AppKit
import SwiftUI

struct TerminalEmulatorView: NSViewRepresentable {
    let output: String
    let fontSize: CGFloat
    let isActive: Bool
    let followLatest: Bool
    let scrollRequest: Int
    let onFocus: () -> Void
    let onInput: (String) -> Void
    let onResize: (Int, Int) -> Void

    func makeNSView(context: Context) -> TerminalEmulatorNSView {
        let view = TerminalEmulatorNSView()
        view.onFocus = onFocus
        view.onInput = onInput
        view.onResize = onResize
        return view
    }

    func updateNSView(_ nsView: TerminalEmulatorNSView, context: Context) {
        nsView.onFocus = onFocus
        nsView.onInput = onInput
        nsView.onResize = onResize
        nsView.update(output: output, fontSize: fontSize, isActive: isActive, followLatest: followLatest, scrollRequest: scrollRequest)
    }
}

final class TerminalEmulatorNSView: NSView {
    private let scrollView = NSScrollView()
    private let textView = TerminalTextView()
    private var screen = TerminalScreen(columns: 120, rows: 36)
    private var processedOutput = ""
    private var lastFontSize: CGFloat = 13
    private var lastScrollRequest = 0
    private var isCursorVisible = true
    private var cursorTimer: Timer?

    var onFocus: (() -> Void)?
    var onResize: ((Int, Int) -> Void)?
    var onInput: ((String) -> Void)? {
        didSet {
            textView.onInput = onInput
        }
    }

    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        startCursorTimer()
    }

    override func layout() {
        super.layout()
        resizeScreenToBounds()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(textView)
        onFocus?()
        super.mouseDown(with: event)
    }

    func update(output: String, fontSize: CGFloat, isActive: Bool, followLatest: Bool, scrollRequest: Int) {
        textView.onInput = onInput
        textView.onFocus = onFocus
        if fontSize != lastFontSize {
            lastFontSize = fontSize
            textView.font = Self.terminalFont(size: fontSize)
            resizeScreenToBounds()
        }

        if output.count < processedOutput.count || !output.hasPrefix(processedOutput) {
            processedOutput = ""
            screen.reset()
            render(followLatest: true)
        }

        let suffix = String(output.dropFirst(processedOutput.count))
        if !suffix.isEmpty {
            screen.process(suffix)
            processedOutput = output
            render(followLatest: followLatest)
        } else {
            render(followLatest: false, forceCursorState: isActive)
        }

        if scrollRequest != lastScrollRequest {
            lastScrollRequest = scrollRequest
            scrollToBottom()
        }
    }

    private func configure() {
        wantsLayer = true
        layer?.backgroundColor = TerminalTheme.nsBackground.cgColor

        textView.backgroundColor = TerminalTheme.nsBackground
        textView.insertionPointColor = TerminalTheme.nsAccent
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.usesFindBar = true
        textView.drawsBackground = true
        textView.textContainerInset = NSSize(width: 14, height: 12)
        textView.font = Self.terminalFont(size: lastFontSize)
        textView.textColor = TerminalTheme.nsForeground
        textView.autoresizingMask = [.width, .height]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = true
        textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = false

        scrollView.documentView = textView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        textView.onFocus = onFocus
        textView.onInput = onInput
        startCursorTimer()
    }

    private static func terminalFont(size: CGFloat) -> NSFont {
        NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    private func startCursorTimer() {
        cursorTimer?.invalidate()
        cursorTimer = Timer.scheduledTimer(withTimeInterval: 0.55, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.isCursorVisible.toggle()
            self.render(followLatest: false)
        }
    }

    private func resizeScreenToBounds() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let font = Self.terminalFont(size: lastFontSize)
        let characterWidth = max(7, "W".size(withAttributes: [.font: font]).width)
        let lineHeight = max(16, font.boundingRectForFont.height + 2)
        let columns = max(40, min(240, Int((bounds.width - 30) / characterWidth)))
        let rows = max(12, min(80, Int((bounds.height - 24) / lineHeight)))
        if screen.columns != columns || screen.rows != rows {
            screen.resize(columns: columns, rows: rows)
            onResize?(columns, rows)
            render(followLatest: true)
        }
    }

    private func render(followLatest: Bool, forceCursorState: Bool? = nil) {
        let showCursor = forceCursorState ?? (window?.firstResponder === textView)
        textView.textStorage?.setAttributedString(screen.attributedText(
            font: Self.terminalFont(size: lastFontSize),
            showCursor: showCursor && isCursorVisible
        ))
        if followLatest && !screen.isUsingAlternateScreen {
            scrollToBottom()
        }
    }

    private func scrollToBottom() {
        textView.scrollToEndOfDocument(nil)
    }
}

private final class TerminalTextView: NSTextView {
    var onFocus: (() -> Void)?
    var onInput: ((String) -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        onFocus?()
        return super.becomeFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command) {
            if event.charactersIgnoringModifiers?.lowercased() == "v" {
                paste(nil)
                return
            }
            super.keyDown(with: event)
            return
        }

        if let sequence = Self.inputSequence(from: event) {
            onInput?(sequence)
            return
        }
        super.keyDown(with: event)
    }

    override func paste(_ sender: Any?) {
        guard let text = ClipboardService.readString(), !text.isEmpty else { return }
        onInput?(text)
    }

    private static func inputSequence(from event: NSEvent) -> String? {
        switch event.keyCode {
        case 36, 76:
            return "\r"
        case 48:
            return "\t"
        case 51:
            return "\u{7F}"
        case 53:
            return "\u{1B}"
        case 117:
            return "\u{1B}[3~"
        case 115:
            return "\u{1B}[H"
        case 119:
            return "\u{1B}[F"
        case 116:
            return "\u{1B}[5~"
        case 121:
            return "\u{1B}[6~"
        case 123:
            return "\u{1B}[D"
        case 124:
            return "\u{1B}[C"
        case 125:
            return "\u{1B}[B"
        case 126:
            return "\u{1B}[A"
        default:
            break
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.control),
           let scalar = event.charactersIgnoringModifiers?.lowercased().unicodeScalars.first {
            let value = scalar.value
            if value >= 97 && value <= 122,
               let controlScalar = UnicodeScalar(value - 96) {
                return String(controlScalar)
            }
            if value == 91 { return "\u{1B}" }
        }

        guard let characters = event.characters, !characters.isEmpty else { return nil }
        return characters
    }
}

private struct TerminalCell {
    var text: String = " "
    var foreground: NSColor = TerminalPalette.foreground
    var background: NSColor?
}

private enum TerminalPalette {
    static let foreground = TerminalTheme.nsForeground
    static let black = TerminalTheme.ansiNSColors[0]
    static let red = TerminalTheme.ansiNSColors[1]
    static let green = TerminalTheme.ansiNSColors[2]
    static let yellow = TerminalTheme.ansiNSColors[3]
    static let blue = TerminalTheme.ansiNSColors[4]
    static let magenta = TerminalTheme.ansiNSColors[5]
    static let cyan = TerminalTheme.ansiNSColors[6]
    static let white = TerminalTheme.ansiNSColors[7]
    static let brightBlack = TerminalTheme.ansiNSColors[8]
    static let brightRed = TerminalTheme.ansiNSColors[9]
    static let brightGreen = TerminalTheme.ansiNSColors[10]
    static let brightYellow = TerminalTheme.ansiNSColors[11]
    static let brightBlue = TerminalTheme.ansiNSColors[12]
    static let brightMagenta = TerminalTheme.ansiNSColors[13]
    static let brightCyan = TerminalTheme.ansiNSColors[14]
    static let brightWhite = TerminalTheme.ansiNSColors[15]

    static func color(for code: Int) -> NSColor? {
        switch code {
        case 30: return black
        case 31: return red
        case 32: return green
        case 33: return yellow
        case 34: return blue
        case 35: return magenta
        case 36: return cyan
        case 37: return white
        case 90: return brightBlack
        case 91: return brightRed
        case 92: return brightGreen
        case 93: return brightYellow
        case 94: return brightBlue
        case 95: return brightMagenta
        case 96: return brightCyan
        case 97: return brightWhite
        default: return nil
        }
    }
}

private final class TerminalScreen {
    private(set) var columns: Int
    private(set) var rows: Int
    private var cursorColumn = 0
    private var cursorRow = 0
    private var foreground = TerminalPalette.foreground
    private var background: NSColor?
    private var scrollback: [[TerminalCell]] = []
    private var screen: [[TerminalCell]]
    private var mainScreen: [[TerminalCell]]?
    private var mainScrollback: [[TerminalCell]]?
    private(set) var isUsingAlternateScreen = false

    init(columns: Int, rows: Int) {
        self.columns = columns
        self.rows = rows
        self.screen = Array(repeating: Self.blankRow(columns: columns), count: rows)
    }

    func reset() {
        cursorColumn = 0
        cursorRow = 0
        foreground = TerminalPalette.foreground
        background = nil
        scrollback = []
        screen = Array(repeating: Self.blankRow(columns: columns), count: rows)
        mainScreen = nil
        mainScrollback = nil
        isUsingAlternateScreen = false
    }

    func resize(columns: Int, rows: Int) {
        self.columns = columns
        self.rows = rows
        screen = Self.resized(screen, columns: columns, rows: rows)
        cursorColumn = min(cursorColumn, columns - 1)
        cursorRow = min(cursorRow, rows - 1)
    }

    func process(_ text: String) {
        var parser = ANSIParser(input: text)
        while let token = parser.nextToken() {
            switch token {
            case .text(let value):
                write(value)
            case .control(let control):
                handleControl(control)
            case .csi(let parameters, let final):
                handleCSI(parameters: parameters, final: final)
            case .osc:
                break
            }
        }
    }

    func attributedText(font: NSFont, showCursor: Bool) -> NSAttributedString {
        let output = NSMutableAttributedString()
        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: TerminalPalette.foreground
        ]

        let rowsToRender = isUsingAlternateScreen ? screen : scrollback + screen
        let visibleCursorColumn = min(cursorColumn, columns - 1)
        let cursorAbsoluteRow = (isUsingAlternateScreen ? 0 : scrollback.count) + cursorRow

        for rowIndex in rowsToRender.indices {
            let row = rowsToRender[rowIndex]
            for column in 0..<columns {
                var cell = column < row.count ? row[column] : TerminalCell()
                var attributes = baseAttributes
                attributes[.foregroundColor] = cell.foreground
                if let background = cell.background {
                    attributes[.backgroundColor] = background
                }
                if showCursor && rowIndex == cursorAbsoluteRow && column == visibleCursorColumn {
                    attributes[.foregroundColor] = TerminalPalette.black
                    attributes[.backgroundColor] = TerminalPalette.foreground
                    if cell.text == " " {
                        cell.text = " "
                    }
                }
                output.append(NSAttributedString(string: cell.text, attributes: attributes))
            }
            if rowIndex != rowsToRender.indices.last {
                output.append(NSAttributedString(string: "\n", attributes: baseAttributes))
            }
        }
        return output
    }

    private func write(_ text: String) {
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\n":
                lineFeed()
            case "\r":
                cursorColumn = 0
            case "\t":
                let spaces = 8 - (cursorColumn % 8)
                for _ in 0..<spaces { put(" ") }
            case "\u{08}", "\u{7F}":
                cursorColumn = max(0, cursorColumn - 1)
            default:
                put(String(scalar))
            }
        }
    }

    private func put(_ character: String) {
        guard cursorRow >= 0, cursorRow < rows else { return }
        if cursorColumn >= columns {
            cursorColumn = 0
            lineFeed()
        }
        screen[cursorRow][cursorColumn] = TerminalCell(text: character, foreground: foreground, background: background)
        cursorColumn += 1
    }

    private func lineFeed() {
        cursorRow += 1
        if cursorRow >= rows {
            if !isUsingAlternateScreen {
                scrollback.append(screen.removeFirst())
                if scrollback.count > 1_000 {
                    scrollback.removeFirst(scrollback.count - 1_000)
                }
            } else {
                screen.removeFirst()
            }
            screen.append(Self.blankRow(columns: columns))
            cursorRow = rows - 1
        }
    }

    private func handleControl(_ control: UnicodeScalar) {
        switch control {
        case "\u{0007}":
            break
        case "\u{0008}":
            cursorColumn = max(0, cursorColumn - 1)
        case "\u{000C}":
            clearScreen()
        default:
            break
        }
    }

    private func handleCSI(parameters: String, final: UnicodeScalar) {
        let cleanParameters = parameters.replacingOccurrences(of: "?", with: "")
        let values = cleanParameters
            .split(separator: ";", omittingEmptySubsequences: false)
            .map { Int($0) ?? 0 }

        func value(_ index: Int, default defaultValue: Int) -> Int {
            guard index < values.count, values[index] != 0 else { return defaultValue }
            return values[index]
        }

        switch final {
        case "A":
            cursorRow = max(0, cursorRow - value(0, default: 1))
        case "B":
            cursorRow = min(rows - 1, cursorRow + value(0, default: 1))
        case "C":
            cursorColumn = min(columns - 1, cursorColumn + value(0, default: 1))
        case "D":
            cursorColumn = max(0, cursorColumn - value(0, default: 1))
        case "H", "f":
            cursorRow = min(rows - 1, max(0, value(0, default: 1) - 1))
            cursorColumn = min(columns - 1, max(0, value(1, default: 1) - 1))
        case "J":
            if value(0, default: 0) == 2 || value(0, default: 0) == 3 {
                clearScreen()
            } else {
                clearFromCursorToEnd()
            }
        case "K":
            clearLineFromCursor()
        case "m":
            applySGR(values.isEmpty ? [0] : values)
        case "h":
            if parameters.contains("?1049") || parameters.contains("?47") || parameters.contains("?1047") {
                enterAlternateScreen()
            }
        case "l":
            if parameters.contains("?1049") || parameters.contains("?47") || parameters.contains("?1047") {
                leaveAlternateScreen()
            }
        case "s":
            break
        case "u":
            break
        default:
            break
        }
    }

    private func applySGR(_ values: [Int]) {
        for value in values {
            if value == 0 {
                foreground = TerminalPalette.foreground
                background = nil
            } else if value == 39 {
                foreground = TerminalPalette.foreground
            } else if value == 49 {
                background = nil
            } else if let color = TerminalPalette.color(for: value) {
                foreground = color
            } else if value >= 40 && value <= 47, let color = TerminalPalette.color(for: value - 10) {
                background = color
            }
        }
    }

    private func clearScreen() {
        screen = Array(repeating: Self.blankRow(columns: columns), count: rows)
        cursorColumn = 0
        cursorRow = 0
    }

    private func clearFromCursorToEnd() {
        guard cursorRow < rows else { return }
        for column in cursorColumn..<columns {
            screen[cursorRow][column] = TerminalCell()
        }
        if cursorRow + 1 < rows {
            for row in (cursorRow + 1)..<rows {
                screen[row] = Self.blankRow(columns: columns)
            }
        }
    }

    private func clearLineFromCursor() {
        guard cursorRow < rows else { return }
        for column in cursorColumn..<columns {
            screen[cursorRow][column] = TerminalCell()
        }
    }

    private func enterAlternateScreen() {
        guard !isUsingAlternateScreen else { return }
        mainScreen = screen
        mainScrollback = scrollback
        screen = Array(repeating: Self.blankRow(columns: columns), count: rows)
        scrollback = []
        cursorColumn = 0
        cursorRow = 0
        isUsingAlternateScreen = true
    }

    private func leaveAlternateScreen() {
        guard isUsingAlternateScreen else { return }
        screen = mainScreen ?? Array(repeating: Self.blankRow(columns: columns), count: rows)
        scrollback = mainScrollback ?? []
        mainScreen = nil
        mainScrollback = nil
        cursorColumn = min(cursorColumn, columns - 1)
        cursorRow = min(cursorRow, rows - 1)
        isUsingAlternateScreen = false
    }

    private static func blankRow(columns: Int) -> [TerminalCell] {
        Array(repeating: TerminalCell(), count: columns)
    }

    private static func resized(_ oldScreen: [[TerminalCell]], columns: Int, rows: Int) -> [[TerminalCell]] {
        var result = Array(repeating: blankRow(columns: columns), count: rows)
        for row in 0..<min(rows, oldScreen.count) {
            for column in 0..<min(columns, oldScreen[row].count) {
                result[row][column] = oldScreen[row][column]
            }
        }
        return result
    }
}

private enum ANSIToken {
    case text(String)
    case control(UnicodeScalar)
    case csi(String, UnicodeScalar)
    case osc
}

private struct ANSIParser {
    private var scalars: [UnicodeScalar]
    private var index = 0

    init(input: String) {
        scalars = Array(input.unicodeScalars)
    }

    mutating func nextToken() -> ANSIToken? {
        guard index < scalars.count else { return nil }
        let scalar = scalars[index]
        index += 1

        if scalar == "\u{001B}" {
            return parseEscape()
        }
        if scalar.value < 0x20 && scalar != "\n" && scalar != "\r" && scalar != "\t" {
            return .control(scalar)
        }
        return .text(String(scalar))
    }

    private mutating func parseEscape() -> ANSIToken? {
        guard index < scalars.count else { return .text("\u{001B}") }
        let next = scalars[index]
        index += 1

        if next == "[" {
            var parameters = ""
            while index < scalars.count {
                let scalar = scalars[index]
                index += 1
                if scalar.value >= 0x40 && scalar.value <= 0x7E {
                    return .csi(parameters, scalar)
                }
                parameters.append(String(scalar))
            }
            return nil
        }

        if next == "]" {
            while index < scalars.count {
                let scalar = scalars[index]
                index += 1
                if scalar == "\u{0007}" {
                    return .osc
                }
                if scalar == "\u{001B}", index < scalars.count, scalars[index] == "\\" {
                    index += 1
                    return .osc
                }
            }
            return .osc
        }

        if next == "7" || next == "8" || next == "=" || next == ">" || next == "(" || next == ")" {
            if (next == "(" || next == ")") && index < scalars.count {
                index += 1
            }
            return .osc
        }

        return .osc
    }
}
