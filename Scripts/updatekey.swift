import CryptoKit
import Foundation

// 更新包签名。私钥只放在发布者自己的电脑上，不进仓库，也不进 CI。
//   swift Scripts/updatekey.swift init          生成一对密钥，公钥写进 App/UpdateKey.swift
//   swift Scripts/updatekey.swift sign a.dmg …  给每个文件生成 a.dmg.sig
// 私钥默认在 ~/.captureanything-update-key，可用环境变量 CAPTURE_UPDATE_KEY 换位置。
func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}
let args = Array(CommandLine.arguments.dropFirst())
let secret = ProcessInfo.processInfo.environment["CAPTURE_UPDATE_KEY"]
    ?? NSHomeDirectory() + "/.captureanything-update-key"
let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("App/UpdateKey.swift")
let line = #"let updatePublicKey = "([^"]*)""#

func text() -> String { (try? String(contentsOf: source, encoding: .utf8)) ?? "" }
func embedded() -> String {
    guard let range = text().range(of: line, options: .regularExpression) else { fail("找不到 \(source.path) 里的公钥。") }
    return String(text()[range].dropFirst(#"let updatePublicKey = ""#.count).dropLast())
}

switch args.first {
case "init":
    // 换掉公钥后，已经发出去的版本就验不过新的更新包，所以不覆盖。
    guard !FileManager.default.fileExists(atPath: secret) else { fail("私钥已存在：\(secret)。没有改动。") }
    guard embedded().isEmpty else { fail("App/UpdateKey.swift 里已经有公钥。没有改动。") }
    let key = Curve25519.Signing.PrivateKey()
    guard FileManager.default.createFile(atPath: secret, contents: Data(key.rawRepresentation.base64EncodedString().utf8),
                                         attributes: [.posixPermissions: 0o600]) else { fail("写不了 \(secret)。") }
    let public64 = key.publicKey.rawRepresentation.base64EncodedString()
    let updated = text().replacingOccurrences(of: line, with: "let updatePublicKey = \"\(public64)\"", options: .regularExpression)
    do { try updated.write(to: source, atomically: true, encoding: .utf8) } catch { fail("\(error)") }
    print("私钥：\(secret)（请另外备份，丢了就无法再发自动更新）\n公钥已写进 App/UpdateKey.swift：\(public64)")
case "sign" where args.count > 1:
    guard let raw = try? String(contentsOfFile: secret, encoding: .utf8),
          let data = Data(base64Encoded: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: data) else {
        fail("读不到私钥 \(secret)。先运行 swift Scripts/updatekey.swift init。")
    }
    guard key.publicKey.rawRepresentation.base64EncodedString() == embedded() else {
        fail("私钥和 App/UpdateKey.swift 里的公钥不是一对，签了也验不过。")
    }
    for path in args.dropFirst() {
        do {
            let signature = try key.signature(for: try Data(contentsOf: URL(fileURLWithPath: path)))
            try Data((signature.base64EncodedString() + "\n").utf8).write(to: URL(fileURLWithPath: path + ".sig"))
            print("已签名 \(path).sig")
        } catch { fail("\(path)：\(error)") }
    }
default: fail("用法：swift Scripts/updatekey.swift init | sign <文件…>")
}
