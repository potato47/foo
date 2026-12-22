import FooCore
import SwiftUI

/// A glass card in the menu bar panel.
public struct PanelCard<Content: View>: View {
    private let title: String?
    private let content: Content

    public init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                Text(title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
            }
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelGlass(in: .rect(cornerRadius: PanelMetrics.cardRadius))
    }
}

public enum PanelMetrics {
    public static let width: CGFloat = 332
    public static let spacing: CGFloat = 10
    public static let cardRadius: CGFloat = 22
}

/// A round button with a label below, as in Control Center.
public struct PanelButton: View {
    private let command: FooCommand
    @Environment(CommandRegistry.self) private var registry

    public init(_ command: FooCommand) {
        self.command = command
    }

    public var body: some View {
        Button {
            registry.run(command.id)
        } label: {
            VStack(spacing: 6) {
                Image(systemName: command.symbol)
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 44, height: 44)
                    .background(.quaternary, in: .circle)
                Text(command.title)
                    .font(.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(PanelButtonStyle())
        .help(helpText)
        .accessibilityLabel(command.title)
    }

    private var helpText: String {
        guard let hotKey = registry.hotKey(for: command) else { return command.title }
        return "\(command.title)  \(hotKey.displayText)"
    }
}

/// Highlights on hover and shrinks slightly while pressed.
public struct PanelButtonStyle: ButtonStyle {
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isHovered || configuration.isPressed ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            .animation(.snappy(duration: 0.18), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .onHover { isHovered = $0 }
    }
}

/// A round switch, such as the microphone in the recording section.
public struct PanelToggle: View {
    private let title: String
    private let symbol: String
    private let offSymbol: String
    @Binding private var isOn: Bool

    public init(_ title: String, symbol: String, offSymbol: String, isOn: Binding<Bool>) {
        self.title = title
        self.symbol = symbol
        self.offSymbol = offSymbol
        self._isOn = isOn
    }

    public var body: some View {
        Toggle(isOn: $isOn) {
            Image(systemName: isOn ? symbol : offSymbol)
                .font(.system(size: 14, weight: .medium))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .frame(width: 34, height: 34)
                .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .circle)
        }
        .toggleStyle(.button)
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }
}
