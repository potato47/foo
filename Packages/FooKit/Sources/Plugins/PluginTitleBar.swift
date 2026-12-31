import AppKit
import FooCore
import FooUI
import SwiftUI
import WebKit

/// The title bar that Foo draws for the windows of plugins. The one of macOS is
/// still there, but transparent: it has the buttons, and it moves and tiles the
/// window.
struct PluginTitleBar: View {
    let page: PluginPage
    @Environment(\.colorScheme) private var colorScheme

    /// The buttons of macOS have to be in its center.
    static let height = NSWindow.frameRect(forContentRect: .zero, styleMask: .titled).height

    var body: some View {
        ZStack {
            Text(verbatim: title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                // As much space on both sides, so that the title is in the center.
                .padding(.horizontal, 3 * TitleBarButtonStyle.width + 12)
                .allowsHitTesting(false)
            HStack(spacing: 0) {
                Spacer()
                buttons
            }
            .padding(.trailing, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { TitleBarHandle() }
        .background(.background)
        .overlay(alignment: .bottom) { Divider() }
        // Mission Control and the command line show it too.
        .onChange(of: title, initial: true) { page.window?.title = title }
    }

    private var title: String {
        let title = page.browser.page.title
        return title.isEmpty ? page.title : title
    }

    private var buttons: some View {
        Group {
            Button(tr("Reload"), systemImage: "arrow.clockwise") { page.browser.reload() }
                .help(tr("Reload"))
                .keyboardShortcut("r")
                .disabled(page.browser.source == nil)
            appearanceButton
            Button(tr("Keep on Top"), systemImage: page.options.isPinned ? "pin.fill" : "pin") {
                page.options.isPinned.toggle()
            }
            .help(tr("Keep on Top"))
            .accessibilityAddTraits(page.options.isPinned ? [.isToggle, .isSelected] : .isToggle)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(TitleBarButtonStyle())
    }

    private var appearanceButton: some View {
        let isDark = colorScheme == .dark
        let title = isDark ? tr("Switch to Light") : tr("Switch to Dark")
        return Button(title, systemImage: isDark ? "sun.max" : "moon") { page.options.switchAppearance(isDark: isDark) }
            .help(title)
    }
}

/// Moves the window. The view of Foo covers the title bar of macOS, which would
/// do it otherwise, and a gesture of SwiftUI cannot do both this and a double click.
private struct TitleBarHandle: NSViewRepresentable {
    private final class Handle: NSView {
        override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
            true
        }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            guard event.clickCount == 2 else { return window.performDrag(with: event) }
            // What the user has chosen in System Settings › Desktop & Dock.
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
            case "None": break
            case "Minimize": if window.styleMask.contains(.miniaturizable) { window.miniaturize(nil) }
            default: window.zoom(nil)
            }
        }
    }

    func makeNSView(context _: Context) -> NSView {
        Handle()
    }

    func updateNSView(_: NSView, context _: Context) {}
}

/// Narrower than the ones of macOS, so that a small window has space for its title.
private struct TitleBarButtonStyle: ButtonStyle {
    static let width: CGFloat = 28
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13))
            .foregroundStyle(isEnabled ? .secondary : .quaternary)
            .frame(width: Self.width, height: 22)
            .background(
                .primary.opacity(!isEnabled ? 0 : configuration.isPressed ? 0.14 : isHovered ? 0.07 : 0),
                in: .rect(cornerRadius: 6),
            )
            .contentShape(.rect)
            .onHover { isHovered = $0 }
    }
}

/// A page in a window, below a title bar or alone.
final class PluginWindowContent: NSView {
    private let bar: NSView?
    private let page: NSView

    init(_ view: NSView, _ page: PluginPage, hasBar: Bool) {
        bar = hasBar ? .filled(with: PluginTitleBar(page: page)) : nil
        self.page = view
        super.init(frame: .zero)
        bar.map(addSubview)
        addSubview(view)
        if !hasBar { wantsLayer = true }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// Without a frame, the window has nothing else that sets it off.
    override var wantsUpdateLayer: Bool {
        bar == nil
    }

    override func updateLayer() {
        layer?.drawPluginEdge()
    }

    var pageSize: CGSize {
        CGSize(width: bounds.width, height: bounds.height - (bar == nil ? 0 : PluginTitleBar.height))
    }

    override func layout() {
        super.layout()
        let (top, rest) = bounds.divided(atDistance: bar == nil ? 0 : PluginTitleBar.height, from: .maxYEdge)
        bar?.frame = top
        // It may have moved to the panel.
        if page.superview === self { page.frame = rest }
    }
}

extension CALayer {
    /// Rounds a page off and draws the edge above it.
    func drawPluginEdge() {
        cornerRadius = 12
        cornerCurve = .continuous
        masksToBounds = true
        borderWidth = 1
        borderColor = NSColor.separatorColor.cgColor
    }
}

extension NSView {
    /// SwiftUI content that takes the size it gets, also below a title bar.
    static func filled(with content: some View) -> NSView {
        let view = FirstClickHostingView(rootView: content.fooTheme())
        view.sizingOptions = []
        view.safeAreaRegions = []
        return view
    }
}

extension NSWindow {
    /// The size is the one of the page.
    func setPage(_ view: NSView, _ page: PluginPage, hasBar: Bool = true, size: CGSize) {
        let bar = hasBar ? PluginTitleBar.height : 0
        title = page.title
        contentView = PluginWindowContent(view, page, hasBar: hasBar)
        setContentSize(CGSize(width: size.width, height: size.height + bar))
        if hasBar {
            titlebarAppearsTransparent = true
            titleVisibility = .hidden
        } else {
            isOpaque = false
            backgroundColor = .clear
            hasShadow = true
        }
        contentMinSize = CGSize(width: min(size.width, 240), height: min(size.height, 160) + bar)
    }

    /// The page can be used with the keyboard at once.
    func focusPage() {
        guard firstResponder === self else { return }
        func page(in view: NSView) -> NSView? {
            view is WKWebView ? view : view.subviews.lazy.compactMap { page(in: $0) }.first
        }
        if let page = contentView.flatMap(page) { makeFirstResponder(page) }
    }
}
