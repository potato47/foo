import Foundation

public extension URL {
    /// A path that another program has sent. Its working directory is not the one of Foo.
    @MainActor init(remotePath path: String) throws {
        guard path.hasPrefix("/") else { throw FooError.invalid(tr("“\(path)” is not an absolute path.")) }
        self.init(filePath: path)
    }
}
