import FooCore
import Foundation

extension PluginManifest {
    /// A web page of the plugin that Foo shows.
    struct View: Equatable, Identifiable {
        let id: String
        let title: String
        let symbol: String
        /// The address below that of the service.
        let path: String
        let size: CGSize

        /// The plugin has the same `title` and `symbol` unless the view has its own.
        init(_ file: File, title: String, symbol: String, hasService: Bool) throws {
            id = try PluginManifest.identifier(file.id, "views")
            self.title = try PluginManifest.text(file.title ?? title, "views.\(id).title")
            self.symbol = PluginManifest.symbol(file.symbol) ?? symbol
            guard hasService else {
                throw FooError.invalid(tr("“\("views.\(id).path")” needs a “service”."))
            }
            path = try PluginManifest.path(file.path)
            size = CGSize(
                width: min(max(file.width ?? 900, 240), 4000), height: min(max(file.height ?? 640, 160), 4000),
            )
        }

        struct File: Decodable {
            let id: String
            let title: String?
            let symbol: String?
            let path: String
            let width: Double?
            let height: Double?
        }
    }
}
