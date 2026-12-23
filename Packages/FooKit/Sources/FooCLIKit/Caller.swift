import Darwin
import FooProtocol
import Foundation

/// The program that runs this tool.
///
/// The user sees its name to know where a question comes from. A program can
/// choose its own name, so nothing may depend on it.
enum Caller {
    static let info: CallerInfo = {
        var id = getppid()
        // Shells and similar programs only stand between the tool and its user.
        for _ in 0 ..< 16 where id > 1 {
            if let (executable, arguments) = commandLine(of: id),
               let name = name(executable: executable, arguments: arguments) {
                return CallerInfo(name: name, executable: executable, processID: id)
            }
            guard let parent = parent(of: id) else { break }
            id = parent
        }
        return CallerInfo(name: nil, executable: nil, processID: getppid())
    }()

    private static let shells: Set = ["sh", "bash", "zsh", "dash", "ksh", "fish", "csh", "tcsh"]
    private static let wrappers: Set = ["login", "env", "sudo", "xargs", "nohup", "time"]
    private static let interpreters = ["python", "node", "ruby", "perl", "osascript", "deno", "bun"]

    /// Nil when the program only runs another one, like a shell in a terminal.
    static func name(executable: String, arguments: [String]) -> String? {
        let path = arguments.first.flatMap { $0.isEmpty ? nil : $0 } ?? executable
        // A login shell has a hyphen before its name.
        let program = String((path as NSString).lastPathComponent.drop { $0 == "-" })
        let isShell = shells.contains(program)
        if isShell || interpreters.contains(where: program.lowercased().hasPrefix) {
            let options = arguments.dropFirst().prefix { $0.hasPrefix("-") }
            // `-e` means something else to a shell.
            let runsText = options.contains { option in
                !option.hasPrefix("--") && (option.contains("c") || !isShell && option.contains("e"))
            }
            if !runsText, let script = arguments.dropFirst(1 + options.count).first {
                return (script as NSString).lastPathComponent
            }
            return isShell ? nil : program
        }
        if wrappers.contains(program) { return nil }
        // The helpers of an app are inside its bundle.
        let parts = executable.split(separator: "/", omittingEmptySubsequences: false)
        if let index = parts.firstIndex(where: { $0.hasSuffix(".app") }) {
            let name = FileManager.default.displayName(atPath: parts[...index].joined(separator: "/"))
            return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
        }
        return program.isEmpty ? nil : program
    }

    private static func parent(of id: pid_t) -> pid_t? {
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_PID, id]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&query, UInt32(query.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }

    /// Nil for processes of other users.
    private static func commandLine(of id: pid_t) -> (executable: String, arguments: [String])? {
        var query = [CTL_KERN, KERN_PROCARGS2, id]
        var size = 0
        guard sysctl(&query, UInt32(query.count), nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&query, UInt32(query.count), &buffer, &size, nil, 0) == 0 else { return nil }
        return parse(buffer.prefix(size))
    }

    /// The number of arguments, the path of the executable, padding, and then
    /// the arguments, each with a zero at the end.
    static func parse(_ buffer: some Collection<UInt8>) -> (executable: String, arguments: [String])? {
        let countSize = MemoryLayout<Int32>.size
        guard buffer.count > countSize else { return nil }
        let count = buffer.prefix(countSize).reversed().reduce(0) { $0 << 8 | Int($1) }
        var rest = buffer.dropFirst(countSize)
        func next() -> String {
            let text = rest.prefix { $0 != 0 }
            rest = rest.dropFirst(text.count + 1)
            return String(decoding: text, as: UTF8.self)
        }
        let executable = next()
        rest = rest.drop { $0 == 0 }
        var arguments: [String] = []
        while arguments.count < count, !rest.isEmpty {
            arguments.append(next())
        }
        return (executable, arguments)
    }
}
