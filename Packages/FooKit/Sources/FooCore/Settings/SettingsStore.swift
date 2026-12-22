import Foundation
import Observation
import SwiftUI

/// A value that can be stored as text, so that `foo config` and
/// `defaults read` show the same thing.
public protocol SettingValue: Equatable, Sendable {
    init?(settingText: String)
    var settingText: String { get }
    /// The accepted values, if there is a fixed set.
    static var allowedTexts: [String]? { get }
}

public extension SettingValue {
    static var allowedTexts: [String]? {
        nil
    }
}

public extension SettingValue where Self: RawRepresentable, RawValue == String {
    init?(settingText: String) {
        self.init(rawValue: settingText)
    }

    var settingText: String {
        rawValue
    }
}

public extension SettingValue where Self: RawRepresentable & CaseIterable, RawValue == String {
    static var allowedTexts: [String]? {
        allCases.map(\.rawValue)
    }
}

extension Bool: SettingValue {
    public init?(settingText: String) {
        switch settingText.lowercased() {
        case "true", "yes", "on", "1": self = true
        case "false", "no", "off", "0": self = false
        default: return nil
        }
    }

    public var settingText: String {
        self ? "true" : "false"
    }

    public static var allowedTexts: [String]? {
        ["true", "false"]
    }
}

extension Int: SettingValue {
    public init?(settingText: String) {
        self.init(settingText)
    }

    public var settingText: String {
        String(self)
    }
}

extension Double: SettingValue {
    public init?(settingText: String) {
        guard let value = Double(settingText), value.isFinite else { return nil }
        self = value
    }

    public var settingText: String {
        String(self)
    }
}

extension String: SettingValue {
    public init?(settingText: String) {
        self = settingText
    }

    public var settingText: String {
        self
    }
}

/// The name, type and default of one setting. Modules declare their own keys
/// in extensions.
public struct SettingKey<Value: SettingValue>: Sendable {
    public let name: String
    public let defaultValue: Value
    let isValid: @Sendable (Value) -> Bool

    public init(
        _ name: String,
        default defaultValue: Value,
        isValid: @escaping @Sendable (Value) -> Bool = { _ in true },
    ) {
        self.name = name
        self.defaultValue = defaultValue
        self.isValid = isValid
    }
}

public extension SettingKey where Value: Comparable {
    init(_ name: String, default defaultValue: Value, in range: ClosedRange<Value>) {
        self.init(name, default: defaultValue) { range.contains($0) }
    }
}

public extension SettingKey {
    init(_ name: String, default defaultValue: Value, oneOf values: [Value]) {
        self.init(name, default: defaultValue) { values.contains($0) }
    }
}

/// Settings in the user defaults, observable from SwiftUI.
@Observable
public final class SettingsStore {
    public static let shared = SettingsStore(defaults: .standard)

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var registered: [String: RegisteredSetting] = [:]
    @ObservationIgnored private var observers: [String: [() -> Void]] = [:]
    private var texts: [String: String] = [:]

    private struct RegisteredSetting {
        let defaultText: String
        let allowed: [String]?
        let isValid: (String) -> Bool
    }

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public subscript<Value>(key: SettingKey<Value>) -> Value {
        get {
            let text = texts[key.name] ?? defaults.string(forKey: key.name)
            guard let text, let value = Value(settingText: text), key.isValid(value) else { return key.defaultValue }
            return value
        }
        set {
            guard newValue != self[key] else { return }
            store(newValue.settingText, for: key.name)
        }
    }

    public func binding<Value>(_ key: SettingKey<Value>) -> Binding<Value> {
        Binding { self[key] } set: { self[key] = $0 }
    }

    /// Runs `action` whenever the setting changes, from any source.
    public func observe<Value>(_ key: SettingKey<Value>, _ action: @escaping (Value) -> Void) {
        observers[key.name, default: []].append { [unowned self] in action(self[key]) }
    }

    private func store(_ text: String?, for name: String) {
        // The dictionary is what SwiftUI observes. The defaults are the truth
        // for the next launch.
        texts[name] = text
        defaults.set(text, forKey: name)
        observers[name]?.forEach { $0() }
    }

    // MARK: Access by name, for the command line

    /// Makes a setting available to `foo config`.
    public func register<Value>(_ key: SettingKey<Value>) {
        registered[key.name] = RegisteredSetting(
            defaultText: key.defaultValue.settingText,
            allowed: Value.allowedTexts,
            isValid: { Value(settingText: $0).map(key.isValid) ?? false },
        )
    }

    public var registeredNames: [String] {
        registered.keys.sorted()
    }

    public func entry(named name: String) -> (value: String, defaultValue: String, allowed: [String]?)? {
        guard let setting = registered[name] else { return nil }
        let stored = texts[name] ?? defaults.string(forKey: name)
        let value = stored.flatMap { setting.isValid($0) ? $0 : nil } ?? setting.defaultText
        return (value, setting.defaultText, setting.allowed)
    }

    /// Returns false when the name is unknown or the value is not accepted.
    @discardableResult
    public func set(_ text: String?, forName name: String) -> Bool {
        guard let setting = registered[name] else { return false }
        if let text, !setting.isValid(text) { return false }
        store(text, for: name)
        return true
    }
}
