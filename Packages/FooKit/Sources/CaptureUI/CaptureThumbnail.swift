import AppKit
import FooCore
import FooProtocol
import FooUI
import SwiftUI
import UniformTypeIdentifiers

/// A thumbnail in the corner after a capture, like the one macOS shows.
///
/// It can be dragged into other apps. A click opens the capture.
public enum CaptureThumbnail {
    public struct Action: Identifiable {
        public let id: String
        public let title: String
        public let symbol: String
        public let perform: () -> Void

        public init(_ title: String, symbol: String, perform: @escaping () -> Void) {
            self.id = symbol
            self.title = title
            self.symbol = symbol
            self.perform = perform
        }
    }

    private static var panel: FloatingPanel?
    private static var dismissal: Task<Void, Never>?

    public static func show(_ item: CaptureItem, actions: [Action], onOpen: @escaping () -> Void) async {
        guard SettingsStore.shared[.showsThumbnail] else { return }
        guard let image = await CaptureLibrary.shared.thumbnail(for: item, maximumSize: 480) else { return }
        dismiss(animated: false)

        let panel = FloatingPanel(level: .statusBar)
        let view = ThumbnailView(
            image: image, item: item,
            actions: actions.map { action in
                Action(action.title, symbol: action.symbol) {
                    dismiss()
                    action.perform()
                }
            },
            onOpen: {
                dismiss()
                onOpen()
            },
            onClose: { dismiss() },
            onHover: { $0 ? dismissal?.cancel() : scheduleDismissal() },
        )
        panel.setContent(view)
        guard let screen = NSScreen.withPointer else { return }
        let size = panel.frame.size
        panel.setFrameOrigin(CGPoint(x: screen.visibleFrame.maxX - size.width, y: screen.visibleFrame.minY))
        panel.fadeIn(duration: 0.25)
        self.panel = panel
        scheduleDismissal()
    }

    public static func dismiss(animated: Bool = true) {
        dismissal?.cancel()
        if animated { panel?.fadeOut() } else { panel?.orderOut(nil) }
        panel = nil
    }

    private static func scheduleDismissal() {
        dismissal?.cancel()
        dismissal = Task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { dismiss() }
        }
    }
}

private struct ThumbnailView: View {
    let image: NSImage
    let item: CaptureItem
    let actions: [CaptureThumbnail.Action]
    let onOpen: () -> Void
    let onClose: () -> Void
    let onHover: (Bool) -> Void

    @State private var isHovered = false

    var body: some View {
        Image(nsImage: image)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(maxWidth: 200, maxHeight: 150)
            .overlay(alignment: .bottomTrailing) {
                if let duration = item.duration {
                    Text(Duration.seconds(duration).formatted(.time(pattern: .minuteSecond)))
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.6), in: .capsule)
                        .padding(6)
                        .opacity(isHovered ? 0 : 1)
                }
            }
            .clipShape(.rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.35)) }
            .contentShape(.rect)
            .onTapGesture(perform: onOpen)
            .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
            .overlay(alignment: .bottom) {
                if isHovered {
                    GlassEffectContainer {
                        HStack(spacing: 4) {
                            ForEach(actions) { action in
                                Button(action.title, systemImage: action.symbol, action: action.perform)
                                    .help(action.title)
                            }
                        }
                        .labelStyle(.iconOnly)
                        .glassButton()
                        .controlSize(.small)
                    }
                    .padding(8)
                    .transition(.opacity)
                }
            }
            .overlay(alignment: .topLeading) {
                if isHovered {
                    Button(tr("Close"), systemImage: "xmark", action: onClose)
                        .labelStyle(.iconOnly)
                        .glassButton()
                        .buttonBorderShape(.circle)
                        .controlSize(.small)
                        .padding(6)
                        .transition(.opacity)
                }
            }
            .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
            .padding(24)
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.15)) { isHovered = hovering }
                onHover(hovering)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(item.kind == .screenshot ? tr("New screenshot") : tr("New recording"))
            .accessibilityAction(.default, onOpen)
    }
}

public extension SettingKey where Value == Bool {
    static var showsThumbnail: Self {
        .init("capture.thumbnail", default: true)
    }
}
