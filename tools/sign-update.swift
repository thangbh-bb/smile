// Ký một file cập nhật bằng khóa bí mật, in ra chữ ký base64.
import CryptoKit
import Foundation
let priv = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".thovacuoi/update_private_key")
let raw = Data(base64Encoded: try! String(contentsOf: priv, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))!
let key = try! Curve25519.Signing.PrivateKey(rawRepresentation: raw)
let data = try! Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
print(try! key.signature(for: data).base64EncodedString())
