import AppKit
import SwiftTerm
import SwiftUI

struct SwiftTermTerminalView: NSViewRepresentable {
    let outputData: Data
    let fontSize: CGFloat
    let isActive: Bool
    let followLatest: Bool
    let scrollRequest: Int
    let onFocus: () -> Void
    let onInputData: (Data) -> Void
    let onResize: (Int, Int) -> Void
    let onWorkingDirectoryChange: (String) -> Void

    func makeNSView(context: Context) -> SwiftTermHostView {
        let view = SwiftTermHostView()
        view.onFocus = onFocus
        view.onInputData = onInputData
        view.onResize = onResize
        view.onWorkingDirectoryChange = onWorkingDirectoryChange
        return view
    }

    func updateNSView(_ nsView: SwiftTermHostView, context: Context) {
        nsView.onFocus = onFocus
        nsView.onInputData = onInputData
        nsView.onResize = onResize
        nsView.onWorkingDirectoryChange = onWorkingDirectoryChange
        nsView.update(
            outputData: outputData,
            fontSize: fontSize,
            isActive: isActive,
            followLatest: followLatest,
            scrollRequest: scrollRequest
        )
    }
}

final class SwiftTermHostView: NSView, TerminalViewDelegate {
    private enum Metrics {
        static let minimumColumns = 40
        static let minimumRows = 10
        static let maximumColumns = 300
        static let maximumRows = 120
        static let contentInsetX: CGFloat = 10
        static let contentInsetY: CGFloat = 8
    }

    private let terminalView = SShellTerminalView(frame: .zero)
    private var processedByteCount = 0
    private var lastFontSize: CGFloat = 13
    private var lastScrollRequest = 0
    private var lastColumnCount = 0
    private var lastRowCount = 0

    var onFocus: (() -> Void)? {
        didSet {
            terminalView.onFocus = onFocus
        }
    }
    var onInputData: ((Data) -> Void)?
    var onResize: ((Int, Int) -> Void)?
    var onWorkingDirectoryChange: ((String) -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(terminalView)
        onFocus?()
        super.mouseDown(with: event)
    }

    func update(
        outputData: Data,
        fontSize: CGFloat,
        isActive: Bool,
        followLatest: Bool,
        scrollRequest: Int
    ) {
        terminalView.onFocus = onFocus
        applyFontSize(fontSize)

        if outputData.count < processedByteCount {
            processedByteCount = 0
            resetLocalDisplay()
        }

        if outputData.count > processedByteCount {
            let suffix = outputData[processedByteCount..<outputData.count]
            terminalView.feed(byteArray: ArraySlice(suffix))
            processedByteCount = outputData.count
            if followLatest {
                scrollToBottom()
            }
        }

        if scrollRequest != lastScrollRequest {
            lastScrollRequest = scrollRequest
            scrollToBottom()
        }

        _ = isActive
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        let columns = min(max(newCols, Metrics.minimumColumns), Metrics.maximumColumns)
        let rows = min(max(newRows, Metrics.minimumRows), Metrics.maximumRows)
        guard columns != lastColumnCount || rows != lastRowCount else { return }
        lastColumnCount = columns
        lastRowCount = rows
        onResize?(columns, rows)
    }

    func setTerminalTitle(source: TerminalView, title: String) {}

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        guard let directory, !directory.isEmpty else { return }
        onWorkingDirectoryChange?(directory)
    }

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        guard !data.isEmpty else { return }
        onFocus?()
        onInputData?(Data(data))
    }

    func scrolled(source: TerminalView, position: Double) {}

    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}

    func clipboardCopy(source: TerminalView, content: Data) {
        if let text = String(data: content, encoding: .utf8) {
            ClipboardService.copy(text)
        }
    }

    private func configure() {
        wantsLayer = true
        layer?.backgroundColor = TerminalTheme.nsBackground.cgColor

        terminalView.translatesAutoresizingMaskIntoConstraints = false
        terminalView.terminalDelegate = self
        terminalView.onFocus = onFocus
        terminalView.onPasteText = { [weak self] text in
            guard let self else { return }
            self.onFocus?()
            self.onInputData?(Data(text.utf8))
        }
        terminalView.caretViewTracksFocus = true
        terminalView.allowMouseReporting = true
        terminalView.optionAsMetaKey = true
        terminalView.backspaceSendsControlH = false
        terminalView.installColors(TerminalTheme.swiftTermANSIColors)
        terminalView.nativeForegroundColor = TerminalTheme.nsForeground
        terminalView.nativeBackgroundColor = TerminalTheme.nsBackground
        terminalView.caretColor = TerminalTheme.nsAccent
        terminalView.caretTextColor = TerminalTheme.nsBackground
        applyFontSize(lastFontSize)

        addSubview(terminalView)
        NSLayoutConstraint.activate([
            terminalView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Metrics.contentInsetX),
            terminalView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Metrics.contentInsetX),
            terminalView.topAnchor.constraint(equalTo: topAnchor, constant: Metrics.contentInsetY),
            terminalView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Metrics.contentInsetY)
        ])
    }

    private func applyFontSize(_ fontSize: CGFloat) {
        guard fontSize != lastFontSize else { return }
        lastFontSize = fontSize
        terminalView.font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
    }

    private func scrollToBottom() {
        terminalView.scroll(toPosition: 1.0)
    }

    private func resetLocalDisplay() {
        terminalView.getTerminal().resetToInitialState()
        let clearAndHome = Array("\u{1B}[2J\u{1B}[3J\u{1B}[H\u{1B}[?25h".utf8)
        terminalView.feed(byteArray: clearAndHome[...])
        terminalView.needsDisplay = true
        scrollToBottom()
    }
}

private final class SShellTerminalView: TerminalView {
    var onFocus: (() -> Void)?
    var onPasteText: ((String) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let becameFirstResponder = super.becomeFirstResponder()
        if becameFirstResponder {
            onFocus?()
        }
        return becameFirstResponder
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        onFocus?()
        super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        onFocus?()
        super.rightMouseDown(with: event)
    }

    override func paste(_ sender: Any?) {
        guard let text = ClipboardService.readString() else { return }
        onPasteText?(text)
    }
}
