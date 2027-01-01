import SwiftUI

/// Adaptive colors for the settings window across light and dark appearances.
public struct SettingsPalette: Sendable {
    public let sidebar: Color
    public let canvas: Color
    public let card: Color
    public let cardBorder: Color
    public let divider: Color
    public let selection: Color
    public let hover: Color
    public let controlTrack: Color
    public let controlThumb: Color
    public let keycap: Color

    public static func forScheme(_ colorScheme: ColorScheme) -> Self {
        if colorScheme == .dark {
            Self(
                sidebar: Color(red: 0.11, green: 0.11, blue: 0.115),
                canvas: Color(red: 0.145, green: 0.145, blue: 0.152),
                card: Color(red: 0.18, green: 0.18, blue: 0.19),
                cardBorder: Color.white.opacity(0.08),
                divider: Color.white.opacity(0.08),
                selection: Color.white.opacity(0.13),
                hover: Color.white.opacity(0.06),
                controlTrack: Color.black.opacity(0.28),
                controlThumb: Color(red: 0.27, green: 0.27, blue: 0.30),
                keycap: Color.white.opacity(0.08),
            )
        } else {
            Self(
                sidebar: Color(red: 0.933, green: 0.933, blue: 0.925),
                canvas: Color(red: 0.976, green: 0.976, blue: 0.974),
                card: Color.white,
                cardBorder: Color.black.opacity(0.075),
                divider: Color.black.opacity(0.075),
                selection: Color.black.opacity(0.105),
                hover: Color.black.opacity(0.05),
                controlTrack: Color.black.opacity(0.055),
                controlThumb: Color.white,
                keycap: Color.black.opacity(0.045),
            )
        }
    }
}

/// A settings page with a pinned inline header (draggable like a title bar) and
/// a scrolling card column on a neutral canvas.
public struct SettingsPage<HeaderTrailing: View, TopAccessory: View, Content: View>: View {
    private let title: String
    private let subtitle: String?
    private let headerTrailing: HeaderTrailing
    private let topAccessory: TopAccessory
    private let content: Content
    @Environment(\.colorScheme) private var colorScheme

    public init(
        title: String,
        subtitle: String? = nil,
        @ViewBuilder headerTrailing: () -> HeaderTrailing,
        @ViewBuilder topAccessory: () -> TopAccessory,
        @ViewBuilder content: () -> Content,
    ) {
        self.title = title
        self.subtitle = subtitle
        self.headerTrailing = headerTrailing()
        self.topAccessory = topAccessory()
        self.content = content()
    }

    public var body: some View {
        let palette = SettingsPalette.forScheme(colorScheme)
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: title)
                        .font(.system(size: 19, weight: .semibold))
                        .lineLimit(1)
                    if let subtitle {
                        Text(verbatim: subtitle)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                headerTrailing
            }
            .padding(.horizontal, 28)
            .padding(.top, 20)
            .padding(.bottom, 14)
            .background { WindowDragHandle() }

            if !(TopAccessory.self == EmptyView.self) {
                topAccessory
                    .padding(.horizontal, 28)
                    .padding(.bottom, 12)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.top, 2)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.automatic)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.canvas)
    }
}

public extension SettingsPage where HeaderTrailing == EmptyView, TopAccessory == EmptyView {
    init(title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(
            title: title, subtitle: subtitle,
            headerTrailing: { EmptyView() }, topAccessory: { EmptyView() }, content: content,
        )
    }
}

public extension SettingsPage where TopAccessory == EmptyView {
    init(
        title: String,
        subtitle: String? = nil,
        @ViewBuilder headerTrailing: () -> HeaderTrailing,
        @ViewBuilder content: () -> Content,
    ) {
        self.init(
            title: title, subtitle: subtitle,
            headerTrailing: headerTrailing, topAccessory: { EmptyView() }, content: content,
        )
    }
}

/// An elevated white (or dark surface) rounded card with automatic subtle dividers
/// between rows and optional header and footer labels outside the card.
public struct SettingsSection<Header: View, Footer: View, Content: View>: View {
    private let header: Header
    private let footer: Footer
    private let content: Content
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    public init(
        @ViewBuilder content: () -> Content,
        @ViewBuilder header: () -> Header,
        @ViewBuilder footer: () -> Footer,
    ) {
        self.content = content()
        self.header = header()
        self.footer = footer()
    }

    public var body: some View {
        let palette = SettingsPalette.forScheme(colorScheme)
        VStack(alignment: .leading, spacing: 8) {
            if !(Header.self == EmptyView.self) {
                header
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 4)
            }
            Group(subviews: content) { subviews in
                if !subviews.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(subviews.indices, id: \.self) { index in
                            subviews[index]
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                            if index < subviews.count - 1 {
                                Rectangle()
                                    .fill(palette.divider)
                                    .frame(height: 1 / max(displayScale, 1))
                                    .padding(.horizontal, 16)
                            }
                        }
                    }
                    .background(palette.card, in: .rect(cornerRadius: 12))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(palette.cardBorder, lineWidth: 1)
                    }
                }
            }
            if !(Footer.self == EmptyView.self) {
                footer
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }
}

public extension SettingsSection where Header == EmptyView, Footer == EmptyView {
    init(@ViewBuilder content: () -> Content) {
        self.init(content: content, header: { EmptyView() }, footer: { EmptyView() })
    }
}

public extension SettingsSection where Header == Text, Footer == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { Text(verbatim: title) }, footer: { EmptyView() })
    }
}

public extension SettingsSection where Header == EmptyView, Footer == Text {
    init(footer: String, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { EmptyView() }, footer: { Text(verbatim: footer) })
    }
}

public extension SettingsSection where Header == Text, Footer == Text {
    init(_ title: String, footer: String, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { Text(verbatim: title) }, footer: { Text(verbatim: footer) })
    }
}

public extension SettingsSection where Footer == EmptyView {
    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header) {
        self.init(content: content, header: header, footer: { EmptyView() })
    }
}

public extension SettingsSection where Header == EmptyView {
    init(@ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.init(content: content, header: { EmptyView() }, footer: footer)
    }
}

/// A single row inside a `SettingsSection` with leading text and a trailing control.
public struct SettingsRow<Label: View, Control: View>: View {
    private let label: Label
    private let control: Control

    public init(@ViewBuilder label: () -> Label, @ViewBuilder control: () -> Control) {
        self.label = label()
        self.control = control()
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 16) {
            label
                .frame(maxWidth: .infinity, alignment: .leading)
            control
        }
    }
}

public extension SettingsRow where Label == SettingsRowLabel {
    init(_ title: String, subtitle: String? = nil, @ViewBuilder control: () -> Control) {
        self.init(label: { SettingsRowLabel(title, subtitle: subtitle) }, control: control)
    }
}

/// Standard two-line title and muted subtitle for rows inside settings cards.
public struct SettingsRowLabel: View {
    private let title: String
    private let subtitle: String?

    public init(_ title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title)
                .font(.system(size: 13.5))
            if let subtitle {
                Text(verbatim: subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A switch row that keeps the full text label bound to the toggle for accessibility.
public struct SettingsToggleRow: View {
    private let title: String
    private let subtitle: String?
    @Binding private var isOn: Bool

    public init(_ title: String, subtitle: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.subtitle = subtitle
        _isOn = isOn
    }

    public var body: some View {
        Toggle(isOn: $isOn) {
            SettingsRowLabel(title, subtitle: subtitle)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
    }
}

/// A compact popup picker row inside a settings card.
public struct SettingsPickerRow<Selection: Hashable, Content: View>: View {
    private let title: String
    private let subtitle: String?
    @Binding private var selection: Selection
    private let content: Content

    public init(
        _ title: String,
        subtitle: String? = nil,
        selection: Binding<Selection>,
        @ViewBuilder content: () -> Content,
    ) {
        self.title = title
        self.subtitle = subtitle
        _selection = selection
        self.content = content()
    }

    public var body: some View {
        SettingsRow(title, subtitle: subtitle) {
            Picker(title, selection: $selection) { content }
                .labelsHidden()
                .fixedSize()
        }
    }
}

/// A soft pill or rounded-rect segmented control matching the settings style.
public struct SettingsSegmentedControl<Selection: Hashable>: View {
    public struct Option: Identifiable {
        public let value: Selection
        public let title: String

        public var id: Selection {
            value
        }

        public init(_ title: String, value: Selection) {
            self.title = title
            self.value = value
        }
    }

    @Binding private var selection: Selection
    private let options: [Option]
    private let isPill: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var namespace

    public init(selection: Binding<Selection>, options: [Option], isPill: Bool = true) {
        _selection = selection
        self.options = options
        self.isPill = isPill
    }

    public var body: some View {
        let palette = SettingsPalette.forScheme(colorScheme)
        let outerRadius: CGFloat = isPill ? 999 : 8
        let innerRadius: CGFloat = isPill ? 999 : 6
        HStack(spacing: 2) {
            ForEach(options) { option in
                let isSelected = selection == option.value
                Button {
                    withAnimation(.snappy(duration: 0.2)) { selection = option.value }
                } label: {
                    Text(verbatim: option.title)
                        .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .padding(.horizontal, isPill ? 14 : 11)
                        .padding(.vertical, isPill ? 5 : 4)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: innerRadius)
                                    .fill(palette.controlThumb)
                                    .overlay {
                                        if colorScheme == .dark {
                                            RoundedRectangle(cornerRadius: innerRadius)
                                                .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.5)
                                        }
                                    }
                                    .shadow(
                                        color: .black.opacity(colorScheme == .dark ? 0.35 : 0.08),
                                        radius: 2, y: 1,
                                    )
                                    .matchedGeometryEffect(id: "selection", in: namespace)
                            }
                        }
                        .contentShape(.rect(cornerRadius: innerRadius))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(palette.controlTrack, in: .rect(cornerRadius: outerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: outerRadius)
                .strokeBorder(palette.cardBorder, lineWidth: 0.5)
        }
    }
}

/// A compact rounded capsule search box for settings headers.
public struct SettingsSearchField: View {
    @Binding private var text: String
    private let prompt: String
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isFocused: Bool

    public init(_ prompt: String, text: Binding<String>) {
        self.prompt = prompt
        _text = text
    }

    public var body: some View {
        let palette = SettingsPalette.forScheme(colorScheme)
        let focusRing = Color(nsColor: .keyboardFocusIndicatorColor)
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("", text: $text, prompt: Text(verbatim: prompt))
                .textFieldStyle(.plain)
                .focusEffectDisabled()
                .focused($isFocused)
                .font(.system(size: 13))
                .onExitCommand {
                    if text.isEmpty { isFocused = false } else { text = "" }
                }
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("Clear"))
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(palette.card, in: .capsule)
        .overlay {
            Capsule()
                .strokeBorder(
                    isFocused ? AnyShapeStyle(focusRing) : AnyShapeStyle(palette.cardBorder),
                    lineWidth: 1,
                )
        }
        .overlay {
            if isFocused {
                Capsule()
                    .stroke(focusRing.opacity(0.6), lineWidth: 3)
                    .padding(-1.5)
            }
        }
        .contentShape(.capsule)
        .onTapGesture { isFocused = true }
        .animation(.easeInOut(duration: 0.12), value: isFocused)
    }
}
