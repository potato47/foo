import FooCore
import Foundation

extension PluginManifest {
    /// Something that the user can start, for example from the search.
    struct Command: Equatable, Identifiable {
        enum Action: Equatable {
            /// A line for the shell. It needs no service.
            case run(String)
            /// Calls this interface of the service without arguments.
            case interface(Service.Interface)
        }

        /// What happens with the answer when the user has started the command.
        enum Output: String, CaseIterable {
            case none, toast, copy
        }

        /// The user has to be able to read it before agreeing.
        static let maximumLength = 500

        let id: String
        let title: String
        let description: String?
        let symbol: String
        let action: Action
        let output: Output

        init(_ file: File, symbol: String, service: Service?) throws {
            let id = try PluginManifest.identifier(file.id, "commands")
            self.id = id
            title = try PluginManifest.text(file.title, "commands.\(id).title")
            description = file.description
            self.symbol = PluginManifest.symbol(file.symbol) ?? symbol
            output = try file.output.map { name in
                guard let output = Output(rawValue: name) else {
                    let known = Output.allCases.map(\.rawValue).joined(separator: ", ")
                    throw FooError.invalid(tr("“\("commands.\(id).output")” must be one of \(known)."))
                }
                return output
            } ?? .none

            switch (file.run, file.interface) {
            case let (run?, nil):
                let run = try PluginManifest.text(run, "commands.\(id).run")
                guard run.count <= Self.maximumLength, !run.contains("\0") else {
                    throw FooError.invalid(tr(
                        "“\("commands.\(id).run")” is longer than \(Self.maximumLength) characters. Put it into a file.",
                    ))
                }
                action = .run(run)
            case let (nil, name?):
                guard let interface = service?.interfaces.first(where: { $0.name == name }) else {
                    throw FooError.invalid(tr("“\("commands.\(id).interface")” names no interface of the service."))
                }
                action = .interface(interface)
            default:
                throw FooError.invalid(tr("“\("commands.\(id)")” needs either “\("run")” or “\("interface")”."))
            }
        }

        struct File: Decodable {
            let id: String
            let title: String
            let description: String?
            let symbol: String?
            let run: String?
            let interface: String?
            let output: String?
        }
    }
}
