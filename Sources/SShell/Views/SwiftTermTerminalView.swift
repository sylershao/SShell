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
    private let scrollIndicator = TerminalScrollIndicatorView(frame: .zero)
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
        updateScrollIndicator()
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

    func scrolled(source: TerminalView, position: Double) {
        updateScrollIndicator()
    }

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
        addSubview(scrollIndicator)
        NSLayoutConstraint.activate([
            terminalView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Metrics.contentInsetX),
            terminalView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Metrics.contentInsetX),
            terminalView.topAnchor.constraint(equalTo: topAnchor, constant: Metrics.contentInsetY),
            terminalView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Metrics.contentInsetY),

            scrollIndicator.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            scrollIndicator.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            scrollIndicator.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
            scrollIndicator.widthAnchor.constraint(equalToConstant: 5)
        ])
    }

    private func applyFontSize(_ fontSize: CGFloat) {
        guard fontSize != lastFontSize else { return }
        lastFontSize = fontSize
        terminalView.font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
    }

    private func scrollToBottom() {
        terminalView.scroll(toPosition: 1.0)
        updateScrollIndicator()
    }

    private func resetLocalDisplay() {
        terminalView.getTerminal().resetToInitialState()
        let clearAndHome = Array("\u{1B}[2J\u{1B}[3J\u{1B}[H\u{1B}[?25h".utf8)
        terminalView.feed(byteArray: clearAndHome[...])
        terminalView.needsDisplay = true
        scrollToBottom()
    }

    private func updateScrollIndicator() {
        scrollIndicator.update(
            position: terminalView.scrollPosition,
            thumbProportion: terminalView.scrollThumbsize
        )
    }
}

private final class TerminalScrollIndicatorView: NSView {
    private let trackLayer = CALayer()
    private let thumbLayer = CALayer()
    private var position: CGFloat = 1
    private var thumbProportion: CGFloat = 1

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        trackLayer.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor
        trackLayer.cornerRadius = 1.5
        thumbLayer.backgroundColor = NSColor.white.withAlphaComponent(0.68).cgColor
        thumbLayer.cornerRadius = 1.5

        layer?.addSublayer(trackLayer)
        layer?.addSublayer(thumbLayer)
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func layout() {
        super.layout()
        layoutLayers()
    }

    func update(position: Double, thumbProportion: CGFloat) {
        self.position = min(max(CGFloat(position), 0), 1)
        self.thumbProportion = min(max(thumbProportion, 0), 1)
        isHidden = self.thumbProportion >= 0.995 || bounds.height <= 0
        layoutLayers()
    }

    private func layoutLayers() {
        guard bounds.height > 0 else { return }
        let trackWidth: CGFloat = 3
        let trackX = (bounds.width - trackWidth) / 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trackLayer.frame = CGRect(x: trackX, y: 0, width: trackWidth, height: bounds.height)

        let thumbHeight = max(24, bounds.height * thumbProportion)
        let travel = max(0, bounds.height - thumbHeight)
        let thumbY = travel * (1 - position)
        thumbLayer.frame = CGRect(x: trackX, y: thumbY, width: trackWidth, height: thumbHeight)
        CATransaction.commit()
    }
}

private final class SShellTerminalView: TerminalView {
    var onFocus: (() -> Void)?
    var onPasteText: ((String) -> Void)?

    override func layout() {
        super.layout()
        hideLegacyScrollers()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        hideLegacyScrollers()
    }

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

    private func hideLegacyScrollers() {
        for subview in subviews {
            if let scroller = subview as? NSScroller {
                scroller.isHidden = true
                scroller.alphaValue = 0
            }
        }
    }
}
