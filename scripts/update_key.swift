// swift update_key.swift new                              prints a new private and public key
// swift update_key.swift check <public> <signature> <file>  fails if the signature does not fit
import CryptoKit
import Foundation

let arguments = CommandLine.arguments.dropFirst()
switch arguments.first {
case "new":
    let key = Curve25519.Signing.PrivateKey()
    print(key.rawRepresentation.base64EncodedString())
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "check" where arguments.count == 4:
    let values = Array(arguments)
    guard let keyData = Data(base64Encoded: values[1]), let signature = Data(base64Encoded: values[2]) else {
        fatalError("Key or signature is not base64")
    }
    let key = try Curve25519.Signing.PublicKey(rawRepresentation: keyData)
    let isValid = key.isValidSignature(signature, for: try Data(contentsOf: URL(fileURLWithPath: values[3])))
    print(isValid ? "Signature fits the key of the app" : "Signature does NOT fit the key of the app")
    exit(isValid ? 0 : 1)
default:
    fatalError("Usage: new | check <public> <signature> <file>")
}
