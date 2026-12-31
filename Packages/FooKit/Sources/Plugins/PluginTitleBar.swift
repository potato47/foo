import AppKit
import FooCore
import FooUI
import SwiftUI
import WebKit

/// The title bar that Foo draws for the windows of plugins. The one of macOS is
/// still there, but transparent: it has the buttons, and it moves and tiles the
/// window.
struct PluginTitleBar: View {
    let id: PluginViewID
    let fallback: String
    let store: PluginStore
    let browser: PluginBrowser
    let options: PluginViewOptions
    /// Mission Control and the command line show it too.
    let didChangeTitle: (String) -> Void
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
        .onChange(of: title, initial: true) { didChangeTitle(title) }
    }

    private var title: String {
        if !browser.page.title.isEmpty { return browser.page.title }
        return store.active[id.plugin]?.manifest.views.first { $0.id == id.view }?.title ?? fallback
    }

    private var buttons: some View {
        Group {
            Button(tr("Reload"), systemImage: "arrow.clockwise") { browser.reload() }
                .help(tr("Reload"))
                .keyboardShortcut("r")
                .disabled(browser.source == nil)
            appearanceButton
            Button(tr("Keep on Top"), systemImage: options.isPinned ? "pin.fill" : "pin") {
                options.isPinned.toggle()
            }
            .help(tr("Keep on Top"))
            .accessibilityAddTraits(options.isPinned ? [.isToggle, .isSelected] : .isToggle)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(TitleBarButtonStyle())
    }

    private var appearanceButton: some View {
        let isDark = colorScheme == .dark
        let title = isDark ? tr("Switch to Light") : tr("Switch to Dark")
        return Button(title, systemImage: isDark ? "sun.max" : "moon") { options.switchAppearance(isDark: isDark) }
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

/// The title bar with a page below it.
final class PluginWindowContent: NSView {
    private let bar: NSView
    private let page: NSView

    init(
        _ page: NSView, id: PluginViewID, title: String, store: PluginStore, browser: PluginBrowser,
        options: PluginViewOptions,
    ) {
        weak var content: NSView?
        bar = .filled(with: PluginTitleBar(
            id: id, fallback: title, store: store, browser: browser, options: options,
            didChangeTitle: { content?.window?.title = $0 },
        ))
        self.page = page
        super.init(frame: .zero)
        content = self
        addSubview(bar)
        addSubview(page)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func layout() {
        super.layout()
        let (top, rest) = bounds.divided(atDistance: PluginTitleBar.height, from: .maxYEdge)
        bar.frame = top
        // It may have moved to the panel.
        if page.superview === self { page.frame = rest }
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
    func setPluginContent(_ content: PluginWindowContent, size: CGSize) {
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        contentView = content
        setContentSize(CGSize(width: size.width, height: size.height + PluginTitleBar.height))
        contentMinSize = CGSize(width: 240, height: 160 + PluginTitleBar.height)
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
