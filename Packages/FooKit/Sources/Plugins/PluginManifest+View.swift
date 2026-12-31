import FooCore
import FooProtocol
import Foundation

extension PluginManifest {
    /// A web page of the plugin that Foo shows.
    struct View: Equatable, Identifiable {
        enum Content: Equatable {
            /// The service answers at this address.
            case path(String)
            /// Foo reads it from the folder of the plugin.
            case file(String)
        }

        let id: String
        let title: String
        let symbol: String
        /// What the icon in the menu bar shows, unless the user has chosen. Nil without an icon.
        let menubar: PluginInfo.View.MenuBar?
        let content: Content
        let size: CGSize

        /// The plugin has the same `title` and `symbol` unless the view has its own.
        init(_ file: File, title: String, symbol: String, hasService: Bool) throws {
            id = try PluginManifest.identifier(file.id, "views")
            self.title = try PluginManifest.text(file.title ?? title, "views.\(id).title")
            self.symbol = PluginManifest.symbol(file.symbol) ?? symbol
            menubar = try file.menubar.map { [id] name in
                if let menubar = PluginInfo.View.MenuBar(rawValue: name) { return menubar }
                let known = PluginInfo.View.MenuBar.allCases.map(\.rawValue).joined(separator: ", ")
                throw FooError.invalid(tr("“\("views.\(id).menubar")” must be one of \(known)."))
            }
            switch (file.path, file.file) {
            case let (path?, nil):
                guard hasService else {
                    throw FooError.invalid(tr("“\("views.\(id).path")” needs a “service”."))
                }
                content = try .path(PluginManifest.path(path))
            case let (nil, name?):
                let parts = name.split(separator: "/", omittingEmptySubsequences: false)
                guard !parts.contains(where: { ["", ".", ".."].contains($0) }), !name.contains("\0") else {
                    throw FooError.invalid(tr("“\("views.\(id).file")” must be a path inside of the plugin."))
                }
                content = .file(name)
            default:
                throw FooError.invalid(tr("“\("views.\(id)")” needs either “\("path")” or “\("file")”."))
            }
            let standard = menubar == nil ? CGSize(width: 900, height: 640) : CGSize(width: 360, height: 480)
            size = CGSize(
                width: min(max(file.width ?? standard.width, 240), 4000),
                height: min(max(file.height ?? standard.height, 160), 4000),
            )
        }

        struct File: Decodable {
            let id: String
            let title: String?
            let symbol: String?
            let menubar: String?
            let path: String?
            let file: String?
            let width: Double?
            let height: Double?
        }
    }
}
