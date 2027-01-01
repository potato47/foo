/// Which commands the panel shows, and in which order.
///
/// As text, it lists identifiers separated by commas. One that the user has removed
/// has a minus sign, because what is new shows up by itself, like the command of a
/// plugin that has just been turned on.
public nonisolated struct PanelLayout: SettingValue {
    private var shown: [String] = []
    private var removed: [String] = []

    public init() {}

    public init?(settingText: String) {
        for entry in settingText.split(separator: ",") {
            let entry = entry.trimmingCharacters(in: .whitespaces)
            let isRemoved = entry.hasPrefix("-"), id = isRemoved ? String(entry.dropFirst()) : entry
            guard !id.isEmpty, !shown.contains(id), !removed.contains(id) else { continue }
            if isRemoved { removed.append(id) } else { shown.append(id) }
        }
    }

    public var settingText: String {
        (shown + removed.map { "-\($0)" }).joined(separator: ",")
    }

    /// Includes commands that are missing at the moment, as the program of a plugin may
    /// only be restarting. `defaults` are the ones that appear without being chosen.
    public func ids(defaults: [String]) -> [String] {
        shown + defaults.filter { !shown.contains($0) && !removed.contains($0) }
    }

    public mutating func add(_ id: String, defaults: [String]) {
        shown = ids(defaults: defaults).filter { $0 != id } + [id]
        removed.removeAll { $0 == id }
    }

    public mutating func remove(_ id: String, defaults: [String]) {
        shown = ids(defaults: defaults).filter { $0 != id }
        if !removed.contains(id) { removed.append(id) }
    }

    /// Takes the place of `target`, and the ones in between move up.
    public mutating func move(_ id: String, to target: String, defaults: [String]) {
        var ids = ids(defaults: defaults)
        guard id != target, let start = ids.firstIndex(of: id), let end = ids.firstIndex(of: target) else { return }
        ids.remove(at: start)
        ids.insert(id, at: end)
        shown = ids
    }
}

public extension SettingKey where Value == PanelLayout {
    static var panelCommands: Self {
        .init("panel.commands", default: PanelLayout())
    }
}
