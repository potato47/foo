import FooProtocol
import SwiftUI

/// Something the user can do.
///
/// A command is defined once. The panel, the menu, global shortcuts and
/// Shortcuts all run it through `CommandRegistry`.
public struct FooCommand: Identifiable {
    public let id: String
    public let symbol: String
    public let defaultHotKey: HotKey?
    /// The shortcut leaves the menu bar panel open, so that it can be captured.
    public let capturesPanel: Bool
    /// Whether the panel and the menu of the icon show it. The search and the
    /// shortcuts always do.
    public let isInMenu: Bool
    /// Whether it can have a shortcut. Something that is only there for a while cannot.
    public let isLasting: Bool
    private let makeTitle: () -> String
    private let makeFullTitle: (() -> String)?
    private let checkAvailability: () -> Bool
    private let checkWindow: () -> Bool
    /// Without `@MainActor`, an action without `await` would run on another thread.
    let action: @MainActor () async throws -> Void

    public init(
        id: String,
        title: @autoclosure @escaping () -> String,
        fullTitle: (() -> String)? = nil,
        symbol: String,
        hotKey: HotKey? = nil,
        capturesPanel: Bool = false,
        isInMenu: Bool = true,
        isLasting: Bool = true,
        isAvailable: @escaping () -> Bool = { true },
        hasOpenWindow: @escaping () -> Bool = { false },
        action: @escaping @MainActor () async throws -> Void,
    ) {
        self.id = id
        self.symbol = symbol
        self.defaultHotKey = hotKey
        self.capturesPanel = capturesPanel
        self.isInMenu = isInMenu
        self.isLasting = isLasting
        self.makeTitle = title
        self.makeFullTitle = fullTitle
        self.checkAvailability = isAvailable
        self.checkWindow = hasOpenWindow
        self.action = action
    }

    /// The title in the current language and state.
    public var title: String {
        makeTitle()
    }

    /// The title where nothing around it tells which tool the command belongs to.
    public var fullTitle: String {
        makeFullTitle?() ?? title
    }

    /// Whether the command does something in the current state.
    public var isAvailable: Bool {
        checkAvailability()
    }

    /// Whether the command goes back to a window that is already open.
    public var hasOpenWindow: Bool {
        checkWindow()
    }

    var hotKeySetting: SettingKey<HotKeySetting> {
        SettingKey("hotkey.\(id)", default: HotKeySetting(defaultHotKey))
    }
}

/// A page in the settings window.
public struct SettingsPane: Identifiable {
    public enum Group: Sendable {
        case tools, extensions
    }

    public let id: String
    public let symbol: String
    public let group: Group
    private let makeTitle: () -> String
    public let content: () -> AnyView

    public init(
        id: String,
        title: @autoclosure @escaping () -> String,
        symbol: String,
        group: Group = .tools,
        @ViewBuilder content: @escaping () -> some View,
    ) {
        self.id = id
        self.symbol = symbol
        self.group = group
        self.makeTitle = title
        self.content = { AnyView(content()) }
    }

    public var title: String {
        makeTitle()
    }
}

/// What the menu bar icon shows while a tool is busy.
public struct StatusIndicator: Equatable {
    public let symbol: String
    public let text: String
    public let isPaused: Bool

    public init(symbol: String, text: String, isPaused: Bool) {
        self.symbol = symbol
        self.text = text
        self.isPaused = isPaused
    }
}

/// One tool. The app shell knows modules only through this protocol.
public protocol FooModule: AnyObject {
    var id: String { get }
    var commands: [FooCommand] { get }
    /// The section of the menu bar panel.
    var panelSection: AnyView? { get }
    var settingsPane: SettingsPane? { get }
    var statusIndicator: StatusIndicator? { get }
    /// Adds the handlers for the command line tool and the names of settings.
    func register(with router: RemoteRouter, settings: SettingsStore)
    /// Called before the app quits.
    func stop() async
}

public extension FooModule {
    var panelSection: AnyView? {
        nil
    }

    var settingsPane: SettingsPane? {
        nil
    }

    var statusIndicator: StatusIndicator? {
        nil
    }

    func register(with _: RemoteRouter, settings _: SettingsStore) {}
    func stop() async {}
}
