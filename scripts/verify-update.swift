// Checks that installed copies accept an update. Sparkle only warns when it signs with the wrong key.
// Usage: swift scripts/verify-update.swift PUBLIC_KEY SIGNATURE FILE
import CryptoKit
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 4,
      let keyData = Data(base64Encoded: arguments[1]),
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
      let signature = Data(base64Encoded: arguments[2]),
      let file = FileManager.default.contents(atPath: arguments[3]),
      key.isValidSignature(signature, for: file) else {
    FileHandle.standardError.write(Data("error: the update is not signed with the key of the app\n".utf8))
    exit(1)
}
