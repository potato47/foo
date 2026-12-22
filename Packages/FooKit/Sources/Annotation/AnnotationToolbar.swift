import FooCore
import FooUI
import SwiftUI

/// Buttons for the tools. Colors and sizes appear below while a tool is active.
public struct AnnotationToolButtons: View {
    @Bindable private var document: AnnotationDocument
    private let tools: [AnnotationTool]

    public init(document: AnnotationDocument, tools: [AnnotationTool]) {
        self.document = document
        self.tools = tools
    }

    public var body: some View {
        ForEach(tools) { tool in
            ToolbarIcon(tool.title, symbol: tool.symbol, isOn: document.tool == tool) {
                document.tool = document.tool == tool ? nil : tool
            }
        }
    }
}

/// Color and size of the active tool or the selected annotation.
public struct AnnotationStyleControls: View {
    @Bindable private var document: AnnotationDocument

    public init(document: AnnotationDocument) {
        self.document = document
    }

    public static func isUseful(for document: AnnotationDocument) -> Bool {
        document.selected != nil || document.tool?.usesSize == true
    }

    private var showsColors: Bool {
        if let selected = document.selected { return !selected.isRedaction }
        return document.tool?.usesColor ?? false
    }

    public var body: some View {
        HStack(spacing: 8) {
            if showsColors {
                ForEach(AnnotationStyle.Color.allCases, id: \.self) { color in
                    let isSelected = document.style.color == color
                    Button {
                        document.style.color = color
                    } label: {
                        Circle()
                            .fill(Color(cgColor: color.cgColor))
                            .strokeBorder(.primary.opacity(0.25), lineWidth: 0.5)
                            .frame(width: 16, height: 16)
                            .padding(3)
                            .overlay { Circle().strokeBorder(.tint, lineWidth: isSelected ? 2 : 0) }
                    }
                    .buttonStyle(.plain)
                    .help(color.title)
                    .accessibilityLabel(color.title)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
                Divider().frame(height: 18)
            }
            ForEach(AnnotationStyle.Size.allCases, id: \.self) { size in
                let isSelected = document.style.size == size
                Button {
                    document.style.size = size
                } label: {
                    Circle()
                        .fill(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .frame(width: size.lineWidth * 1.6 + 3, height: size.lineWidth * 1.6 + 3)
                        .frame(width: 22, height: 22)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(size.title)
                .accessibilityLabel(size.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}

extension AnnotationStyle.Color {
    @MainActor var title: String {
        switch self {
        case .red: tr("Red")
        case .orange: tr("Orange")
        case .yellow: tr("Yellow")
        case .green: tr("Green")
        case .blue: tr("Blue")
        case .purple: tr("Purple")
        case .black: tr("Black")
        case .white: tr("White")
        }
    }
}

extension AnnotationStyle.Size {
    @MainActor var title: String {
        switch self {
        case .small: tr("Small")
        case .medium: tr("Medium")
        case .large: tr("Large")
        }
    }
}
