import CryptoKit
import Foundation

// The signing key stays on the release machine. Only the public key is shipped.
let args = CommandLine.arguments
guard args.count == 3 else {
    fputs("Usage: swift scripts/sign_update.swift PRIVATE_KEY --generate|IMAGE.dmg\n", stderr)
    exit(2)
}
let keyURL = URL(fileURLWithPath: args[1])
if args[2] == "--generate" {
    umask(0o077)
    let key = Curve25519.Signing.PrivateKey()
    try key.rawRepresentation.write(to: keyURL, options: .withoutOverwriting)
    print(key.publicKey.rawRepresentation.base64EncodedString())
} else {
    let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(contentsOf: keyURL))
    let publicKey = try String(contentsOfFile: "scripts/update-public-key.txt", encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    guard key.publicKey.rawRepresentation.base64EncodedString() == publicKey else {
        fputs("The private key does not match the app update key.\n", stderr)
        exit(1)
    }
    let image = try Data(contentsOf: URL(fileURLWithPath: args[2]))
    let signature = try key.signature(for: image).base64EncodedString()
    print("<!-- contexts-ed25519:\(signature) -->")
}
