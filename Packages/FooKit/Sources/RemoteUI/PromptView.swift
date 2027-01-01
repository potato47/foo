import FooCore
import FooProtocol
import FooUI
import SwiftUI

/// The question, the content of the prompt and the buttons.
struct PromptView: View {
    /// Space around the card for the shadow of the glass.
    static let margin: CGFloat = 30
    private static let width: CGFloat = 520

    let question: Question
    let prompt: any Prompt
    let didResize: (CGSize) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // The text comes from another program and can have any length.
            HeightLimit(240) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: question.message)
                            .font(.system(size: 17, weight: .semibold))
                            .accessibilityAddTraits(.isHeader)
                        if let detail = question.detail {
                            Text(verbatim: detail).foregroundStyle(.primary.opacity(0.75))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            prompt.content
            HStack(spacing: 10) {
                if let source = question.source {
                    Text(tr("From \(source)"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
                ForEach(prompt.buttons) { PromptButtonView(button: $0) }
                    .layoutPriority(1)
            }
        }
        .padding(20)
        .frame(width: Self.width)
        .panelGlass(in: .rect(cornerRadius: 26))
        .padding(Self.margin)
        .fixedSize()
        .onGeometryChange(for: CGSize.self, of: \.size, action: didResize)
    }
}

private struct PromptButtonView: View {
    let button: PromptButton

    var body: some View {
        let label = Button(action: button.action) {
            HStack(spacing: 6) {
                Text(verbatim: button.title).lineLimit(1)
                if let shortcut = button.shortcut {
                    Text(verbatim: shortcut).opacity(0.7).accessibilityHidden(true)
                }
            }
            .frame(minWidth: 52)
        }
        .controlSize(.large)
        if button.isProminent {
            if button.isDestructive {
                label.buttonStyle(.glassProminent).tint(.red)
            } else {
                label.buttonStyle(.glassProminent)
            }
        } else {
            label.glassButton().foregroundStyle(button.isDestructive ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
        }
    }
}

/// As high as its content, up to a limit.
private struct HeightLimit: Layout {
    let limit: CGFloat

    init(_ limit: CGFloat) {
        self.limit = limit
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let ideal = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? ideal.width, height: min(ideal.height, limit))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

extension View {
    /// The background of a text field on the glass.
    func promptField() -> some View {
        padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 12))
    }
}
