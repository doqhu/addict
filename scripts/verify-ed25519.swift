// Checks an EdDSA (Ed25519) signature of a file the way Sparkle checks an
// update archive: the raw bytes of the file against the base64 public key
// of the app's SUPublicEDKey and the base64 sparkle:edSignature.
//
//   swift scripts/verify-ed25519.swift PUBLIC-KEY FILE SIGNATURE
//
// Exits 0 only when the signature verifies.
import CryptoKit
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

let arguments = CommandLine.arguments
guard arguments.count == 4 else {
    FileHandle.standardError.write(Data("usage: verify-ed25519.swift PUBLIC-KEY FILE SIGNATURE\n".utf8))
    exit(2)
}
let path = arguments[2]
guard let keyData = Data(base64Encoded: arguments[1]), keyData.count == 32,
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData) else {
    fail("\(path): the public key is not the base64 of a 32-byte Ed25519 key")
}
guard let signature = Data(base64Encoded: arguments[3]), signature.count == 64 else {
    fail("\(path): the signature is not the base64 of a 64-byte Ed25519 signature")
}
guard let contents = FileManager.default.contents(atPath: path) else {
    fail("\(path): could not read the file")
}
guard key.isValidSignature(signature, for: contents) else {
    fail("\(path): the EdDSA signature does not verify with the public key")
}
print("\(path): EdDSA signature verified")
