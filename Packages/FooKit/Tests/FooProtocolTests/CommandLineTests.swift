import ArgumentParser
@testable import FooCLIKit
import FooProtocol
import Testing

struct CommandLineTests {
    @Test(arguments: [
        ["capture", "area", "--rect", "0,0,10,10", "--copy"], ["capture", "window", "--window", "7", "--no-shadow"],
        ["capture", "screen", "-o", "-", "--format", "heic"], ["record", "start"], [
            "record",
            "start",
            "area",
            "--keys",
        ],
        ["record", "pause"], ["export", "a.mp4", "b.gif", "--from", "1", "--fps", "15"], ["ocr"], ["ocr", "-"],
        ["pin", "a.png"], ["color", "--json"], ["list", "windows"], ["history", "--limit", "3"], ["config", "get"],
        ["config", "set", "general.language", "en"], ["config", "reset", "general.language"], ["settings", "about"],
        ["panel"], ["status"], ["search"], ["search", "wx", "--limit", "3"], ["search", "计算器", "--open", "--json"],
    ])
    func accepts(_ arguments: [String]) throws {
        _ = try FooCLI.parseAsRoot(arguments)
    }

    @Test(arguments: [
        ["capture"], ["capture", "moon"], ["capture", "screen", "--rect", "0,0,1,1"], [
            "capture",
            "area",
            "--window",
            "1",
        ],
        ["capture", "screen", "-o", "-", "--json"], ["capture", "screen", "--delay", "-1"],
        ["record", "start", "screen", "-o", "a.gif"], ["record", "start", "--duration", "0"], ["config", "set", "x"],
        ["search", "--open"], ["search", " "], ["search", "a", "--limit", "0"],
    ])
    func rejects(_ arguments: [String]) {
        #expect(throws: (any Error).self) { try FooCLI.parseAsRoot(arguments) }
    }

    @Test func `parses rectangles`() {
        #expect(ScreenRect(text: "1,2.5, 30,40") == ScreenRect(x: 1, y: 2.5, width: 30, height: 40))
        #expect(ScreenRect(text: "-100,0,5,5") == ScreenRect(x: -100, y: 0, width: 5, height: 5))
        for text in ["", "1,2,3", "1,2,0,4", "1,2,3,-4", "a,b,c,d", "1,2,3,4,5"] {
            #expect(ScreenRect(text: text) == nil)
        }
    }

    @Test func `aligns columns with chinese text`() {
        #expect(Console.table([["访达", "x"], ["Safari", "y"]]) == "访达    x\nSafari  y")
    }

    @Test func `makes paths absolute`() {
        #expect(Paths.absolute("/a/../b.png") == "/b.png")
        #expect(Paths.absolute("x.png").hasPrefix("/"))
        #expect(!Paths.absolute("~/x.png").contains("~"))
    }
}
