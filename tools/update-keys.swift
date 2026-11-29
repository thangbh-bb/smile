// Tạo cặp khóa Ed25519 để ký bản cập nhật (chỉ chạy một lần).
// Khóa bí mật: ~/.thovacuoi/update_private_key (GIỮ KÍN, sao lưu cẩn thận, không đưa vào mã nguồn)
// Khóa công khai: update/public_key.txt (được nhúng vào app để kiểm tra chữ ký)
import CryptoKit
import Foundation
let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".thovacuoi")
let priv = dir.appendingPathComponent("update_private_key")
if FileManager.default.fileExists(atPath: priv.path) {
    print("Đã có khóa tại \(priv.path), không tạo lại."); exit(0)
}
try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
let key = Curve25519.Signing.PrivateKey()
try! key.rawRepresentation.base64EncodedString().write(to: priv, atomically: true, encoding: .utf8)
try! FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: priv.path)
let pub = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "update/public_key.txt")
try! key.publicKey.rawRepresentation.base64EncodedString().write(to: pub, atomically: true, encoding: .utf8)
print("Đã tạo khóa. Bí mật: \(priv.path)  Công khai: \(pub.path)")
