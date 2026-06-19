import AppKit
import SwiftUI

struct TerminalPaneView: View {
    @EnvironmentObject private var store: AppStore
    @FocusState private var isCommandFocused: Bool
    @State private var commandText = ""
    @State private var pathText = ""
    @State private var commandInputHeight: CGFloat = 54
    @State private var commandInputDragStartHeight: CGFloat = 54
    @State private var scrollToBottomRequest = 0
    @State private var autoScrollToBottom = false
    @State private var isPathFocused = false
    let server: ServerProfile
    let tab: WorkspaceTab
    var paneID: WorkspacePane.ID?

    private var terminalLines: [String] {
        store.terminalLines(for: tab, server: server)
    }

    private var commandColor: Color {
        let command = commandText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if command.isEmpty { return TerminalTheme.secondary }
        if command.hasPrefix("sudo") { return TerminalTheme.warning }
        if command.hasPrefix("rm ") || command.contains(" rm -") { return TerminalTheme.error }
        if command.hasPrefix("ssh") || command.hasPrefix("scp") || command.hasPrefix("rsync") { return TerminalTheme.accent }
        if command.hasPrefix("cd ") || command.hasPrefix("ls") || command.hasPrefix("pwd") { return TerminalTheme.network }
        return TerminalTheme.command
    }

    private var isInteractiveSessionRunning: Bool {
        store.isTerminalSessionRunning(tab.id)
    }

    private var isInteractiveSessionConnected: Bool {
        store.isTerminalConnected(tab.id)
    }

    private var terminalPrompt: String {
        let promptPath = displayPathForPrompt(pathText)
        if isInteractiveSessionConnected {
            return "\(server.username)@\(server.name):\(promptPath)$ "
        }
        if isInteractiveSessionRunning {
            return "[connecting] \(server.username)@\(server.name):\(promptPath)$ "
        }
        return "[disconnected] \(server.username)@\(server.name):\(promptPath)$ "
    }

    private var isSelectedTerminal: Bool {
        store.selectedTabID == tab.id
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    store.openFilesForPath(pathText, serverID: server.id)
                } label: {
                    Image(systemName: "folder")
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help("Open Path in Files")

                ShortcutPathField(
                    text: $pathText,
                    placeholder: "Path",
                    font: .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize + 1, weight: .regular),
                    textColor: .secondaryLabelColor,
                    onSubmit: enterPath,
                    onEditingChanged: { isEditing in
                        isPathFocused = isEditing
                        if isEditing {
                            isCommandFocused = false
                        }
                    }
                )
                    .frame(minWidth: 160)
                    .frame(height: ToolbarControlMetrics.height)

                Button {
                    enterPath()
                } label: {
                    Image(systemName: "return")
                        .frame(width: 24, height: 20)
                }
                .buttonStyle(.plain)
                .help("Enter Path")

                Spacer()

                Button {
                    autoScrollToBottom.toggle()
                    if autoScrollToBottom {
                        scrollToBottomRequest += 1
                    }
                } label: {
                    Image(systemName: "arrow.down.to.line")
                        .frame(width: 24, height: 20)
                }
                .buttonStyle(.plain)
                .foregroundStyle(autoScrollToBottom ? Color.accentColor : .secondary)
                .background {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(autoScrollToBottom ? Color.accentColor.opacity(0.14) : Color.clear)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(autoScrollToBottom ? Color.accentColor.opacity(0.28) : Color.clear, lineWidth: 0.5)
                }
                .help(autoScrollToBottom ? "Following Latest Output" : "Follow Latest Output")

                Button {
                    store.clearTerminal(for: tab.id)
                } label: {
                    Label("Clear", systemImage: "eraser")
                }
            }
            .font(.caption)
            .labelStyle(.titleAndIcon)
            .frame(height: ToolbarControlMetrics.height)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(store.reducedGlass ? AnyShapeStyle(Color(nsColor: .controlBackgroundColor)) : AnyShapeStyle(.regularMaterial))

            VStack(spacing: 0) {
                SwiftTermTerminalView(
                    outputData: store.terminalOutputData(for: tab, server: server),
                    fontSize: store.terminalFontSize,
                    isActive: isSelectedTerminal && !isCommandFocused && !isPathFocused,
                    followLatest: autoScrollToBottom,
                    scrollRequest: scrollToBottomRequest,
                    onFocus: {
                        activateTerminalIfNeeded()
                        isCommandFocused = false
                    },
                    onInputData: handleTerminalInput,
                    onResize: { columns, rows in
                        store.resizeTerminal(tabID: tab.id, columns: columns, rows: rows)
                    },
                    onWorkingDirectoryChange: { directory in
                        store.setTerminalWorkingDirectory(directory, for: tab.id)
                    }
                )
                .frame(minHeight: 140)

                Rectangle()
                    .fill(Color.white.opacity(0.075))
                    .frame(height: 0.5)

                commandComposer
            }
            .background(TerminalTheme.background)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 0.5)
            }
            .padding(4)
        }
        .onAppear {
            pathText = store.terminalWorkingDirectory(for: tab.id, server: server.id)
            isCommandFocused = isSelectedTerminal
        }
        .onReceive(store.$terminalWorkingDirectories) { directories in
            if !isPathFocused {
                pathText = store.terminalWorkingDirectory(for: tab.id, server: server.id)
            }
        }
        .onChange(of: store.selectedTabID) { selectedTabID in
            if selectedTabID != tab.id {
                isCommandFocused = false
            }
        }
    }

    private var commandComposer: some View {
        VStack(spacing: 5) {
            Capsule()
                .fill(Color.white.opacity(0.14))
                .frame(width: 34, height: 3)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { value in
                            let nextHeight = commandInputDragStartHeight - value.translation.height
                            commandInputHeight = min(max(nextHeight, 44), 180)
                        }
                        .onEnded { _ in
                            commandInputDragStartHeight = commandInputHeight
                        }
                )
                .help("Drag to resize command editor")

            VStack(alignment: .leading, spacing: 5) {
                Text(terminalPrompt)
                    .foregroundStyle(TerminalTheme.prompt)
                    .font(.system(size: store.terminalFontSize, weight: .regular, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)

                ZStack(alignment: .topTrailing) {
                    TextEditor(text: $commandText)
                        .font(.system(size: store.terminalFontSize, weight: .regular, design: .monospaced))
                        .foregroundColor(commandColor)
                        .scrollIndicators(.hidden)
                        .scrollContentBackground(.hidden)
                        .background(Color.clear)
                        .focused($isCommandFocused)
                        .frame(maxWidth: .infinity)
                        .frame(height: commandInputHeight)
                        .padding(.leading, 6)
                        .padding(.trailing, 34)
                        .padding(.vertical, 3)
                        .overlay {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .stroke(isCommandFocused ? TerminalTheme.accent.opacity(0.45) : Color.white.opacity(0.07), lineWidth: 0.7)
                        }
                        .onTapGesture {
                            activateTerminalIfNeeded()
                            isCommandFocused = true
                        }

                    Button {
                        submitCommand()
                    } label: {
                        Image(systemName: "paperplane.fill")
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(commandText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Color.white.opacity(0.25) : TerminalTheme.accent)
                    .disabled(commandText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("Send Command")
                    .padding(.top, 5)
                    .padding(.trailing, 5)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 5)
        .padding(.bottom, 8)
    }

    private func submitCommand() {
        let rawCommand = commandText
        let command = rawCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else { return }
        commandText = ""
        if isInteractiveSessionRunning {
            let payload = rawCommand.hasSuffix("\n") || rawCommand.hasSuffix("\r") ? rawCommand : rawCommand + "\n"
            store.sendTerminalData(Data(payload.utf8), in: tab.id)
        } else {
            store.runTerminalCommand(command, in: tab.id)
        }
        isCommandFocused = true
    }

    private func enterPath() {
        isPathFocused = false
        store.changeDirectory(pathText, in: tab.id)
        isCommandFocused = true
    }

    private func handleTerminalInput(_ input: Data) {
        activateTerminalIfNeeded()
        isCommandFocused = false
        store.sendTerminalData(input, in: tab.id)
    }

    private func activateTerminalIfNeeded() {
        guard store.selectedTabID != tab.id,
              let paneID
        else { return }
        store.selectTab(tab.id, in: paneID)
    }

    private func displayPathForPrompt(_ path: String) -> String {
        let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPath.isEmpty else { return "~" }
        let homePath = "/home/\(server.username)"
        if trimmedPath == homePath {
            return "~"
        }
        if trimmedPath.hasPrefix(homePath + "/") {
            return "~" + trimmedPath.dropFirst(homePath.count)
        }
        return trimmedPath
    }
}

private enum TerminalKeyInput {
    case insert(String)
    case enter
    case backspace
    case deleteForward
    case moveLeft
    case moveRight
    case raw(String)
}

private struct TerminalDisplayInputState {
    var text = ""
    var cursorOffset = 0
    var isActive = false

    var boundedCursorOffset: Int {
        min(max(cursorOffset, 0), text.count)
    }

    var prefix: String {
        let index = text.index(text.startIndex, offsetBy: boundedCursorOffset)
        return String(text[..<index])
    }

    var suffix: String {
        let index = text.index(text.startIndex, offsetBy: boundedCursorOffset)
        return String(text[index...])
    }

    mutating func insert(_ value: String) {
        guard !value.isEmpty else { return }
        let index = text.index(text.startIndex, offsetBy: boundedCursorOffset)
        text.insert(contentsOf: value, at: index)
        cursorOffset = boundedCursorOffset + value.count
        isActive = true
    }

    mutating func backspace() {
        guard boundedCursorOffset > 0 else { return }
        let end = text.index(text.startIndex, offsetBy: boundedCursorOffset)
        let start = text.index(before: end)
        text.removeSubrange(start..<end)
        cursorOffset = boundedCursorOffset - 1
    }

    mutating func deleteForward() {
        guard boundedCursorOffset < text.count else { return }
        let start = text.index(text.startIndex, offsetBy: boundedCursorOffset)
        let end = text.index(after: start)
        text.removeSubrange(start..<end)
    }

    mutating func moveLeft() {
        cursorOffset = max(boundedCursorOffset - 1, 0)
    }

    mutating func moveRight() {
        cursorOffset = min(boundedCursorOffset + 1, text.count)
    }

    mutating func clear() {
        text = ""
        cursorOffset = 0
        isActive = true
    }
}

private struct TerminalDisplayInputLineView: View {
    let prompt: String
    let input: TerminalDisplayInputState
    let isCursorVisible: Bool

    var body: some View {
        HStack(spacing: 0) {
            Text(prompt)
                .foregroundStyle(TerminalTheme.prompt)
            Text(input.prefix)
                .foregroundStyle(TerminalTheme.foreground)
            Rectangle()
                .fill(TerminalTheme.foreground)
                .frame(width: 7, height: 16)
                .opacity(input.isActive && isCursorVisible ? 0.85 : 0.16)
            Text(input.suffix)
                .foregroundStyle(TerminalTheme.foreground)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

private struct TerminalKeyboardCaptureView: NSViewRepresentable {
    let onFocus: () -> Void
    let onInput: (TerminalKeyInput) -> Void

    func makeNSView(context: Context) -> TerminalKeyboardCaptureNSView {
        let view = TerminalKeyboardCaptureNSView()
        view.onFocus = onFocus
        view.onInput = onInput
        return view
    }

    func updateNSView(_ nsView: TerminalKeyboardCaptureNSView, context: Context) {
        nsView.onFocus = onFocus
        nsView.onInput = onInput
    }
}

private final class TerminalKeyboardCaptureNSView: NSView {
    var onFocus: (() -> Void)?
    var onInput: ((TerminalKeyInput) -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        onFocus?()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func scrollWheel(with event: NSEvent) {
        nextResponder?.scrollWheel(with: event)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self)
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command) {
            super.keyDown(with: event)
            return
        }

        if let input = Self.terminalInput(from: event) {
            onFocus?()
            onInput?(input)
        } else {
            super.keyDown(with: event)
        }
    }

    @objc func paste(_ sender: Any?) {
        guard let text = ClipboardService.readString() else { return }
        onFocus?()
        onInput?(.insert(text))
    }

    private static func terminalInput(from event: NSEvent) -> TerminalKeyInput? {
        if event.keyCode == 123 {
            return .moveLeft
        }
        if event.keyCode == 124 {
            return .moveRight
        }
        if event.keyCode == 51 {
            return .backspace
        }
        if event.keyCode == 117 {
            return .deleteForward
        }
        if event.keyCode == 36 || event.keyCode == 76 {
            return .enter
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.control),
           let scalar = event.charactersIgnoringModifiers?.lowercased().unicodeScalars.first {
            let value = scalar.value
            if value >= 97 && value <= 122,
               let controlScalar = UnicodeScalar(value - 96) {
                return .raw(String(controlScalar))
            }
            if value == 91 { return .raw("\u{1B}") }
        }

        guard let characters = event.characters, !characters.isEmpty else { return nil }
        return .insert(characters.replacingOccurrences(of: "\r", with: "\n"))
    }
}

private struct TerminalLineView: View {
    let line: String

    private var color: Color {
        let lowercasedLine = line.lowercased()
        if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return TerminalTheme.foreground
        }
        if lowercasedLine.contains("error") ||
            lowercasedLine.contains("failed") ||
            lowercasedLine.contains("denied") ||
            lowercasedLine.contains("no route") {
            return TerminalTheme.error
        }
        if lowercasedLine.contains("warning") ||
            lowercasedLine.contains("diagnostic") ||
            lowercasedLine.contains("exited with code") {
            return TerminalTheme.warning
        }
        if line.hasPrefix("[network]") {
            return TerminalTheme.network
        }
        if line.hasPrefix("$") || lowercasedLine.contains(":~$") {
            return TerminalTheme.prompt
        }
        if lowercasedLine.hasPrefix("ssh") || lowercasedLine.contains("openssh") {
            return TerminalTheme.accent
        }
        return TerminalTheme.foreground
    }

    var body: some View {
        Text(line.isEmpty ? " " : line)
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
    }
}
