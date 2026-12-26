import Foundation
import CryptoKit
let data=Data(FileHandle.standardInput.readDataToEndOfFile()); let seed=Data(base64Encoded:String(decoding:data,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines))!
let key=try Curve25519.Signing.PrivateKey(rawRepresentation:seed)
print(key.publicKey.rawRepresentation.base64EncodedString())
