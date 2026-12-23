import AppKit
import SwiftUI

/// A text field without a border that passes on the keys for what is around it,
/// such as a list. While an input method composes text, those keys belong to it
/// and do not arrive here.
public struct PanelTextField: NSViewRepresentable {
    public enum Key {
        case up, down, submit, close
    }

    @Binding private var text: String
    private let placeholder: String
    /// What VoiceOver reads. The placeholder when nil.
    private let label: String?
    private let fontSize: CGFloat
    private let isSecure: Bool
    private let onKey: (Key) -> Void

    public init(
        text: Binding<String>, placeholder: String, label: String? = nil, fontSize: CGFloat, isSecure: Bool = false,
        onKey: @escaping (Key) -> Void,
    ) {
        self._text = text
        self.placeholder = placeholder
        self.label = label
        self.fontSize = fontSize
        self.isSecure = isSecure
        self.onKey = onKey
    }

    public func makeNSView(context: Context) -> NSTextField {
        let field = isSecure ? NSSecureTextField() : NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: fontSize)
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    public func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        field.placeholderString = placeholder
        field.setAccessibilityLabel(label ?? placeholder)
        // Replacing the text would end the composition of an input method.
        if field.stringValue != text, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
            field.stringValue = text
        }
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    public final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PanelTextField

        init(_ parent: PanelTextField) {
            self.parent = parent
        }

        public func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        public func control(_: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if textView.hasMarkedText() { return false }
            switch selector {
            case #selector(NSResponder.moveUp), #selector(NSResponder.insertBacktab): parent.onKey(.up)
            case #selector(NSResponder.moveDown), #selector(NSResponder.insertTab): parent.onKey(.down)
            case #selector(NSResponder.insertNewline): parent.onKey(.submit)
            case #selector(NSResponder.cancelOperation): parent.onKey(.close)
            default: return false
            }
            return true
        }
    }
}
