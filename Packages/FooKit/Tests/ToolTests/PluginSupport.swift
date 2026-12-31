@testable import Bun
import Darwin
@testable import FooCore
import FooProtocol
import Foundation
@testable import Plugins
import Testing

/// A folder that is deleted at the end of a test.
final class TemporaryFolder {
    let url = FileManager.default.temporaryDirectory.appending(path: "foo-plugins-\(UUID().uuidString)")

    init() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    func text(_ name: String) -> String {
        (try? String(contentsOf: url.appending(path: name), encoding: .utf8)) ?? ""
    }

    func write(_ text: String, to name: String) throws {
        let file = url.appending(path: name)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
        )
        try Data(text.utf8).write(to: file)
    }

    func write(_ json: Any, to name: String) throws {
        try write(String(decoding: JSONSerialization.data(withJSONObject: json), as: UTF8.self), to: name)
    }
}

/// Waits up to twenty seconds.
func wait(until condition: () -> Bool, _ location: SourceLocation = #_sourceLocation) async throws {
    for _ in 0 ..< 2000 where !condition() {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(condition(), sourceLocation: location)
}

func isAlive(_ pid: Int32) -> Bool {
    kill(pid, 0) == 0
}

extension PluginVersion: ExpressibleByStringLiteral {
    public init(stringLiteral text: String) {
        self.init(text)!
    }
}

/// Plugins in a folder of their own, with programs that a test controls.
final class PluginBench {
    /// Speaks the protocol of the channel without the SDK. It first asks for what
    /// is in `offers.json`. After that, `tell` makes it ask for more.
    static let program = #"""
    use strict; use IO::Handle; use JSON::PP;
    my $json = JSON::PP->new->canonical->allow_nonref->utf8;
    open(my $in, "<&=", 3) or die; open(my $out, ">&=", 4) or die;
    $out->autoflush(1); STDOUT->autoflush(1);
    my ($last, %asked) = (0);
    sub say_line { print $out $json->encode($_[0]), "\n" }
    sub ask { my ($method, $params, $for) = @_;
        say_line({ id => ++$last, method => $method, params => $params });
        $asked{$last} = $for if defined $for }
    print "start $$\n";
    if (open(my $file, "<", "offers.json")) { local $/; ask(@$_) for @{ $json->decode(<$file>) } }
    ask("ready", {});
    while (my $line = <$in>) {
        my $message = $json->decode($line);
        my ($id, $method, $params) = @$message{qw(id method params)};
        if (exists $message->{cancel}) { print "cancelled\n"; next }
        if (!defined $method) {
            if (exists $message->{event}) { print "event $message->{event}\n"; next }
            my $for = delete $asked{$id};
            $message->{id} = $for, say_line($message) if defined $for;
            next;
        }
        my $name = $params->{name} // $params->{id};
        # What it answers to these is in a file.
        if (open(my $file, "<", "$method.json")) { local $/;
            print "$method ", $params->{item} // "", "\n";
            say_line({ id => $id, result => $json->decode(<$file>) }); next }
        if ($name eq "tell") { ask(@{ $params->{arguments} }, $id) }
        elsif ($name eq "wait") { print "waiting\n" }
        elsif ($name eq "fails") { say_line({ id => $id, error => { code => "failed", message => "why" } }) }
        elsif ($method eq "command.run") { say_line({ id => $id, result => { text => "ran $name" } }) }
        else { say_line({ id => $id, result => $params->{arguments} }) }
    }
    """#

    /// `make test` builds it.
    static let sdk = URL(filePath: #filePath).appending(path: "../../../../../build/sdk").standardizedFileURL
    static let examples = URL(filePath: #filePath).appending(path: "../../../../../examples/plugins")
        .standardizedFileURL

    let support: TemporaryFolder
    let approvals = MemoryStorage()
    let origins = MemoryStorage()
    let access = AccessControl(storage: MemoryStorage())
    let audit: AuditLog
    let router: RemoteRouter
    let timing: PluginService.Timing

    init(retries: [Duration] = [.milliseconds(10), .milliseconds(10)]) throws {
        support = try TemporaryFolder()
        audit = AuditLog(folder: support.url.appending(path: "Audit"))
        router = RemoteRouter(access: access, audit: audit)
        timing = .init(
            ready: .seconds(20), poll: .milliseconds(10), grace: .seconds(2), retries: retries, stable: .seconds(60),
        )
    }

    func store(
        _ timing: PluginService.Timing? = nil, bun: BunRuntime? = nil, foo: PluginVersion = "0.6.0",
    ) -> PluginStore {
        PluginStore(
            support: support.url, timing: timing ?? self.timing, approvals: approvals, origins: origins,
            api: PluginAPI(router: router),
            bun: bun ?? .missing(in: support.url), sdk: Self.sdk, foo: foo,
        ) { "/usr/bin:/bin" }
    }

    func settings() throws -> SettingsStore {
        try SettingsStore(defaults: #require(UserDefaults(suiteName: support.url.lastPathComponent)))
    }

    /// Without a command, it is the program above.
    func write(
        _ folder: String, id: String? = nil, name: String = "Test", command: [String]? = nil,
        version: String = "1.0.0", permissions: [String] = [], requires: [String: String] = [:],
        offers: [(String, [String: Any])] = [],
    ) throws {
        try support.write([
            "id": id ?? folder, "name": name, "command": command ?? ["perl", "-e", Self.program],
            "version": version, "permissions": permissions, "requires": requires,
        ], to: "Plugins/\(folder)/plugin.json")
        try support.write(offers.map { [$0, $1] }, to: "Plugins/\(folder)/offers.json")
    }

    /// The processes that have run for a plugin.
    func starts(_ id: String) -> [Int32] {
        support.text("PluginLogs/\(id).log").split(separator: "\n").filter { $0.hasPrefix("start ") }
            .compactMap { Int32($0.dropFirst(6)) }
    }
}

extension PluginsModule {
    /// Without any source that needs the network.
    convenience init(store: PluginStore, openSettings: @escaping () -> Void = {}) {
        let sources = MarketSources(storage: MemoryStorage(), foo: store.foo, schemes: ["file"])
        try! sources.setEnabled(false, .official)
        self.init(store: store, sources: sources, openSettings: openSettings)
    }
}

extension PluginStore {
    var services: [String: PluginService] {
        active.mapValues(\.service)
    }

    /// Turns a plugin on like the user.
    @discardableResult func enable(_ id: String) throws -> PluginService {
        try setEnabled(true, #require(installed.first { $0.manifest?.id == id }))
        return try #require(services[id])
    }

    func disable(_ id: String) throws {
        try setEnabled(false, #require(installed.first { $0.manifest?.id == id }))
    }
}

extension PluginService {
    /// Lets the program of `PluginBench` ask Foo for something.
    @discardableResult func tell(_ method: String, _ parameters: [String: JSONValue] = [:]) async throws -> JSONValue {
        try await invoke("tell", .array([.string(method), .object(parameters)]))
    }
}
