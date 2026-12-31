import FooCore
import FooProtocol
import Foundation

extension PluginManifest {
    /// A program that runs in the background while the plugin is turned on.
    struct Service: Equatable {
        /// Something other programs can call with `foo plugin call`.
        struct Interface: Equatable {
            let name: String
            let path: String
            let description: String?
            let arguments: [PluginInfo.Argument]?
        }

        /// The program and its arguments.
        let command: [String]
        let interfaces: [Interface]

        init(_ file: File) throws {
            guard file.command.first?.isEmpty == false else {
                throw FooError.invalid(tr("“\("service.command")” is empty."))
            }
            // The arguments of a program end at the first null character.
            guard !file.command.contains(where: { $0.contains("\0") }) else {
                throw FooError.invalid(tr("“\("service.command")” has the wrong type."))
            }
            command = file.command
            interfaces = try (file.interfaces ?? []).map { interface in
                let name = try PluginManifest.identifier(interface.name, "service.interfaces")
                return try Interface(
                    name: name, path: PluginManifest.path(interface.path), description: interface.description,
                    arguments: interface.arguments.map { try Self.arguments($0, of: name) },
                )
            }
            try PluginManifest.refuseTwice(interfaces.map(\.name), in: "service.interfaces")
        }

        private static func arguments(
            _ arguments: [File.Argument],
            of interface: String,
        ) throws -> [PluginInfo.Argument] {
            try PluginManifest.refuseTwice(arguments.map(\.name), in: "\(interface).arguments")
            return try arguments.map { argument in
                guard argument.name.wholeMatch(of: /\S+/) != nil else {
                    throw FooError.invalid(tr("“\(argument.name)” is not a valid name for an argument."))
                }
                guard let type = PluginInfo.Argument.Kind(rawValue: argument.type) else {
                    throw FooError.invalid(tr(
                        "“\(argument.type)” is not a type. Use string, integer, number, boolean, array, object or any.",
                    ))
                }
                let place = "\(interface).\(argument.name)"
                guard argument.values?.isEmpty != true else {
                    throw FooError.invalid(tr("“\("\(place).values")” is empty."))
                }
                guard argument.values?.allSatisfy(type.includes) != false else {
                    throw FooError.invalid(tr("“\("\(place).values")” has the wrong type."))
                }
                guard argument.default.map(type.includes) != false else {
                    throw FooError.invalid(tr("“\("\(place).default")” has the wrong type."))
                }
                return PluginInfo.Argument(
                    name: argument.name, type: type, required: argument.required ?? false,
                    description: argument.description, values: argument.values, default: argument.default,
                )
            }
        }

        struct File: Decodable {
            struct Interface: Decodable {
                let name: String
                let path: String
                let description: String?
                let arguments: [Argument]?
            }

            struct Argument: Decodable {
                let name: String
                let type: String
                let required: Bool?
                let description: String?
                let values: [JSONValue]?
                let `default`: JSONValue?
            }

            let command: [String]
            let interfaces: [Interface]?
        }
    }
}

private extension PluginInfo.Argument.Kind {
    func includes(_ value: JSONValue) -> Bool {
        switch (self, value) {
        case (.string, .string), (.integer, .integer), (.number, .integer), (.number, .number),
             (.boolean, .boolean), (.array, .array), (.object, .object), (.any, _): true
        default: false
        }
    }
}
