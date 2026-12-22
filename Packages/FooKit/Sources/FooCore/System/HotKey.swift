import AppKit
import Carbon.HIToolbox

/// A key with modifiers, independent of the keyboard layout.
public nonisolated struct HotKey: Hashable, Sendable {
    public let keyCode: UInt16
    public let modifiers: Modifiers

    public struct Modifiers: OptionSet, Hashable, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) {
            self.rawValue = rawValue
        }

        public static let control = Modifiers(rawValue: 1 << 0)
        public static let option = Modifiers(rawValue: 1 << 1)
        public static let shift = Modifiers(rawValue: 1 << 2)
        public static let command = Modifiers(rawValue: 1 << 3)

        /// In the order macOS displays them.
        static let all: [(modifier: Modifiers, name: String, symbol: String, carbon: Int)] = [
            (.control, "ctrl", "⌃", controlKey),
            (.option, "opt", "⌥", optionKey),
            (.shift, "shift", "⇧", shiftKey),
            (.command, "cmd", "⌘", cmdKey),
        ]

        public init(_ flags: NSEvent.ModifierFlags) {
            var modifiers: Modifiers = []
            if flags.contains(.control) { modifiers.insert(.control) }
            if flags.contains(.option) { modifiers.insert(.option) }
            if flags.contains(.shift) { modifiers.insert(.shift) }
            if flags.contains(.command) { modifiers.insert(.command) }
            self = modifiers
        }

        public var symbols: String {
            Self.all.filter { contains($0.modifier) }.map(\.symbol).joined()
        }

        var carbonFlags: UInt32 {
            Self.all.filter { contains($0.modifier) }.reduce(0) { $0 | UInt32($1.carbon) }
        }

        public var eventFlags: NSEvent.ModifierFlags {
            var flags: NSEvent.ModifierFlags = []
            if contains(.control) { flags.insert(.control) }
            if contains(.option) { flags.insert(.option) }
            if contains(.shift) { flags.insert(.shift) }
            if contains(.command) { flags.insert(.command) }
            return flags
        }
    }

    public init(keyCode: Int, modifiers: Modifiers) {
        self.keyCode = UInt16(keyCode)
        self.modifiers = modifiers
    }

    /// Nil when the combination would get in the way of typing.
    public init?(event: NSEvent) {
        self.init(keyCode: Int(event.keyCode), modifiers: Modifiers(event.modifierFlags))
        if isNeededForTyping { return nil }
    }

    private var isNeededForTyping: Bool {
        !KeyNames.isFunctionKey(keyCode) && modifiers.isDisjoint(with: [.control, .option, .command])
    }

    /// The symbols shown in menus, such as `⌥⌘4`.
    @MainActor public var displayText: String {
        modifiers.symbols + KeyNames.displayName(of: keyCode)
    }
}

nonisolated extension HotKey: SettingValue {
    /// Text such as `opt+cmd+4`. The key is its name on a US keyboard.
    public init?(settingText: String) {
        var modifiers: Modifiers = []
        var keyCode: UInt16?
        for part in settingText.lowercased().split(separator: "+") {
            if let match = Modifiers.all.first(where: { $0.name == part }) {
                modifiers.insert(match.modifier)
            } else if let code = KeyNames.code(named: String(part)), keyCode == nil {
                keyCode = code
            } else {
                return nil
            }
        }
        guard let keyCode else { return nil }
        self.init(keyCode: Int(keyCode), modifiers: modifiers)
        if isNeededForTyping { return nil }
    }

    public var settingText: String {
        let names = Modifiers.all.filter { modifiers.contains($0.modifier) }.map(\.name)
        return (names + [KeyNames.name(of: keyCode)]).joined(separator: "+")
    }
}

/// A shortcut that may have been removed by the user.
public nonisolated struct HotKeySetting: SettingValue {
    public let hotKey: HotKey?

    public init(_ hotKey: HotKey?) {
        self.hotKey = hotKey
    }

    public init?(settingText: String) {
        if settingText == "none" {
            self.init(nil)
        } else if let hotKey = HotKey(settingText: settingText) {
            self.init(hotKey)
        } else {
            return nil
        }
    }

    public var settingText: String {
        hotKey?.settingText ?? "none"
    }
}

public nonisolated enum KeyNames {
    static let functionKeys: [UInt16: String] = [
        UInt16(kVK_F1): "F1", UInt16(kVK_F2): "F2", UInt16(kVK_F3): "F3", UInt16(kVK_F4): "F4",
        UInt16(kVK_F5): "F5", UInt16(kVK_F6): "F6", UInt16(kVK_F7): "F7", UInt16(kVK_F8): "F8",
        UInt16(kVK_F9): "F9", UInt16(kVK_F10): "F10", UInt16(kVK_F11): "F11", UInt16(kVK_F12): "F12",
        UInt16(kVK_F13): "F13", UInt16(kVK_F14): "F14", UInt16(kVK_F15): "F15", UInt16(kVK_F16): "F16",
        UInt16(kVK_F17): "F17", UInt16(kVK_F18): "F18", UInt16(kVK_F19): "F19", UInt16(kVK_F20): "F20",
    ]

    public static func isFunctionKey(_ code: UInt16) -> Bool {
        functionKeys[code] != nil
    }

    /// Keys whose symbol does not depend on the layout: setting name and symbol.
    private static let special: [UInt16: (name: String, symbol: String)] = [
        UInt16(kVK_Space): ("space", "Space"), UInt16(kVK_Return): ("return", "↩"),
        UInt16(kVK_Tab): ("tab", "⇥"), UInt16(kVK_Escape): ("escape", "⎋"),
        UInt16(kVK_Delete): ("delete", "⌫"), UInt16(kVK_ForwardDelete): ("forwarddelete", "⌦"),
        UInt16(kVK_LeftArrow): ("left", "←"), UInt16(kVK_RightArrow): ("right", "→"),
        UInt16(kVK_UpArrow): ("up", "↑"), UInt16(kVK_DownArrow): ("down", "↓"),
        UInt16(kVK_Home): ("home", "↖"), UInt16(kVK_End): ("end", "↘"),
        UInt16(kVK_PageUp): ("pageup", "⇞"), UInt16(kVK_PageDown): ("pagedown", "⇟"),
        UInt16(kVK_ANSI_KeypadEnter): ("enter", "⌅"),
    ]

    private static let ansi: [UInt16: String] = [
        UInt16(kVK_ANSI_A): "a", UInt16(kVK_ANSI_B): "b", UInt16(kVK_ANSI_C): "c", UInt16(kVK_ANSI_D): "d",
        UInt16(kVK_ANSI_E): "e", UInt16(kVK_ANSI_F): "f", UInt16(kVK_ANSI_G): "g", UInt16(kVK_ANSI_H): "h",
        UInt16(kVK_ANSI_I): "i", UInt16(kVK_ANSI_J): "j", UInt16(kVK_ANSI_K): "k", UInt16(kVK_ANSI_L): "l",
        UInt16(kVK_ANSI_M): "m", UInt16(kVK_ANSI_N): "n", UInt16(kVK_ANSI_O): "o", UInt16(kVK_ANSI_P): "p",
        UInt16(kVK_ANSI_Q): "q", UInt16(kVK_ANSI_R): "r", UInt16(kVK_ANSI_S): "s", UInt16(kVK_ANSI_T): "t",
        UInt16(kVK_ANSI_U): "u", UInt16(kVK_ANSI_V): "v", UInt16(kVK_ANSI_W): "w", UInt16(kVK_ANSI_X): "x",
        UInt16(kVK_ANSI_Y): "y", UInt16(kVK_ANSI_Z): "z",
        UInt16(kVK_ANSI_0): "0", UInt16(kVK_ANSI_1): "1", UInt16(kVK_ANSI_2): "2", UInt16(kVK_ANSI_3): "3",
        UInt16(kVK_ANSI_4): "4", UInt16(kVK_ANSI_5): "5", UInt16(kVK_ANSI_6): "6", UInt16(kVK_ANSI_7): "7",
        UInt16(kVK_ANSI_8): "8", UInt16(kVK_ANSI_9): "9",
        UInt16(kVK_ANSI_Minus): "-", UInt16(kVK_ANSI_Equal): "=", UInt16(kVK_ANSI_LeftBracket): "[",
        UInt16(kVK_ANSI_RightBracket): "]", UInt16(kVK_ANSI_Semicolon): ";", UInt16(kVK_ANSI_Quote): "'",
        UInt16(kVK_ANSI_Comma): ",", UInt16(kVK_ANSI_Period): ".", UInt16(kVK_ANSI_Slash): "/",
        UInt16(kVK_ANSI_Backslash): "\\", UInt16(kVK_ANSI_Grave): "`",
    ]

    static func name(of code: UInt16) -> String {
        special[code]?.name ?? functionKeys[code]?.lowercased() ?? ansi[code] ?? "key\(code)"
    }

    static func code(named name: String) -> UInt16? {
        if let code = ansi.first(where: { $0.value == name })?.key { return code }
        if let code = special.first(where: { $0.value.name == name })?.key { return code }
        if let code = functionKeys.first(where: { $0.value.lowercased() == name })?.key { return code }
        guard name.hasPrefix("key") else { return nil }
        return UInt16(name.dropFirst(3))
    }

    /// The label of a key in the current keyboard layout.
    @MainActor public static func displayName(of code: UInt16) -> String {
        if let symbol = special[code]?.symbol ?? functionKeys[code] { return symbol }
        return layoutCharacter(for: code)?.uppercased() ?? ansi[code]?.uppercased() ?? "?"
    }

    @MainActor private static func layoutCharacter(for code: UInt16) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        return data.withUnsafeBytes { buffer in
            guard let layout = buffer.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            var deadKeys: UInt32 = 0
            var length = 0
            var characters = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(
                layout, code, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, characters.count, &length, &characters,
            )
            guard status == noErr, length > 0 else { return nil }
            let text = String(utf16CodeUnits: characters, count: length).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
    }
}
