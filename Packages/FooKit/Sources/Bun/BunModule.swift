import FooCore
import SwiftUI

/// The page of Bun in the settings. The modules that need it get `runtime`.
///
/// There is no command that changes it. A caller could otherwise choose the
/// program that gets the keys for AI models.
public final class BunModule: FooModule {
    public let id = "bun"
    public let runtime: BunRuntime

    public init(runtime: BunRuntime = BunRuntime()) {
        self.runtime = runtime
    }

    public var commands: [FooCommand] {
        []
    }

    public var settingsPane: SettingsPane? {
        SettingsPane(id: id, title: "Bun", symbol: "shippingbox", group: .extensions) { [runtime] in
            BunSettings(bun: runtime)
        }
    }
}
