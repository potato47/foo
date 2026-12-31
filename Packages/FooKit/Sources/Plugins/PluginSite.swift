import FooCore
import FooProtocol
import Foundation
import UniformTypeIdentifiers
import WebKit

/// The files of a plugin that Foo shows itself, without a server.
struct PluginFiles: Equatable {
    /// Only what is inside of this folder can be loaded.
    let root: URL
    /// The first page, in `root`.
    let page: String
    let plugin: String
    let name: String
    /// What the page may use of Foo.
    let permissions: Set<APIModule>

    var url: URL? {
        // Some pages look at their own address, and expect the usual one.
        URL(string: "\(PluginSite.scheme)://\(plugin)/")?.appending(path: page == "index.html" ? "" : page)
    }
}

/// Answers the requests of a page that comes from files.
///
/// It has an address of its own, `foo-plugin://<plugin>/`, so nothing listens on
/// a port. Below `/_foo` is what `sdk/src/page.ts` uses.
final class PluginSite {
    nonisolated static let scheme = "foo-plugin"
    /// The commands of Foo.
    nonisolated static let apiPath = "/_foo/v1"
    /// Runs a function of the program.
    nonisolated static let invokePath = "/_foo/invoke"

    struct Response: Equatable {
        let status: Int
        let type: String
        let body: Data
    }

    private let store: PluginStore
    private var files: PluginFiles?
    private var access: PluginAPI.PageAccess?

    init(store: PluginStore) {
        self.store = store
    }

    /// Nil when the plugin is turned off. Its page can then do nothing more.
    func show(_ files: PluginFiles?) {
        self.files = files
        access = files.map { store.api.pageAccess(for: $0.permissions, ofPlugin: $0.plugin, name: $0.name) }
    }

    /// Creates `window.foo`. Only the page itself must see the token, and not the
    /// frames in it, which may belong to other websites.
    var script: WKUserScript? {
        guard let files, let access, let sdk = PluginSDK.page(in: store.sdk) else { return nil }
        return WKUserScript(
            source: """
            (() => {
              const FOO_PAGE = { url: "\(Self.scheme)://\(files.plugin)", token: "\(access.token)" };
              \(sdk)
            })();
            """,
            injectionTime: .atDocumentStart, forMainFrameOnly: true,
        )
    }

    // MARK: Requests

    /// `emit` gets the parts of an answer that is not complete yet. Returns what
    /// is left of it, or the whole answer.
    func respond(to request: URLRequest, emit: @escaping @Sendable (Data) async throws -> Void) async -> Response {
        guard let files, let access, let url = request.url, url.host() == files.plugin else {
            return Self.problem(403, "Forbidden")
        }
        let path = url.path(percentEncoded: false), body = request.httpBody ?? Data()
        let method = request.httpMethod ?? "GET", token = request.value(forHTTPHeaderField: "Authorization")
        if path == Self.invokePath {
            let answer = await store.api.respond(method: method, authorization: token, body, with: access) { [store] in
                struct Call: Decodable {
                    let name: String
                    let arguments: JSONValue?
                }
                let call = try JSONDecoder().decode(Call.self, from: body)
                guard let service = store.active[files.plugin]?.service else { throw CancellationError() }
                return try await SidecarConnection.json(service.invoke(call.name, call.arguments ?? .object([:])))
            }
            return Response(status: answer.status, type: "application/json", body: answer.body)
        }
        if path.hasPrefix(Self.apiPath) {
            let answer = await store.api.respond(
                to: String(path.dropFirst(Self.apiPath.count)), method: method, authorization: token, body,
                with: access, emit: emit,
            )
            return Response(status: answer.status, type: "application/json", body: answer.body)
        }
        guard request.httpMethod == "GET" || request.httpMethod == "HEAD" else {
            return Self.problem(405, "Method Not Allowed")
        }
        guard let file = await Self.read(path, in: files.root) else {
            let name = path == "/" ? files.page : String(path.dropFirst())
            return Self.problem(404, tr("“\(name)” was not found in the folder of the page."))
        }
        return Response(status: 200, type: file.type, body: file.data)
    }

    private static func problem(_ status: Int, _ message: String) -> Response {
        Response(status: status, type: "text/plain; charset=utf-8", body: Data(message.utf8))
    }

    // MARK: Files

    @concurrent private nonisolated static func read(
        _ path: String,
        in root: URL,
    ) async -> (data: Data, type: String)? {
        guard let url = file(at: path, in: root), let data = try? Data(contentsOf: url) else { return nil }
        return (data, type(of: url))
    }

    /// Nil for everything outside of the folder, also behind a link.
    nonisolated static func file(at path: String, in root: URL) -> URL? {
        guard !path.contains("\0") else { return nil }
        let root = root.resolvingSymlinksInPath().path(percentEncoded: false)
        let folder = root.hasSuffix("/") ? root : root + "/"
        func resolve(_ path: String) -> (url: URL, isFolder: Bool)? {
            let url = URL(filePath: folder + path).standardizedFileURL.resolvingSymlinksInPath()
            let real = url.path(percentEncoded: false)
            var isFolder: ObjCBool = false
            guard (real + "/").hasPrefix(folder),
                  FileManager.default.fileExists(atPath: real, isDirectory: &isFolder) else { return nil }
            return (url, isFolder.boolValue)
        }
        guard let found = resolve(path) else { return nil }
        guard found.isFolder else { return found.url }
        guard let index = resolve(path + "/index.html"), !index.isFolder else { return nil }
        return index.url
    }

    private nonisolated static func type(of url: URL) -> String {
        let name = url.pathExtension.lowercased()
        // Modules run only with the right type.
        let type = switch name {
        case "js", "mjs": "text/javascript"
        case "wasm": "application/wasm"
        default: UTType(filenameExtension: name)?.preferredMIMEType ?? "application/octet-stream"
        }
        return type.hasPrefix("text/") || type == "application/json" ? "\(type); charset=utf-8" : type
    }
}

/// Passes on the requests of WebKit.
nonisolated struct PluginSiteHandler: URLSchemeHandler {
    let site: PluginSite

    func reply(for request: URLRequest) -> AsyncThrowingStream<URLSchemeTaskResult, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task { @MainActor in
                var hasBegun = false
                func begin(_ status: Int, _ headers: [String: String]) {
                    hasBegun = true
                    guard let url = request.url, let response = HTTPURLResponse(
                        url: url, statusCode: status, httpVersion: "HTTP/1.1",
                        // The author changes the files and loads the page again.
                        headerFields: headers.merging(["Cache-Control": "no-store"]) { $1 },
                    ) else { return }
                    continuation.yield(.response(response))
                }
                let response = await site.respond(to: request) { @MainActor line in
                    if !hasBegun { begin(200, ["Content-Type": "application/x-ndjson"]) }
                    if case .terminated = continuation
                        .yield(.data(line + Data("\n".utf8))) { throw CancellationError() }
                }
                if !hasBegun {
                    begin(response.status, [
                        "Content-Type": response.type, "Content-Length": String(response.body.count),
                    ])
                    continuation.yield(.data(response.body))
                } else if response.status != 200 {
                    continuation.yield(.data(response.body + Data("\n".utf8)))
                }
                continuation.finish()
            }
            // The page has gone, or it has cancelled its request.
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
