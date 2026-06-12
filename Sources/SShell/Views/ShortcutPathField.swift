import AppKit
import SwiftUI

struct ShortcutPathField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var font: NSFont
    var textColor: NSColor
    var onSubmit: () -> Void
    var onEditingChanged: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, onSubmit: onSubmit, onEditingChanged: onEditingChanged)
    }

    func makeNSView(context: Context) -> ShortcutPathTextField {
        let textField = ShortcutPathTextField()
        textField.cell = ShortcutPathTextFieldCell(textCell: text)
        textField.delegate = context.coordinator
        textField.stringValue = text
        textField.placeholderString = placeholder
        textField.font = font
        textField.textColor = textColor
        textField.onSubmit = onSubmit
        textField.isBordered = false
        textField.drawsBackground = false
        textField.focusRingType = .none
        textField.isEditable = true
        textField.isSelectable = true
        textField.usesSingleLineMode = true
        textField.lineBreakMode = .byTruncatingMiddle
        textField.cell?.usesSingleLineMode = true
        textField.cell?.lineBreakMode = .byTruncatingMiddle
        textField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        textField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return textField
    }

    func updateNSView(_ textField: ShortcutPathTextField, context: Context) {
        context.coordinator.text = $text
        context.coordinator.onSubmit = onSubmit
        context.coordinator.onEditingChanged = onEditingChanged
        textField.placeholderString = placeholder
        textField.font = font
        textField.textColor = textColor
        textField.onSubmit = onSubmit

        if textField.currentEditor() == nil, textField.stringValue != text {
            textField.stringValue = text
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        var onSubmit: () -> Void
        var onEditingChanged: (Bool) -> Void

        init(
            text: Binding<String>,
            onSubmit: @escaping () -> Void,
            onEditingChanged: @escaping (Bool) -> Void
        ) {
            self.text = text
            self.onSubmit = onSubmit
            self.onEditingChanged = onEditingChanged
        }

        func controlTextDidBeginEditing(_ notification: Notification) {
            onEditingChanged(true)
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let textField = notification.object as? NSTextField else { return }
            text.wrappedValue = textField.stringValue.replacingOccurrences(of: "\n", with: "")
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let textField = notification.object as? NSTextField else { return }
            text.wrappedValue = textField.stringValue.replacingOccurrences(of: "\n", with: "")
            onEditingChanged(false)
        }

        func control(
            _ control: NSControl,
            textView: NSTextView,
            doCommandBy commandSelector: Selector
        ) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                text.wrappedValue = textView.string.replacingOccurrences(of: "\n", with: "")
                onSubmit()
                return true
            }

            return false
        }
    }
}

final class ShortcutPathTextField: NSTextField {
    var onSubmit: (() -> Void)?

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: ToolbarControlMetrics.height)
    }
}

final class ShortcutPathTextFieldCell: NSTextFieldCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        centeredRect(forBounds: rect)
    }

    override func edit(
        withFrame rect: NSRect,
        in controlView: NSView,
        editor textObj: NSText,
        delegate: Any?,
        event: NSEvent?
    ) {
        super.edit(withFrame: centeredRect(forBounds: rect), in: controlView, editor: textObj, delegate: delegate, event: event)
    }

    override func select(
        withFrame rect: NSRect,
        in controlView: NSView,
        editor textObj: NSText,
        delegate: Any?,
        start selStart: Int,
        length selLength: Int
    ) {
        super.select(
            withFrame: centeredRect(forBounds: rect),
            in: controlView,
            editor: textObj,
            delegate: delegate,
            start: selStart,
            length: selLength
        )
    }

    private func centeredRect(forBounds rect: NSRect) -> NSRect {
        let baseRect = super.drawingRect(forBounds: rect)
        let textHeight = cellSize(forBounds: rect).height
        let yOffset = max(0, (rect.height - textHeight) / 2)
        return NSRect(
            x: baseRect.origin.x,
            y: rect.origin.y + yOffset - 0.5,
            width: baseRect.width,
            height: min(textHeight, rect.height)
        )
    }
}
