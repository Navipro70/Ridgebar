import CryptoKit
import Foundation

guard CommandLine.arguments.count == 2,
      let secret = ProcessInfo.processInfo.environment["RIDGEBAR_UPDATE_KEY"],
      let data = Data(base64Encoded: secret.trimmingCharacters(in: .whitespacesAndNewlines)) else {
    fatalError("Expected RIDGEBAR_UPDATE_KEY and path to archive")
}
let key = try Curve25519.Signing.PrivateKey(rawRepresentation: data)
let archive = URL(filePath: CommandLine.arguments[1])
let signature = try key.signature(for: Data(contentsOf: archive))
try signature.write(to: archive.appendingPathExtension("sig"))
