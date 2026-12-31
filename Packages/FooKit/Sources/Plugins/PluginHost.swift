import FooCore
import FooProtocol
import Foundation

/// Answers what the programs of plugins ask for, apart from what they register.
///
/// Only commands of Foo need a permission, and `RemoteRouter` decides about them.
/// Everything else belongs to the plugin itself.
final class PluginHost {
    let windows: PluginWindows
    let menuBar: PluginMenuBar
    private let store: PluginStore

    init(store: PluginStore, openSettings: @escaping () -> Void) {
        self.store = store
        let menuBar = PluginMenuBar(store: store, openSettings: openSettings)
        self.menuBar = menuBar
        windows = PluginWindows(store: store) { menuBar[$0]?.frameBelow($1) }
    }

    private struct Target: Decodable {
        let id: String
        /// The icon that a window belongs to.
        let below: String?
    }

    private struct Change: Decodable {
        let title: String?
        let width: Double?
        let height: Double?
        let resizable: Bool?
    }

    private struct Message: Decodable {
        let event: String
        let data: JSONValue?
    }

    private struct Request: Decodable {
        let name: String
        let arguments: JSONValue?
    }

    func answer(
        _ plugin: ActivePlugin, _ method: String, _ line: Data, _ emit: @escaping SidecarConnection.Emit,
    ) async throws -> Data {
        func read<Value: Decodable>(_: Value.Type = Value.self) throws -> Value {
            try SidecarConnection.parameters(Value.self, in: line)
        }
        switch method {
        case "window.open": try windows.open(read(), of: plugin)
        case "window.show", "window.toggle", "window.hide", "window.close", "window.set":
            let target: Target = try read()
            // The user may have closed it at the same time.
            guard let window = windows[plugin.id, target.id] else { break }
            switch method {
            case "window.show": windows.show(window, below: target.below)
            case "window.toggle": windows.toggle(window, below: target.below)
            case "window.hide": window.hide()
            case "window.close": window.close()
            default:
                let change: Change = try read()
                if let title = change.title { window.page.title = title }
                window.frame.setPageSize(width: change.width, height: change.height)
                if let resizable = change.resizable { window.frame.allowsResizing = resizable }
            }
        case "tray.show": try menuBar[plugin.id, read(Target.self).id]?.view?.show()
        case "tray.hide": try menuBar[plugin.id, read(Target.self).id]?.view?.hide()
        case "send":
            let message: Message = try read()
            let data = try String(decoding: SidecarConnection.json(message.data ?? .null), as: UTF8.self)
            for page in windows.pages(of: plugin) + menuBar.pages(of: plugin) {
                page.browser.send(message.event, data)
            }
        case "request":
            let request: Request = try read(), manifest = plugin.manifest
            return try await store.api.respond(
                to: request.name, SidecarConnection.json(request.arguments ?? .object([:])),
                for: manifest.permissions, ofPlugin: manifest.id, name: manifest.name,
            ) { try await emit(String(decoding: $0, as: UTF8.self)) }
        default: throw FooError.invalid(tr("This version of Foo does not support “\(method)”."))
        }
        return PluginService.nothing
    }

    func follow(_ plugin: ActivePlugin, _ event: PluginService.Event) {
        switch event {
        case .began: windows.begin(plugin)
        case .ready:
            menuBar.update()
            windows.finish(plugin)
        case .offersChanged: menuBar.update()
        case .ended:
            menuBar.update()
            windows.update()
        }
    }
}
