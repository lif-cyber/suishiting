import Foundation
import CryptoKit
import CommonCrypto

// MARK: - 哈希 / 编码
//
// 有些源的取址要算签名：酷狗是 md5(hash+"kgcloudv2")，B 站是 hmac-sha256。
// 这些能在本地算完再塞进 URL，不需要 JS，也不需要账号。
// 只做「输入字符串 -> 输出字符串」的纯函数，不碰文件、不碰钥匙串。

enum Digest {
    static func md5(_ s: String) -> String {
        Insecure.MD5.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func sha1(_ s: String) -> String {
        Insecure.SHA1.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func sha256(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func hmac(_ s: String, key: String, algo: String) -> String {
        let k = SymmetricKey(data: Data(key.utf8))
        if algo.contains("sha1") {
            return HMAC<Insecure.SHA1>.authenticationCode(for: Data(s.utf8), using: k)
                .map { String(format: "%02x", $0) }.joined()
        }
        return HMAC<SHA256>.authenticationCode(for: Data(s.utf8), using: k)
            .map { String(format: "%02x", $0) }.joined()
    }

    /// algo: md5 / sha1 / sha256 / hmac-sha1 / hmac-sha256
    static func run(_ algo: String, input: String, key: String) -> String {
        switch algo.lowercased() {
        case "md5": return md5(input)
        case "sha1": return sha1(input)
        case "sha256": return sha256(input)
        case "hmac-sha1": return hmac(input, key: key, algo: "sha1")
        case "hmac-sha256", "hmac": return hmac(input, key: key, algo: "sha256")
        case "base64": return Data(input.utf8).base64EncodedString()
        case "url": return HTTP.escape(input)
        default: return input
        }
    }

    // MARK: AES
    //
    // 只管「常量 key 解密」这种最常见的情形（很多站把地址 AES 一段再 base64）。
    // 用 CommonCrypto 的 ECB/CBC + PKCS7 补位，够覆盖绝大多数实现。

    static func aesDecrypt(_ cipher: String, key: String, iv: String, mode: String, encoding: String) -> String? {
        let raw: Data?
        if encoding.lowercased() == "base64" {
            raw = Data(base64Encoded: cipher)
        } else if encoding.lowercased() == "hex" {
            raw = hexToData(cipher)
        } else {
            raw = cipher.data(using: .utf8)
        }
        guard let data = raw, !data.isEmpty else { return nil }

        let keyData = Data(key.utf8)
        guard keyData.count == 16 || keyData.count == 24 || keyData.count == 32 else { return nil }

        let ecb = mode.lowercased().contains("ecb")
        var ivData = Data(iv.utf8)
        if !ecb {
            if ivData.count != 16 { ivData = Data(repeating: 0, count: 16) }
            while ivData.count < 16 { ivData.append(0) }
        }

        let outLen = data.count + kCCBlockSizeAES128
        var out = Data(count: outLen)
        var moved = 0

        let status: CCCryptorStatus = out.withUnsafeMutableBytes { outBuf in
            data.withUnsafeBytes { inBuf in
                keyData.withUnsafeBytes { keyBuf in
                    if ecb {
                        return CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES),
                                       CCOptions(kCCOptionPKCS7Padding | kCCOptionECBMode),
                                       keyBuf.baseAddress, keyData.count,
                                       nil,
                                       inBuf.baseAddress, data.count,
                                       outBuf.baseAddress, outLen, &moved)
                    }
                    return ivData.withUnsafeBytes { ivBuf in
                        CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES),
                                CCOptions(kCCOptionPKCS7Padding),
                                keyBuf.baseAddress, keyData.count,
                                ivBuf.baseAddress,
                                inBuf.baseAddress, data.count,
                                outBuf.baseAddress, outLen, &moved)
                    }
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return String(data: out.prefix(moved), encoding: .utf8)
    }

    static func hexToData(_ s: String) -> Data? {
        var d = Data()
        var i = s.startIndex
        while i < s.endIndex {
            let next = s.index(i, offsetBy: 2, limitedBy: s.endIndex) ?? s.endIndex
            guard let b = UInt8(s[i..<next], radix: 16) else { return nil }
            d.append(b)
            i = next
        }
        return d
    }
}
