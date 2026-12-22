import FooCore
import SwiftUI

struct AppearancePane: View {
    @State private var settings = SettingsStore.shared

    var body: some View {
        Form {
            Section {
                HStack(spacing: 20) {
                    ForEach(Appearance.allCases, id: \.self) { appearance in
                        AppearanceOption(appearance: appearance, isSelected: settings[.appearance] == appearance) {
                            settings[.appearance] = appearance
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            } header: {
                Text(tr("Appearance"))
            }
            Section {
                HStack(spacing: 12) {
                    ForEach(Accent.allCases, id: \.self) { accent in
                        AccentOption(accent: accent, isSelected: settings[.accent] == accent) {
                            settings[.accent] = accent
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            } header: {
                Text(tr("Accent color"))
            } footer: {
                Text(settings[.accent].title)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .formStyle(.grouped)
    }
}

/// A miniature window in the appearance, like the one in System Settings.
private struct AppearanceOption: View {
    let appearance: Appearance
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(spacing: 8) {
                preview
                    .frame(width: 104, height: 68)
                    .clipShape(.rect(cornerRadius: 10))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.15), lineWidth: 1)
                    }
                    .padding(3)
                    .overlay {
                        RoundedRectangle(cornerRadius: 13).strokeBorder(.tint, lineWidth: isSelected ? 3 : 0)
                    }
                Text(appearance.title)
                    .font(.callout)
                    .fontWeight(isSelected ? .semibold : .regular)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var preview: some View {
        switch appearance {
        case .light: miniature.environment(\.colorScheme, .light)
        case .dark: miniature.environment(\.colorScheme, .dark)
        case .system:
            miniature.environment(\.colorScheme, .light)
                .overlay {
                    miniature.environment(\.colorScheme, .dark)
                        .mask { HStack(spacing: 0) { Color.clear; Color.black } }
                }
        }
    }

    private var miniature: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(
                colors: [.blue.opacity(0.75), .purple.opacity(0.75)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing,
            )
            .background(.background)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 3) {
                    ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 5, height: 5) }
                }
                Capsule().fill(.tint).frame(width: 34, height: 6)
                Capsule().fill(.primary.opacity(0.2)).frame(width: 52, height: 5)
            }
            .padding(8)
            .frame(width: 84, height: 56, alignment: .topLeading)
            .background(.background, in: .rect(cornerRadius: 7))
            .offset(x: 14, y: 16)
        }
    }
}

private struct AccentOption: View {
    let accent: Accent
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            Circle()
                .fill(fill)
                .frame(width: 22, height: 22)
                .overlay {
                    if isSelected { Circle().fill(.white).frame(width: 8, height: 8) }
                }
                .overlay { Circle().strokeBorder(.primary.opacity(0.15)) }
        }
        .buttonStyle(.plain)
        .help(accent.title)
        .accessibilityLabel(accent.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var fill: AnyShapeStyle {
        guard accent == .system else { return AnyShapeStyle(accent.color.gradient) }
        return AnyShapeStyle(AngularGradient(
            colors: [.blue, .purple, .pink, .red, .orange, .yellow, .green, .blue], center: .center,
        ))
    }
}

extension Appearance {
    var title: String {
        switch self {
        case .system: tr("Auto")
        case .light: tr("Light")
        case .dark: tr("Dark")
        }
    }
}

extension Accent {
    var title: String {
        switch self {
        case .system: tr("Same as macOS")
        case .blue: tr("Blue")
        case .purple: tr("Purple")
        case .pink: tr("Pink")
        case .red: tr("Red")
        case .orange: tr("Orange")
        case .yellow: tr("Yellow")
        case .green: tr("Green")
        case .graphite: tr("Graphite")
        }
    }
}
