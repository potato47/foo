import AppKit
import FooCore
import FooUI
import SwiftUI

/// The search field with the list below it.
struct LauncherView: View {
    /// Space around the card for the shadow of the glass.
    static let margin: CGFloat = 30
    private static let width: CGFloat = 640

    @Bindable var model: LauncherModel
    let open: (LauncherItem) -> Void
    let close: () -> Void
    let didResize: (CGSize) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                SearchField(text: $model.query, placeholder: tr("Open an app or run a command"), onKey: handle)
            }
            .padding(.horizontal, 20)
            .frame(height: 58)
            if !model.results.isEmpty {
                Divider().padding(.horizontal, 14)
                VStack(spacing: 2) {
                    ForEach(Array(model.results.enumerated()), id: \.element.id) { index, item in
                        LauncherRow(
                            item: item, number: model.showsNumbers ? index + 1 : nil,
                            isSelected: index == model.selection, isHovered: item.id == model.hovered,
                        ) { open(item) }
                            .onHover { isInside in
                                if isInside { model.hovered = item.id }
                                else if model.hovered == item.id { model.hovered = nil }
                            }
                    }
                }
                .padding(8)
            } else if model.query.contains(where: { !$0.isWhitespace }) {
                Divider().padding(.horizontal, 14)
                Text(tr("Nothing found"))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
            }
        }
        .frame(width: Self.width)
        .panelGlass(in: .rect(cornerRadius: 26))
        .padding(Self.margin)
        .fixedSize()
        .onGeometryChange(for: CGSize.self, of: \.size, action: didResize)
        .onChange(of: model.selected?.id) { announceSelection() }
    }

    private func handle(_ key: SearchField.Key) {
        switch key {
        case .up: model.move(by: -1)
        case .down: model.move(by: 1)
        case .open: if let item = model.selected { open(item) }
        case .close: close()
        }
    }

    /// The keyboard stays in the text field, so VoiceOver has to be told.
    private func announceSelection() {
        guard NSWorkspace.shared.isVoiceOverEnabled, let item = model.selected else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: "\(item.title), \(item.detail)",
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }
}

private struct LauncherRow: View {
    let item: LauncherItem
    let number: Int?
    let isSelected: Bool
    let isHovered: Bool
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                icon.frame(width: 30, height: 30)
                Text(item.title)
                    .font(.system(size: 15))
                    .lineLimit(1)
                Spacer(minLength: 12)
                Text(item.detail)
                    .foregroundStyle(.secondary)
                if let label = number.map({ "⌘\($0)" }) ?? item.shortcut {
                    Text(label)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: .rect(cornerRadius: 6))
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 42)
            .background(
                isSelected ? AnyShapeStyle(.tint.opacity(0.22)) : AnyShapeStyle(.primary.opacity(isHovered ? 0.06 : 0)),
                in: .rect(cornerRadius: 14),
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
        .accessibilityValue(item.detail)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var icon: some View {
        switch item.icon {
        case let .file(url):
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path(percentEncoded: false))).resizable()
        case let .symbol(name):
            Image(systemName: name)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 26, height: 26)
                .background(.quaternary, in: .rect(cornerRadius: 7))
        }
    }
}
