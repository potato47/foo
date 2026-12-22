import Foundation
import Security

/// Accepts only peers signed by the same team as the running process.
public struct PeerVerifier: Sendable {
    private let teamID: String?

    public init() {
        teamID = Self.ownTeamID()
    }

    public func accepts(_ descriptor: Int32) -> Bool {
        // Without a team there is nothing to compare with. The socket is still
        // limited to the current user by the permissions of its directory.
        guard let teamID else { return true }
        guard let token = Self.auditToken(of: descriptor) else { return false }

        let attributes = [kSecGuestAttributeAudit: token] as CFDictionary
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess,
              let code else { return false }

        var requirement: SecRequirement?
        let text = "anchor apple generic and certificate leaf[subject.OU] = \"\(teamID)\"" as CFString
        guard SecRequirementCreateWithString(text, [], &requirement) == errSecSuccess,
              let requirement else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    private static func auditToken(of descriptor: Int32) -> Data? {
        var token = audit_token_t()
        var length = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(descriptor, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) == 0 else { return nil }
        return withUnsafeBytes(of: token) { Data($0) }
    }

    private static func ownTeamID() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var information: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticCode, flags, &information) == errSecSuccess else { return nil }
        return (information as? [CFString: Any])?[kSecCodeInfoTeamIdentifier] as? String
    }
}
