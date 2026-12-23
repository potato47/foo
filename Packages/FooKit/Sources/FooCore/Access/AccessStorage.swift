import FooProtocol
import Foundation
import Security

/// Where the policy is kept.
public protocol AccessStorage {
    /// Nil when nothing has been saved yet.
    func load() throws -> Data?
    func save(_ data: Data) throws
}

/// Keeps the policy in the login keychain.
///
/// Any program of the user can write to a file or to the user defaults. An item
/// in the keychain belongs to the app that created it: others cannot read it,
/// and after they have changed or replaced it, Foo cannot read it either.
public struct KeychainAccessStorage: AccessStorage {
    private let item: [CFString: Any]

    public init(identity: AppIdentity = .current) {
        item = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "\(identity.bundleID).access",
            kSecAttrAccount: "command-line",
        ]
    }

    public func load() throws -> Data? {
        try withoutPrompts {
            var result: CFTypeRef?
            let status = SecItemCopyMatching(item.merging([kSecReturnData: true]) { $1 } as CFDictionary, &result)
            if status == errSecItemNotFound { return nil }
            try check(status)
            return result as? Data
        }
    }

    public func save(_ data: Data) throws {
        try withoutPrompts {
            // Replaces an item that Foo cannot read, because whoever made it
            // may still have access to it.
            if case .some(.some) = try? load() {
                try check(SecItemUpdate(item as CFDictionary, [kSecValueData: data] as CFDictionary))
                return
            }
            let status = SecItemDelete(item as CFDictionary)
            if status != errSecItemNotFound { try check(status) }
            let attributes: [CFString: Any] = [kSecValueData: data, kSecAttrLabel: "Foo Command Line Access"]
            try check(SecItemAdd(item.merging(attributes) { $1 } as CFDictionary, nil))
        }
    }

    private func check(_ status: OSStatus) throws {
        guard status != errSecSuccess else { return }
        throw FooError.failed(SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus \(status)")
    }

    /// macOS would ask the user whether Foo may read an item that someone else
    /// has changed. Saying yes would accept a forged policy.
    @diagnose(DeprecatedDeclaration, as: ignored, reason: "There is no other way for items outside of iCloud.")
    private func withoutPrompts<Result>(_ body: () throws -> Result) rethrows -> Result {
        var wasAllowed = DarwinBoolean(true)
        SecKeychainGetUserInteractionAllowed(&wasAllowed)
        SecKeychainSetUserInteractionAllowed(false)
        defer { SecKeychainSetUserInteractionAllowed(wasAllowed.boolValue) }
        return try body()
    }
}
