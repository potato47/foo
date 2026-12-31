import AppKit
import CryptoKit
import FooCore
import FooUI
import Observation
import WebKit

/// The web page of a window or an icon.
@Observable
final class PluginBrowser {
    let page: WebPage
    /// Nil while the plugin does not run.
    private(set) var source: PluginSource?
    /// Why the page could not be loaded.
    private(set) var problem: String?

    @ObservationIgnored private let cookies: WKHTTPCookieStore
    @ObservationIgnored private let scripts: WKUserContentController
    @ObservationIgnored private let site: PluginSite
    @ObservationIgnored private let navigator = Navigator()
    @ObservationIgnored private let dialogs: Dialogs
    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored private var lastCrash: ContinuousClock.Instant?

    init(_ manifest: PluginManifest, store: PluginStore) {
        site = PluginSite(store: store)
        dialogs = Dialogs(title: manifest.name)
        var configuration = WebPage.Configuration()
        configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: Self.storeID(of: manifest.id))
        // The microphone would be used with the permission of Foo.
        configuration.deviceSensorAuthorization = .init(decision: .deny)
        if let scheme = URLScheme(PluginSite.scheme) {
            configuration.urlSchemeHandlers[scheme] = PluginSiteHandler(site: site)
        }
        scripts = configuration.userContentController
        cookies = configuration.websiteDataStore.httpCookieStore
        page = WebPage(configuration: configuration, navigationDecider: navigator, dialogPresenter: dialogs)
        page.isInspectable = true
        navigator.openHere = { [weak self] url in self?.page.load(url) }
        watch = Task { [weak self] in
            while let events = self?.page.navigations {
                do {
                    for try await _ in events {}
                    return
                } catch WebPage.NavigationError.webContentProcessTerminated {
                    // Does not wait, because the process may end again while the page loads.
                    Task { await self?.recover() }
                } catch {
                    // Whoever has loaded the page handles the others.
                }
            }
        }
    }

    deinit {
        watch?.cancel()
    }

    /// The process of the page has ended, and left an empty view behind. It may
    /// have used too much memory, so it does not try again and again.
    private func recover() async {
        let isFirst = lastCrash.map { $0.duration(to: .now) > .seconds(10) } ?? true
        lastCrash = .now
        if isFirst { await load() } else { problem = tr("It has ended unexpectedly.") }
    }

    /// Where questions of the page appear.
    var window: NSWindow? {
        get { dialogs.window }
        set { dialogs.window = newValue }
    }

    /// Runs before a question of the page appears.
    var willAsk: () -> Void {
        get { dialogs.willAsk }
        set { dialogs.willAsk = newValue }
    }

    /// Loads the page, unless it is there already.
    func open(_ source: PluginSource?) async {
        guard source != self.source else { return }
        self.source = source
        navigator.source = source
        scripts.removeAllUserScripts()
        if case let .files(files) = source { site.show(files) } else { site.show(nil) }
        site.script.map(scripts.addUserScript)
        await load()
    }

    private func load() async {
        problem = nil
        let address: URL?
        switch source {
        case let .server(endpoint, path):
            guard let cookie = Self.cookie(for: endpoint) else { return }
            await cookies.setCookie(cookie)
            address = endpoint.url(path)
        case let .files(files):
            address = files.url
        case nil:
            // What is left of the page must not go on.
            address = URL(string: "about:blank")
        }
        guard let address else { return }
        do {
            for try await event in page.load(address) where event == .finished {
                break
            }
        } catch WebPage.NavigationError.webContentProcessTerminated {
            // `recover` loads it again.
        } catch {
            guard !Task.isCancelled, !Self.isInterruption(error) else { return }
            problem = Self.describe(error)
        }
    }

    func reload() {
        if problem == nil { page.reload() } else { Task { await load() } }
    }

    /// Only a page from files, because a server that starts again loads its page anyway.
    func reloadFiles() {
        if case .files = source { reload() }
    }

    /// Hands something to the page. Its frames do not get it, because they may
    /// belong to other websites. This also wakes a page that nobody sees.
    func send(_ event: String, _ data: String) {
        guard case .files = source else { return }
        Task { [page] in
            _ = try? await page.callJavaScript(
                "dispatchEvent(new CustomEvent('foo:message', { detail: { name, data: JSON.parse(data) } }))",
                arguments: ["name": event, "data": data],
            )
        }
    }

    /// Plugins do not see the data of each other. The identifier has to stay the
    /// same, so it comes from the name.
    static func storeID(of id: String) -> UUID {
        let bytes = Array(SHA256.hash(data: Data("plugin:\(id)".utf8)))
        return NSUUID(uuidBytes: bytes) as UUID
    }

    static func cookie(for endpoint: PluginEndpoint) -> HTTPCookie? {
        HTTPCookie(properties: [
            .name: PluginEndpoint.cookieName, .value: endpoint.secret, .domain: "localhost", .path: "/",
            .sameSitePolicy: HTTPCookieStringPolicy.sameSiteStrict, HTTPCookiePropertyKey("HttpOnly"): "TRUE",
        ])
    }

    /// Another page was opened before this one was complete, or it went to the browser.
    private static func isInterruption(_ error: any Error) -> Bool {
        guard case let WebPage.NavigationError.failedProvisionalNavigation(cause) = error else { return false }
        let code = (cause as NSError).code
        return code == NSURLErrorCancelled || (cause as NSError).domain == "WebKitErrorDomain" && code == 102
    }

    private static func describe(_ error: any Error) -> String {
        if case let WebPage.NavigationError.failedProvisionalNavigation(cause) = error {
            return cause.localizedDescription
        }
        return error.localizedDescription
    }
}

/// Where a link leads.
enum PluginNavigation: Equatable {
    case allow
    /// It wants a new window, but a view has only one.
    case openHere
    /// The default browser or mail app opens it.
    case openOutside
    case block

    static func decide(_ url: URL, from source: PluginSource?, isNewWindow: Bool) -> PluginNavigation {
        if source?.contains(url) == true { return isNewWindow ? .openHere : .allow }
        switch url.scheme?.lowercased() {
        case "about": return isNewWindow ? .block : .allow
        // Never another scheme, because it could start any app.
        case "http", "https", "mailto": return .openOutside
        default: return .block
        }
    }
}

private final class Navigator: WebPage.NavigationDeciding {
    var source: PluginSource?
    var openHere: (URL) -> Void = { _ in }

    func decidePolicy(
        for action: WebPage.NavigationAction, preferences _: inout WebPage.NavigationPreferences,
    ) async -> WKNavigationActionPolicy {
        if action.shouldPerformDownload {
            refuseDownload()
            return .cancel
        }
        // A frame inside of the page.
        if let target = action.target, !target.isMainFrame { return .allow }
        guard let url = action.request.url else { return .cancel }
        switch PluginNavigation.decide(url, from: source, isNewWindow: action.target == nil) {
        case .allow: return .allow
        case .openHere: openHere(url)
        case .openOutside: NSWorkspace.shared.open(url)
        case .block: break
        }
        return .cancel
    }

    func decidePolicy(for response: WebPage.NavigationResponse) async -> WKNavigationResponsePolicy {
        if response.canShowMimeType { return .allow }
        refuseDownload()
        return .cancel
    }

    private func refuseDownload() {
        Toast.showError(tr("Plugins cannot download files in their window."))
    }
}

/// Shows what a page asks with `alert`, `confirm`, `prompt` and file fields.
private final class Dialogs: WebPage.DialogPresenting {
    weak var window: NSWindow?
    var willAsk: () -> Void = {}
    private let title: String

    init(title: String) {
        self.title = title
    }

    func handleJavaScriptAlert(message: String, initiatedBy _: WebPage.FrameInfo) async {
        _ = await run(alert(message, canCancel: false))
    }

    func handleJavaScriptConfirm(
        message: String, initiatedBy _: WebPage.FrameInfo,
    ) async -> WebPage.JavaScriptConfirmResult {
        await run(alert(message)) ? .ok : .cancel
    }

    func handleJavaScriptPrompt(
        message: String, defaultText: String?, initiatedBy _: WebPage.FrameInfo,
    ) async -> WebPage.JavaScriptPromptResult {
        let alert = alert(message)
        let field = NSTextField(string: defaultText ?? "")
        field.frame = CGRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        return await run(alert) ? .ok(field.stringValue) : .cancel
    }

    func handleFileInputPrompt(
        parameters: WKOpenPanelParameters, initiatedBy _: WebPage.FrameInfo,
    ) async -> WebPage.FileInputPromptResult {
        guard let window else { return .cancel }
        willAsk()
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        return await panel.beginSheetModal(for: window) == .OK ? .selected(panel.urls) : .cancel
    }

    private func alert(_ message: String, canCancel: Bool = true) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: tr("OK"))
        if canCancel { alert.addButton(withTitle: tr("Cancel")) }
        return alert
    }

    private func run(_ alert: NSAlert) async -> Bool {
        guard let window else { return false }
        willAsk()
        return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
    }
}
