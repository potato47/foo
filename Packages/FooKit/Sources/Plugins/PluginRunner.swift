import FooCore
import Foundation

/// Runs the script of a command once.
enum PluginRunner {
    /// Returns what the script prints. What it writes to standard error goes to
    /// the log of the plugin. Cancelling ends everything that it has started.
    static func run(
        _ script: String, for plugin: ActivePlugin, path: String, access: PluginAPI.Access?,
    ) async throws -> String {
        try plugin.storage.prepare()
        let process: SidecarProcess
        do {
            process = try SidecarProcess(.init(
                executable: "/bin/sh", arguments: ["-c", "exec >&4 3<&- 4>&-\n" + script],
                environment: PluginEnvironment.variables(
                    path: path, endpoint: nil, data: plugin.storage.data, access: access,
                ),
                folder: plugin.folder, output: plugin.storage.log, hasChannel: true,
            ))
        } catch {
            throw FooError.failed(PluginService.describe(error))
        }
        return try await withTaskCancellationHandler {
            // There is nothing to read, and some programs would wait for it.
            try? process.channel?.input.close()
            let output = if let channel = process.channel { await read(channel.output) } else { Data() }
            if output.count > PluginRequest.maximumLength { await process.stop() }
            let exit = await process.waitForExit()
            try Task.checkCancellation()
            guard output.count <= PluginRequest.maximumLength, let text = String(data: output, encoding: .utf8) else {
                throw FooError.failed(tr("The plugin did not answer with text, or with too much of it."))
            }
            guard exit == .status(0) else { throw FooError.failed(PluginService.describe(exit, isFinal: false)) }
            return text.hasSuffix("\n") ? String(text.dropLast()) : text
        } onCancel: {
            Task { await process.stop() }
        }
    }

    /// Ends early when there is more than anybody can use.
    private static func read(_ handle: FileHandle) async -> Data {
        let (parts, continuation) = AsyncStream.makeStream(of: Data.self)
        handle.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { continuation.finish() } else { continuation.yield(data) }
        }
        defer { handle.readabilityHandler = nil }
        var all = Data()
        for await part in parts {
            all += part
            if all.count > PluginRequest.maximumLength { break }
        }
        return all
    }
}

extension PluginStore {
    /// The script has the same surroundings as the service of the plugin.
    func run(_ script: String, for plugin: ActivePlugin) async throws -> String {
        let access = try await api.grant(plugin.manifest)
        defer { access.map { api.withdraw($0.token) } }
        return try await PluginRunner.run(script, for: plugin, path: shellPath(), access: access)
    }
}
