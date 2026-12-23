import FooCore
import Foundation

/// Passes a call from the command line tool on to the service of a plugin.
enum PluginRequest {
    /// An answer has to fit into one message to the command line tool.
    static let maximumLength = 4_000_000

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        // A proxy could not reach this Mac, or it would see the secret.
        configuration.connectionProxyDictionary = [:]
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        // Only the caller decides how long it waits.
        configuration.timeoutIntervalForRequest = 7 * 86400
        return URLSession(configuration: configuration, delegate: RedirectBlocker(), delegateQueue: nil)
    }()

    /// Sends `arguments`, which are JSON, and returns the text of the answer.
    static func send(
        _ arguments: Data, to path: String, at endpoint: PluginEndpoint, until deadline: ContinuousClock.Instant?,
    ) async throws -> String {
        guard let url = endpoint.url(path) else { throw FooError.invalid(path) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = arguments
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("\(PluginEndpoint.cookieName)=\(endpoint.secret)", forHTTPHeaderField: "Cookie")
        if let deadline {
            request.timeoutInterval = max(0.01, ContinuousClock.now.duration(to: deadline) / .seconds(1))
        }

        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw FooError.cancelled
            case .timedOut: throw FooError.failed(tr("The plugin did not answer in time."))
            default: throw FooError.failed(error.localizedDescription)
            }
        }
        guard data.count <= maximumLength, let text = String(data: data, encoding: .utf8) else {
            throw FooError.failed(tr("The plugin did not answer with text, or with too much of it."))
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if 200 ..< 300 ~= status { return text }
        let explanation = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = explanation.isEmpty ? tr("The plugin answered with status \(status).")
            : String(explanation.prefix(1000))
        throw 400 ..< 500 ~= status ? FooError.invalid(message) : FooError.failed(message)
    }
}

/// The secret in the request is only for the plugin itself.
private final nonisolated class RedirectBlocker: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse, newRequest _: URLRequest,
    ) async -> URLRequest? {
        nil
    }
}
