import AppKit
@testable import Bun
@testable import FooCore
import FooProtocol
import Foundation
@testable import Plugins
import Testing
import WebKit

/// The module with real programs, as other programs and the user see it.
struct PluginsModuleTests {
    private let bench: PluginBench
    private let store: PluginStore
    private let module: PluginsModule

    init() throws {
        bench = try PluginBench()
        for id in ["a", "b"] {
            try bench.write(id, name: id.uppercased(), permissions: id == "b" ? ["ui"] : [], offers: [
                ("command.add", ["id": "go", "title": "Go", "inPanel": true]),
                ("command.add", ["id": "wait", "title": "Wait"]), ("command.add", ["id": "fails", "title": "Fails"]),
                ("interface.add", ["name": "add", "arguments": [["name": "by", "type": "any", "default": 1]]]),
                ("interface.add", ["name": "wait"]),
            ])
        }
        store = bench.store()
        module = PluginsModule(store: store)
        module.register(with: bench.router, settings: .shared)
        bench.router.handle(InputCommand.self) { .init(text: "\($0.question.message)!") }
        bench.router.handle(ShowPanelCommand.self) { _ in Acknowledgement() }
        try store.enable("a")
    }

    private func fails(
        _ code: RemoteError.Code, _ command: some RemoteCommand, from caller: RemoteCaller = .commandLine(nil),
    ) async {
        await #expect { try await bench.router.send(command, from: caller) }
            throws: { ($0 as? RemoteError)?.code == code }
    }

    private func call(_ interface: String = "add", timeout: Double? = 20) -> PluginCallCommand {
        PluginCallCommand(
            plugin: "a", interface: interface, arguments: .object(["by": .string("private")]), timeout: timeout,
        )
    }

    @Test func `calls the interfaces of plugins that are turned on`() async throws {
        // Also right after the start.
        let list = try await bench.router.send(PluginListCommand())
        #expect(list.map(\.id) == ["a"] && list[0].interfaces.map(\.name) == ["add", "wait"])
        #expect(list[0].commands.map(\.id) == ["go", "wait", "fails"])
        #expect(try await bench.router.send(PluginListCommand(plugin: "a")) == list)
        await fails(.invalidRequest, PluginListCommand(plugin: "b"))
        #expect(try await bench.router.send(call()) == .object(["by": .string("private")]))
        await fails(.invalidRequest, call("remove"))
        await fails(.invalidRequest, call("wait"))
        let slow = PluginCallCommand(plugin: "a", interface: "wait", arguments: .object([:]), timeout: 0.2)
        await fails(.failed, slow)
        try await wait { bench.support.text("PluginLogs/a.log").contains("cancelled") }

        try bench.access.set(.plugin, isAllowed: false)
        await fails(.notAllowed, call())
        await fails(.notAllowed, PluginListCommand())
        try bench.access.set(.plugin, isAllowed: true)
        bench.audit.load()
        let calls = bench.audit.entries.filter { $0.command == "plugin.call" }
        #expect(calls.count == 5 && calls.last?.detail == "a add")
        #expect(try !String(decoding: WireFormat.encoder().encode(calls), as: UTF8.self).contains("private"))

        try store.disable("a")
        await fails(.invalidRequest, call())
        await module.stop()
    }

    @Test func `runs A command once at A time`() async throws {
        #expect(try await bench.router.send(PluginRunCommand(plugin: "a", command: "go")).output == "ran go")
        await #expect { try await bench.router.send(PluginRunCommand(plugin: "a", command: "fails")) }
            throws: { ($0 as? RemoteError)?.message == "why" }
        await fails(.invalidRequest, PluginRunCommand(plugin: "a", command: "other"))
        await fails(.invalidRequest, PluginRunCommand(plugin: "b", command: "go"))

        let router = bench.router
        let task = Task { try await router.send(PluginRunCommand(plugin: "a", command: "wait")) }
        try await wait { bench.support.text("PluginLogs/a.log").contains("waiting") }
        await fails(.failed, PluginRunCommand(plugin: "a", command: "wait"))
        // The one who waits gets to know that the program has gone.
        try store.disable("a")
        await #expect(throws: RemoteError.self) { try await task.value }
        await module.stop()
    }

    @Test func `offers the commands to the user`() async throws {
        let settings = try SettingsStore(defaults: #require(UserDefaults(suiteName: "foo-tests-\(UUID().uuidString)")))
        let registry = CommandRegistry(modules: [module], settings: settings)
        module.commandsDidChange = { registry.commandsDidChange() }
        try await wait { registry.commands.count == 4 }
        #expect(module.commands.map(\.id) == ["go", "wait", "fails"]
            .map { "plugin.a/command/\($0)" } + ["plugins.manage"])
        #expect(module.commands.map(\.isInMenu) == [true, false, false, true])
        #expect(module.commands[0].title == "Go" && module.commands[0].fullTitle.contains("A"))
        let service = try #require(store.services["a"])
        try await service.tell("command.remove", ["id": .string("go")])
        try await wait { registry.command("plugin.a/command/go") == nil }
        try store.disable("a")
        try await wait { registry.commands.map(\.id) == ["plugins.manage"] }
        await module.stop()
    }

    @Test func `helps to write A plugin, but does not turn it on`() async throws {
        let project = try TemporaryFolder(), router = bench.router
        func write(_ script: String) throws {
            try project.write(["id": "new", "name": "New", "command": ["sh", "run.sh"]], to: "plugin.json")
            try project.write(script, to: "run.sh")
            try project.write(PluginBench.program, to: "program.pl")
        }
        let install = PluginInstallCommand(path: project.url.path(percentEncoded: false))
        let restart = PluginRestartCommand(plugin: "new")
        try write("exec perl program.pl")
        #expect(try await router.send(install).map(\.state) == [.off])
        await fails(.invalidRequest, restart)
        await fails(.invalidRequest, PluginLogCommand(plugin: "new", lines: 1))
        #expect(store.active["new"] == nil)

        // What only the user can do.
        try store.enable("new")
        #expect(try await router.send(restart).state == .running)
        try write("echo second; echo third; exit 3")
        await #expect { try await router.send(restart) }
            throws: { ($0 as? RemoteError)?.message.contains("3") == true }
        // The next attempt may already have written its first line.
        #expect(try await router.send(PluginLogCommand(plugin: "new", lines: 3)).text.contains("second\nthird"))

        try project.write("{", to: "plugin.json")
        let new = try #require(await router.send(PluginStatusCommand()).first { $0.id == "new" })
        #expect(new.state == .invalid && new.problem != nil)
        await fails(.invalidRequest, install)
        await module.stop()
    }

    @Test func `gives A program only what the user has agreed to`() async throws {
        let b = try store.enable("b"), a = try #require(store.services["a"])
        func ask(_ service: PluginService, _ name: String) async throws -> JSONValue {
            try await service.tell("request", [
                "name": .string(name), "arguments": .object(["message": .string("Hi")]),
            ])
        }
        #expect(try await ask(b, "ui.input") == .object(["text": .string("Hi!")]))
        for (service, name, code) in [
            (b, "app.panel", RemoteError.Code.notAllowed), (a, "ui.input", .notAllowed),
            (b, "ui.nothing", .invalidRequest),
        ] {
            await #expect { try await ask(service, name) } throws: { ($0 as? RemoteError)?.code == code }
        }
        bench.audit.load()
        #expect(bench.audit.entries.first { $0.command == "ui.input" && $0.error == nil }?.plugin == "B")
        await module.stop()
    }

    @Test func `explains mistakes to the author`() async throws {
        let service = try #require(store.services["a"])
        for (method, parameters, part) in [
            ("nonsense", [:], "nonsense"), ("command.add", ["id": .string("a")], "“title”"),
            ("window.open", ["id": .string("a"), "file": .string("no.html")], "no.html"),
            ("tray.add", ["id": .string("a"), "view": .object(["file": .integer(1)])], "“view.file”"),
        ] as [(String, [String: JSONValue], String)] {
            await #expect { try await service.tell(method, parameters) } throws: {
                ($0 as? RemoteError)?.code == .invalidRequest && $0.localizedDescription.contains(part)
            }
        }
        await module.stop()
    }
}

struct PluginWindowTests {
    private let bench: PluginBench
    private let store: PluginStore
    private let module: PluginsModule
    private let service: PluginService
    private let id = "main-\(UUID().uuidString.prefix(8))"

    init() throws {
        bench = try PluginBench()
        try bench.write("a", name: "A")
        try bench.support.write(
            "<title></title><script>foo.on('n', (n) => { document.title += n })</script>",
            to: "Plugins/a/index.html",
        )
        store = bench.store()
        module = PluginsModule(store: store)
        service = try store.enable("a")
    }

    private var window: PluginWindow? {
        module.host.windows["a", id]
    }

    private func open(_ options: [String: JSONValue] = [:]) async throws {
        try await service.tell("window.open", [
            "id": .string(id), "file": .string("index.html"), "dock": .boolean(false),
        ].merging(options) { $1 })
    }

    private func tell(_ method: String, _ more: [String: JSONValue] = [:]) async throws {
        try await service.tell(method, ["id": .string(id)].merging(more) { $1 })
    }

    @Test func `opens, changes and closes A window`() async throws {
        try await open(["width": .integer(300), "height": .integer(200)])
        let first = try #require(window)
        #expect(first.frame.isVisible && first.page.title == "A")
        #expect(first.frame.contentView?.bounds.size == CGSize(width: 300, height: 200 + PluginTitleBar.height))
        #expect(first.frame.styleMask.contains(.resizable) && first.frame is PluginFloatingWindow)
        #expect(module.commands.map(\.id) == ["plugin.a/window/\(id)", "plugins.manage"])

        try await tell("window.set", ["title": .string("New"), "width": .integer(400), "resizable": .boolean(false)])
        #expect(first.page.title == "New" && !first.frame.styleMask.contains(.resizable))
        #expect(first.frame.contentView?.bounds.width == 400)

        try await tell("window.hide")
        #expect(!first.frame.isVisible && module.commands.map(\.id) == ["plugins.manage"])
        try await tell("window.show")
        #expect(first.frame.isVisible)
        // The same name is the same window, with the same page.
        try await open(["title": .string("Again")])
        #expect(window === first && first.page.title == "Again")

        try await tell("window.close")
        #expect(window == nil && !first.frame.isVisible)
        // The program may not know it yet.
        try await tell("window.show")
        #expect(window == nil)
        await module.stop()
    }

    @Test func `asks the program before it closes`() async throws {
        let log = { bench.support.text("PluginLogs/a.log") }
        try bench.support.write(["isPrevented": true], to: "Plugins/a/window.closing.json")
        try await open(["hasClose": .boolean(true)])
        let first = try #require(window)
        first.frame.performClose(nil)
        try await wait { log().contains("window.closing") }
        // A round trip later, the answer has arrived.
        try await tell("window.set")
        #expect(window === first && first.frame.isVisible)

        try bench.support.write(["isPrevented": false], to: "Plugins/a/window.closing.json")
        first.frame.performClose(nil)
        try await wait { window == nil }

        // Nobody can answer.
        try await open(["hasClose": .boolean(true)])
        try store.disable("a")
        try #require(window).frame.performClose(nil)
        #expect(window == nil)
        await module.stop()
    }

    @Test func `sends messages to A hidden page`() async throws {
        try await open(["show": .boolean(false)])
        let window = try #require(window)
        #expect(!window.frame.isVisible)
        try await wait { window.page.browser.page.url?.scheme == "foo-plugin" && !window.page.browser.page.isLoading }
        for number in 1 ... 3 {
            try await service.tell("send", ["event": .string("n"), "data": .integer(number)])
        }
        try await wait { window.page.browser.page.title == "123" }
        await module.stop()
    }

    @Test func `keeps A window while the program starts again`() async throws {
        try await open()
        let window = try #require(window)
        try await service.tell("window.open", [
            "id": .string("hidden"), "file": .string("index.html"), "show": .boolean(false),
        ])
        #expect(module.host.windows["a", "hidden"] != nil)
        try kill(#require(bench.starts("a").first), SIGKILL)
        try await wait { bench.starts("a").count == 2 && service.isReady }
        #expect(self.window === window && window.frame.isVisible)
        // Nobody could show this one again.
        #expect(module.host.windows["a", "hidden"] == nil)
        try store.disable("a")
        // It says that the plugin is off.
        #expect(window.frame.isVisible && window.page.source == nil)
        await module.stop()
    }
}

struct PluginSiteTests {
    /// Sends two events and never ends by itself.
    private struct Endless: StreamingCommand, Codable {
        typealias Response = Acknowledgement
        static let module = APIModule.ai
        static let action = "stream"
    }

    private final class Flag {
        var value = false
    }

    private let ended = Flag()
    private let folder: TemporaryFolder
    private let store: PluginStore
    private let bench: PluginBench

    init() throws {
        folder = try TemporaryFolder()
        bench = try PluginBench()
        let files = FileManager.default, ui = folder.url.appending(path: "ui")
        try files.createDirectory(at: ui.appending(path: "assets"), withIntermediateDirectories: true)
        for (name, text) in [
            "secret.txt": "secret", "ui/index.html": "<script type=module src=/assets/main.js></script>",
            "ui/assets/main.js": "document.title = 'ready'", "ui/ä b.css": "a {}",
        ] {
            try Data(text.utf8).write(to: folder.url.appending(path: name))
        }
        try files.createSymbolicLink(
            at: ui.appending(path: "out.txt"), withDestinationURL: folder.url.appending(path: "secret.txt"),
        )
        try files.createSymbolicLink(
            at: ui.appending(path: "in.js"), withDestinationURL: ui.appending(path: "assets/main.js"),
        )
        let router = bench.router
        router.handle(InputCommand.self) { .init(text: "\($0.question.message)!") }
        router.handle(ShowPanelCommand.self) { _ in Acknowledgement() }
        router.handle(Endless.self) { [ended] _, emit in
            defer { ended.value = true }
            try await emit(Data(#"{"part":1}"#.utf8))
            try await emit(Data(#"{"part":2}"#.utf8))
            try await Task.sleep(for: .seconds(60))
            return Acknowledgement()
        }
        try bench.write("a", name: "A", permissions: ["ui", "ai"])
        store = bench.store()
        try store.enable("a")
    }

    private var files: PluginFiles {
        PluginFiles(
            root: folder.url.appending(path: "ui"), page: "index.html", plugin: "a", name: "A", permissions: [.ui, .ai],
        )
    }

    private func request(
        _ address: String, token: String? = nil, method: String = "GET", body: String = "",
    ) throws -> URLRequest {
        var request = try URLRequest(url: #require(URL(string: address)))
        request.httpMethod = method
        request.httpBody = Data(body.utf8)
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    @Test func `reads only its own folder`() async throws {
        let site = PluginSite(store: store)
        func answer(_ path: String) async throws -> PluginSite.Response {
            try await site.respond(to: request("foo-plugin://a\(path)")) { _ in }
        }
        #expect(try await answer("/").status == 403)
        site.show(files)
        let page = try await answer("/")
        #expect(page.status == 200 && page.type == "text/html; charset=utf-8")
        #expect(try await answer("/assets/main.js?v=1").type == "text/javascript; charset=utf-8")
        #expect(try await answer("/%C3%A4%20b.css").type == "text/css; charset=utf-8")
        #expect(try await answer("/in.js").status == 200)
        for path in [
            "/missing", "/assets", "/out.txt", "/../secret.txt", "/%2e%2e/secret.txt", "/..%2Fsecret.txt",
            "/assets/%2e%2e%2f%2e%2e%2fsecret.txt", "/a%00",
        ] {
            #expect(try await answer(path).status == 404, "\(path)")
        }
        #expect(try await site.respond(to: request("foo-plugin://b/")) { _ in }.status == 403)
        #expect(try await site.respond(to: request("foo-plugin://a/", method: "POST")) { _ in }.status == 405)
        site.show(nil)
        #expect(try await answer("/").status == 403 && site.script == nil)
    }

    @Test func `reaches Foo only with the token of the page`() async throws {
        let site = PluginSite(store: store)
        site.show(files)
        let script = try #require(site.script)
        #expect(script.isForMainFrameOnly && script.injectionTime == .atDocumentStart)
        let token = try #require(script.source.firstMatch(of: /token: "(\w+)"/)).1
        func status(_ path: String, _ token: String?, method: String = "POST") async throws -> Int {
            let request = try self.request(
                "foo-plugin://a/_foo/v1\(path)", token: token, method: method, body: #"{"message":"Hi"}"#,
            )
            return await site.respond(to: request) { _ in }.status
        }
        #expect(try await status("/ui/input", String(token)) == 200)
        #expect(try await status("/ui/input", nil) == 401)
        #expect(try await status("/ui/input", "wrong") == 401)
        #expect(try await status("/ui/input", String(token), method: "GET") == 405)
        #expect(try await status("/ui/nothing", String(token)) == 404)
        // The plugin has no permission for this.
        #expect(try await status("/app/panel", String(token)) == 403)

        /// Functions of the program itself need none.
        func invoke(_ token: String?) async throws -> PluginSite.Response {
            try await site.respond(to: self.request(
                "foo-plugin://a/_foo/invoke", token: token, method: "POST", body: #"{"name":"echo","arguments":[1]}"#,
            )) { _ in }
        }
        #expect(try await invoke(String(token)).body == Data("[1]".utf8))
        #expect(try await invoke("wrong").status == 401)

        // It ends with the page.
        site.show(files)
        #expect(try await status("/ui/input", String(token)) == 401)
        await store.stop()
    }

    /// The parts above, as WebKit uses them, with the SDK.
    @Test func `shows A page that uses Foo`() async throws {
        let browser = try PluginBrowser(#require(store.active["a"]).manifest, store: store)
        await browser.open(.files(files))
        #expect(browser.problem == nil)
        try await wait { browser.page.title == "ready" }
        func run(_ script: String) async throws -> String? {
            try await browser.page.callJavaScript(script) as? String
        }
        #expect(try await run("return (await foo.ui.input({ message: 'Hi' })).text") == "Hi!")
        #expect(try await run("return JSON.stringify(await foo.invoke('echo', { a: [1] }))") == #"{"a":[1]}"#)
        #expect(try await run("return foo.invoke('fails').catch(({ code, message }) => code + message)") == "failedwhy")
        #expect(try await run("return foo.app.panel().catch(({ code }) => code)") == "notAllowed")
        // The page can give up.
        #expect(try await run("""
        const abort = new AbortController()
        setTimeout(() => abort.abort(), 200)
        return foo.invoke('wait', {}, { signal: abort.signal }).catch(({ name }) => name)
        """) == "AbortError")
        try await wait { bench.support.text("PluginLogs/a.log").contains("cancelled") }

        // The events arrive before the answer is complete.
        let events = try await run("""
        let text = ''
        for await (const { part } of foo.ai.stream({ context: { messages: [] } })) {
            text += part
            if (part === 2) break
        }
        return text
        """)
        #expect(events == "12")
        try await wait { ended.value }
        await browser.open(nil)
        #expect(browser.page.url?.scheme == "about")
        await store.stop()
    }
}

struct PluginMenuBarTests {
    private let bench: PluginBench
    private let store: PluginStore
    private let module: PluginsModule
    private let service: PluginService

    init() throws {
        bench = try PluginBench()
        try bench.write("a", name: "A", offers: [
            ("tray.add", ["id": "mini", "symbol": "timer", "title": "5:00", "view": ["file": "index.html"]]),
            ("tray.add", ["id": "plain"]),
        ])
        try bench.support.write("<title>ready</title>", to: "Plugins/a/index.html")
        store = try bench.store(bun: .installed(in: bench.support.url))
        module = PluginsModule(store: store)
        service = try store.enable("a")
    }

    private func icon(_ id: String = "mini", of plugin: String = "a") -> PluginIcon? {
        module.host.menuBar[plugin, id]
    }

    private func set(_ changes: [String: JSONValue], view: [String: JSONValue] = [:]) async throws {
        let view = ["file": JSONValue.string("index.html")].merging(view) { $1 }
        try await service.tell("tray.add", ["id": .string("mini"), "view": .object(view)].merging(changes) { $1 })
    }

    @Test func `loads the page before the panel opens, and keeps it`() async throws {
        try await wait { icon()?.view?.page.browser.page.title == "ready" }
        let icon = try #require(icon()), view = try #require(icon.view)
        #expect(icon.current == ("5:00", "timer") && self.icon("plain")?.view == nil)
        _ = try await view.page.browser.page.callJavaScript("window.state = 1")

        // Another title is no reason to lose what the user has done.
        try await set(["title": .string("1"), "symbol": .string("number")], view: ["width": .integer(200)])
        #expect(self.icon() === icon && icon.view === view && icon.current == ("1", "number"))
        // Neither is a crash of the program.
        try kill(#require(bench.starts("a").first), SIGKILL)
        try await wait { bench.starts("a").count == 2 && service.isReady }
        #expect(self.icon() === icon && icon.view === view && icon.current == ("5:00", "timer"))
        #expect(try await view.page.browser.page.callJavaScript("return window.state") as? Int == 1)

        try await set(["symbol": .string("no such symbol")])
        #expect(icon.current == ("", "puzzlepiece.extension"))
        try await service.tell("tray.remove", ["id": .string("mini")])
        #expect(self.icon() == nil && self.icon("plain") != nil)
        try await wait { view.page.browser.source == nil }
        try store.disable("a")
        #expect(self.icon("plain") == nil)
        await module.stop()
    }

    @Test func `shows the menu of the program`() async throws {
        try await wait { icon("plain") != nil && service.isReady }
        #expect(await icon("plain")?.menu().items.count == 1)
        #expect(await icon()?.menu().items.count == 6)
        try bench.support.write(["items": [
            ["kind": "header", "label": "Count"], ["kind": "separator"],
            ["kind": "item", "label": "Reset", "detail": "To 0", "checked": true, "click": 0],
            ["kind": "item", "label": "More", "submenu": [["kind": "item", "label": "Ten", "click": 1]]],
            ["kind": "item", "label": "Text"],
        ]], to: "Plugins/a/tray.menu.json")
        try bench.support.write("null", to: "Plugins/a/menu.click.json")
        try await service.tell("tray.add", ["id": .string("plain"), "hasMenu": .boolean(true)])
        let menu = try #require(await icon("plain")?.menu())
        #expect(menu.items.map(\.title).dropLast() == ["Count", "", "Reset", "More", "Text", ""])
        #expect(menu.items[2].state == .on && menu.items[2].subtitle == "To 0" && !menu.items[4].isEnabled)
        let ten = try #require(menu.items[3].submenu)
        ten.performActionForItem(at: 0)
        try await wait { bench.support.text("PluginLogs/a.log").contains("menu.click 1") }

        // A program that does not answer must not take the settings away.
        try await service.tell("tray.add", ["id": .string("wait"), "hasMenu": .boolean(true)])
        try FileManager.default.removeItem(at: bench.support.url.appending(path: "Plugins/a/tray.menu.json"))
        #expect(await icon("wait")?.menu().items.count == 1)
        await module.stop()
    }

    @Test func `moves the page between the panel and A window`() async throws {
        // The choice of the user is kept in the settings of the tests.
        defer { UserDefaults.standard.removeObject(forKey: "plugin.a/tray/mini.form") }
        try await wait { icon()?.view?.page.browser.page.title == "ready" }
        let view = try #require(icon()?.view), page = view.page.browser.page
        _ = try await page.callJavaScript("window.state = 1")
        let panel = view.host
        #expect(!view.isDetached && !(panel is PluginFloatingWindow))

        // The plugin decides first.
        try await set([:], view: ["detached": .boolean(true)])
        #expect(icon()?.view === view && view.isDetached && view.host is PluginFloatingWindow)
        #expect(view.host.styleMask.contains(.resizable) && view.page.window === view.host)
        #expect(!panel.isVisible && view.host.contentView?.bounds.height == 480 + PluginTitleBar.height)
        try await service.tell("tray.show", ["id": .string("mini")])
        #expect(view.host.isVisible)
        view.host.performClose(nil)
        #expect(!view.host.isVisible)

        // Then the user does, whatever the plugin says.
        view.isDetached = false
        #expect(view.host === panel && view.page.window === panel)
        for isDetached in [false, true] {
            try await set([:], view: ["detached": .boolean(isDetached)])
        }
        #expect(!view.isDetached && view.host === panel)
        // It is still the same page.
        #expect(try await page.callJavaScript("return window.state") as? Int == 1)
        await module.stop()
    }

    @Test func `loads the page again after A crash`() async throws {
        try await wait { icon()?.view?.page.browser.page.title == "ready" }
        let view = try #require(icon()?.view), browser = view.page.browser
        func webView(in view: NSView?) -> WKWebView? {
            (view as? WKWebView) ?? view?.subviews.lazy.compactMap { webView(in: $0) }.first
        }
        let page = try #require(webView(in: view.host.contentView))
        func crash() throws -> Int32 {
            let pid = try #require(page.value(forKey: "_webProcessIdentifier") as? Int32)
            try #require(pid > 0)
            kill(pid, SIGKILL)
            return pid
        }
        let first = try crash()
        try await wait {
            let pid = page.value(forKey: "_webProcessIdentifier") as? Int32 ?? 0
            return pid > 0 && pid != first && browser.page.title == "ready" && !browser.page.isLoading
        }
        #expect(browser.problem == nil)
        // It does not try again and again.
        _ = try crash()
        try await wait { browser.problem != nil }
        await module.stop()
    }

    /// With Bun and the SDK, like the plugins of the user.
    @Test func `runs the example`() async throws {
        let plugin = try store.install(PluginBench.examples.appending(path: "timer"))
        #expect(plugin.problem == nil)
        try store.enable("timer")
        try await wait { icon("main", of: "timer")?.view?.page.browser.page.title == "倒计时" }
        let icon = try #require(icon("main", of: "timer")), page = try #require(icon.view).page.browser.page
        // Only a running timer shows its time.
        #expect(icon.current == ("", "timer"))
        _ = try await page.callJavaScript("document.getElementById('toggle').click()")
        try await wait { ["25:00", "24:59"].contains(icon.current.title) }
        _ = try await page.callJavaScript("document.getElementById('toggle').click()")
        try await wait { icon.current.title.isEmpty }
        // From the menu, through the program, to the page that nobody sees.
        let menu = await icon.menu()
        try menu.performActionForItem(at: #require(menu.items.firstIndex { $0.title == "15 分钟" }))
        try await wait { ["15:00", "14:59"].contains(icon.current.title) }
        // The next test begins with nothing.
        _ = try await page.callJavaScript("localStorage.clear()")
        await module.stop()
    }
}

struct PluginViewOptionsTests {
    @Test func `are kept for each plugin`() throws {
        let name = "foo-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = SettingsStore(defaults: defaults)
        func window(_ id: String) -> (PluginViewOptions, NSWindow) {
            let options = PluginViewOptions(PluginViewID("a", .window, id), settings: settings)
            let window = NSWindow()
            options.window = window
            return (options, window)
        }

        let (options, first) = window("a")
        #expect(first.level == .normal && first.appearance == nil)
        options.isPinned = true
        options.switchAppearance(isDark: false, isAppDark: false)
        #expect(first.level == .floating && first.appearance?.name == .darkAqua)

        let (again, second) = window("a")
        #expect(second.level == .floating && second.appearance?.name == .darkAqua)
        again.isPinned = false
        again.switchAppearance(isDark: true, isAppDark: false)
        #expect(second.level == .normal && second.appearance == nil)

        #expect(window("b").1.level == .normal)
        // A page has no influence on what `foo config` offers.
        #expect(settings.registeredNames.isEmpty)
    }

    @Test(arguments: [
        (true, true, Appearance.system), (false, false, .system), (true, false, .dark), (false, true, .light),
    ])
    func `follow the app when both look the same`(isDark: Bool, isAppDark: Bool, expected: Appearance) {
        #expect(PluginViewOptions.appearance(isDark: isDark, isAppDark: isAppDark) == expected)
    }
}

struct PluginBrowserTests {
    private let endpoint = PluginEndpoint(port: 20001, secret: "s3cret")
    private var source: PluginSource {
        .server(endpoint, path: "/")
    }

    @Test(arguments: [
        ("http://localhost:20001/a", PluginNavigation.allow, PluginNavigation.openHere),
        ("about:blank", .allow, .block),
        ("https://example.com/", .openOutside, .openOutside),
        ("http://localhost:20002/", .openOutside, .openOutside),
        ("mailto:a@example.com", .openOutside, .openOutside),
        ("file:///etc/passwd", .block, .block),
        ("shortcuts://run-shortcut?name=a", .block, .block),
    ])
    func `keeps the window for the plugin`(url: String, same: PluginNavigation, new: PluginNavigation) throws {
        let url = try #require(URL(string: url))
        #expect(PluginNavigation.decide(url, from: source, isNewWindow: false) == same)
        #expect(PluginNavigation.decide(url, from: source, isNewWindow: true) == new)
    }

    @Test func `follows links between the files of A plugin`() throws {
        let source = PluginSource.files(PluginFiles(
            root: URL(filePath: "/a"), page: "a.html", plugin: "a", name: "A", permissions: [],
        ))
        func decide(_ url: String) throws -> PluginNavigation {
            try PluginNavigation.decide(#require(URL(string: url)), from: source, isNewWindow: false)
        }
        #expect(try decide("foo-plugin://a/b.html") == .allow)
        #expect(try decide("foo-plugin://b/b.html") == .block)
        #expect(try decide("https://a/") == .openOutside)
    }

    @Test func `sends the secret only to the plugin`() throws {
        let cookie = try #require(PluginBrowser.cookie(for: endpoint))
        #expect(cookie.name == "foo_secret" && cookie.value == "s3cret")
        #expect(cookie.domain == "localhost" && cookie.isHTTPOnly && cookie.sameSitePolicy == .sameSiteStrict)
    }

    /// Another value would lose the data of every page.
    @Test func `finds the data of A plugin again`() {
        #expect(PluginBrowser.storeID(of: "counter") == PluginBrowser.storeID(of: "counter"))
        #expect(PluginBrowser.storeID(of: "counter") != PluginBrowser.storeID(of: "counter2"))
        #expect(PluginBrowser.storeID(of: "counter").uuidString == "90305063-7570-DB1A-55BF-A7E81835DBFA")
    }
}
