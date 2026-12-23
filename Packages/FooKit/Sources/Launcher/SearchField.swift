import AppKit
import SwiftUI

/// A text field that passes on the keys for the list. While an input method
/// composes text, those keys belong to it and do not arrive here.
struct SearchField: NSViewRepresentable {
    enum Key {
        case up, down, open, close
    }

    @Binding var text: String
    let placeholder: String
    let onKey: (Key) -> Void

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 22)
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        field.placeholderString = placeholder
        field.setAccessibilityLabel(placeholder)
        // Replacing the text would end the composition of an input method.
        if field.stringValue != text, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
            field.stringValue = text
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SearchField

        init(_ parent: SearchField) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if textView.hasMarkedText() { return false }
            switch selector {
            case #selector(NSResponder.moveUp), #selector(NSResponder.insertBacktab): parent.onKey(.up)
            case #selector(NSResponder.moveDown), #selector(NSResponder.insertTab): parent.onKey(.down)
            case #selector(NSResponder.insertNewline): parent.onKey(.open)
            case #selector(NSResponder.cancelOperation): parent.onKey(.close)
            default: return false
            }
            return true
        }
    }
}
