@testable import FooCore
import Foundation
import Testing

struct PanelLayoutTests {
    private let defaults = ["area", "window", "record"]

    @Test func `starts with the defaults`() {
        #expect(PanelLayout().ids(defaults: defaults) == defaults)
        #expect(PanelLayout().settingText.isEmpty)
        #expect(PanelLayout(settingText: "") == PanelLayout())
    }

    @Test func `adds, removes and moves`() {
        var layout = PanelLayout()
        layout.add("color", defaults: defaults)
        #expect(layout.ids(defaults: defaults) == ["area", "window", "record", "color"])
        layout.move("color", to: "area", defaults: defaults)
        #expect(layout.ids(defaults: defaults) == ["color", "area", "window", "record"])
        layout.move("color", to: "window", defaults: defaults)
        #expect(layout.ids(defaults: defaults) == ["area", "window", "color", "record"])
        layout.remove("window", defaults: defaults)
        #expect(layout.ids(defaults: defaults) == ["area", "color", "record"])
        layout.add("window", defaults: defaults)
        #expect(layout.ids(defaults: defaults) == ["area", "color", "record", "window"])
        let before = layout
        layout.move("area", to: "missing", defaults: defaults)
        layout.move("area", to: "area", defaults: defaults)
        #expect(layout == before)
    }

    @Test func `shows what is new, but not what was removed`() {
        var layout = PanelLayout()
        layout.remove("area", defaults: defaults)
        #expect(layout.ids(defaults: defaults + ["plugin.a/command/go"]) == ["window", "record", "plugin.a/command/go"])
    }

    @Test func `keeps the place of A command that is missing for now`() {
        var layout = PanelLayout()
        let plugin = "plugin.a/command/go"
        layout.add("color", defaults: [plugin] + defaults)
        // The plugin is off.
        layout.remove("window", defaults: defaults)
        #expect(layout.ids(defaults: [plugin] + defaults) == [plugin, "area", "record", "color"])
    }

    @Test func `survives as text`() {
        var layout = PanelLayout()
        layout.add("plugin.a-b/command/c_d-e", defaults: defaults)
        layout.remove("area", defaults: defaults)
        #expect(layout.settingText == "window,record,plugin.a-b/command/c_d-e,-area")
        #expect(PanelLayout(settingText: layout.settingText) == layout)
        #expect(PanelLayout(settingText: " a , a,-a,-,,b")?.settingText == "a,b")
    }
}
