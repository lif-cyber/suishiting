import Foundation
import Security

/// adb 主机密钥：负责 AUTH 签名，以及生成 adbd 认识的 524 字节公钥结构
///
/// 公钥格式（adb 的 RSAPublicKey，全部小端）：
///   uint32 len(=64) | uint32 n0inv | uint32 n[64] | uint32 rr[64] | uint32 exponent
/// 整个结构 base64 编码后 + "\0" 作为 AUTH(3) 的负载。
final class ADBKey {

    static let shared = ADBKey()

    private let lock = NSLock()
    private var cachedPrivateKey: SecKey?
    private var cachedPayload: Data?

    private let keychainService = "com.doubao.adbhelper.key"
    private let keychainAccount = "adb_rsa_2048"

    // MARK: - 密钥

    func privateKey() throws -> SecKey {
        lock.lock()
        defer { lock.unlock() }

        if let key = cachedPrivateKey { return key }

        if let data = loadFromKeychain(),
           let key = SecKeyCreateWithData(data as CFData,
                                          [
                                            kSecAttrKeyType: kSecAttrKeyTypeRSA,
                                            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
                                            kSecAttrKeySizeInBits: 2048
                                          ] as CFDictionary,
                                          nil) {
            cachedPrivateKey = key
            return key
        }

        var error: Unmanaged<CFError>?
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits: 2048,
            kSecAttrIsPermanent: false
        ]
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            let message = (error?.takeRetainedValue()).map { String(describing: $0) } ?? "未知错误"
            throw ADBError.handshake("生成 RSA 密钥失败：\(message)")
        }

        if let cfExternal = SecKeyCopyExternalRepresentation(key, &error) {
            saveToKeychain(cfExternal as Data)
        }

        cachedPrivateKey = key
        return key
    }

    /// adbd 校验签名的方式：把 256 字节块解密后，最后 20 字节**直接和 token 逐字节比对**，
    /// 不是比较 SHA1(token)。块结构：
    ///   00 01 | FF × 218 | 00 | 30 21 30 09 06 05 2B 0E 03 02 1A 05 00 04 14 | token(20B)
    /// iOS 上没有"直接做一次裸 RSA 私钥运算"的稳定接口，用
    ///   .rsaSignatureDigestPKCS1v15Raw(DigestInfo || token)
    /// 正好等于上面这个块；旧版用的 .rsaSignatureMessagePKCS1v15SHA1 会多算一次 SHA1，车机必然判失败。
    func sign(token: Data, trace: ((String) -> Void)? = nil) throws -> Data {
        let key = try privateKey()
        guard token.count == 20 else { throw ADBError.authFailed }
        let digestInfo: [UInt8] = [0x30, 0x21, 0x30, 0x09, 0x06, 0x05,
                                   0x2B, 0x0E, 0x03, 0x02, 0x1A, 0x05, 0x00, 0x04, 0x14]
        var input = Data(digestInfo)
        input.append(token)

        var error: Unmanaged<CFError>?
        var signature = SecKeyCreateSignature(key, .rsaSignatureDigestPKCS1v15Raw, input as CFData, &error) as Data?
        if signature == nil {
            signature = SecKeyCreateSignature(key, .rsaSignatureRaw, Self.signatureBlock(token: token) as CFData, &error) as Data?
        }
        guard let sig = signature else { throw ADBError.authFailed }

        // 自检：用公钥做一次裸 RSA 运算还原块，核对块尾是否等于 token
        if let publicKey = SecKeyCopyPublicKey(key),
           let recovered = SecKeyCreateEncryptedData(publicKey, .rsaEncryptionRaw, sig as CFData, nil) as Data? {
            let tail = recovered.count >= 20 ? Data(recovered.suffix(20)) : Data()
            if tail == token {
                trace?("[key] 签名自检通过（块尾 = token，长度 \(sig.count)B）")
            } else {
                trace?("[key] 签名自检失败：块尾 \(Self.hex(tail.prefix(8)))… ≠ token \(Self.hex(token.prefix(8)))…")
            }
        } else {
            trace?("[key] 签名自检无法执行（公钥运算失败）")
        }
        return sig
    }

    /// 把要发出去的 524 字节结构**原样**还原成一张 RSA 公钥，再用它验证我们的签名。
    /// 这一条能证明"车上存下来的那把钥匙"和"我们签名用的私钥"是同一对：
    /// 如果它通过、车机还是不认，那就是车机根本没把授权写进 adb_keys，跟我们无关。
    func verifyBlobMatchesSignature(token: Data, signature: Data, trace: ((String) -> Void)?) {
        guard let payload = try? publicKeyPayload() else {
            trace?("[key] 公钥与签名一致性检查：拿不到公钥负载")
            return
        }
        guard let nul = payload.firstIndex(of: 0x00) else {
            trace?("[key] 公钥与签名一致性检查：负载格式异常")
            return
        }
        let base64Part = String(data: payload[payload.startIndex..<nul], encoding: .utf8) ?? ""
        guard let blob = Data(base64Encoded: base64Part), blob.count == 524 else {
            trace?("[key] 公钥与签名一致性检查：base64 解码失败")
            return
        }

        let nWords = Self.readLE32(blob, at: 8 + 0)  // 占位，下面整体解析
        _ = nWords
        var modulusBE = [UInt8]()
        for i in stride(from: 63, through: 0, by: -1) {
            let word = Self.readLE32(blob, at: 8 + i * 4)
            modulusBE.append(UInt8((word >> 24) & 0xFF))
            modulusBE.append(UInt8((word >> 16) & 0xFF))
            modulusBE.append(UInt8((word >> 8) & 0xFF))
            modulusBE.append(UInt8(word & 0xFF))
        }
        let exponent = Self.readLE32(blob, at: 8 + 512)

        guard let der = Self.pkcs1PublicKeyDER(modulusBE: modulusBE, exponent: exponent) else {
            trace?("[key] 公钥与签名一致性检查：重建 DER 失败")
            return
        }
        guard let rebuilt = SecKeyCreateWithData(der as CFData,
                                                 [kSecAttrKeyType: kSecAttrKeyTypeRSA,
                                                  kSecAttrKeyClass: kSecAttrKeyClassPublic,
                                                  kSecAttrKeySizeInBits: 2048] as CFDictionary,
                                                 nil) else {
            trace?("[key] 公钥与签名一致性检查：重建公钥失败")
            return
        }

        let digestInfo: [UInt8] = [0x30, 0x21, 0x30, 0x09, 0x06, 0x05,
                                   0x2B, 0x0E, 0x03, 0x02, 0x1A, 0x05, 0x00, 0x04, 0x14]
        var input = Data(digestInfo)
        input.append(token)
        let ok = SecKeyVerifySignature(rebuilt, .rsaSignatureDigestPKCS1v15Raw,
                                       input as CFData, signature as CFData, nil)
        trace?("[key] 公钥与签名一致性检查：\(ok ? "通过（车上那把钥匙就是我们这把）" : "失败（发出去的公钥和签名不是同一对）")")
    }

    static func readLE32(_ data: Data, at offset: Int) -> UInt32 {
        let b = [UInt8](data)
        guard offset + 4 <= b.count else { return 0 }
        return UInt32(b[offset]) | (UInt32(b[offset + 1]) << 8)
            | (UInt32(b[offset + 2]) << 16) | (UInt32(b[offset + 3]) << 24)
    }

    /// PKCS#1 RSAPublicKey = SEQUENCE { INTEGER n, INTEGER e }
    static func pkcs1PublicKeyDER(modulusBE: [UInt8], exponent: UInt32) -> Data? {
        func derLength(_ n: Int) -> [UInt8] {
            if n < 0x80 { return [UInt8(n)] }
            if n <= 0xFF { return [0x81, UInt8(n)] }
            return [0x82, UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF)]
        }
        var m = modulusBE
        while m.count > 1 && m.first == 0x00 { m.removeFirst() }
        if !m.isEmpty && (m[0] & 0x80) != 0 { m.insert(0x00, at: 0) }
        var eBytes = [UInt8]()
        var e = exponent
        while e > 0 { eBytes.insert(UInt8(e & 0xFF), at: 0); e >>= 8 }
        if eBytes.isEmpty { eBytes = [0x01] }
        if (eBytes[0] & 0x80) != 0 { eBytes.insert(0x00, at: 0) }

        var body = Data([0x02])
        body.append(contentsOf: derLength(m.count))
        body.append(contentsOf: m)
        body.append(0x02)
        body.append(contentsOf: derLength(eBytes.count))
        body.append(contentsOf: eBytes)

        var out = Data([0x30])
        out.append(contentsOf: derLength(body.count))
        out.append(body)
        return out
    }

    static func hex<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// 00 01 | FF * 218 | 00 | DigestInfo(15) | token(20) = 256 字节
    static func signatureBlock(token: Data) -> Data {
        var block = Data([0x00, 0x01])
        block.append(contentsOf: [UInt8](repeating: 0xFF, count: 218))
        block.append(0x00)
        block.append(contentsOf: [0x30, 0x21, 0x30, 0x09, 0x06, 0x05,
                                  0x2B, 0x0E, 0x03, 0x02, 0x1A, 0x05, 0x00,
                                  0x04, 0x14])
        block.append(token)
        return block
    }

    /// AUTH(3) 需要的负载：base64(524 字节结构) + "\0"
    func publicKeyPayload() throws -> Data {
        lock.lock()
        if let cached = cachedPayload {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let key = try privateKey()
        guard let publicKey = SecKeyCopyPublicKey(key) else {
            throw ADBError.authFailed
        }
        var error: Unmanaged<CFError>?
        guard let cfDER = SecKeyCopyExternalRepresentation(publicKey, &error) else {
            throw ADBError.authFailed
        }
        let der = cfDER as Data

        let (modulus, exponent) = try Self.parsePKCS1PublicKey(der)
        let blob = Self.makeAdbPublicKeyBlob(modulus: modulus, exponent: exponent)
        let encoded = blob.base64EncodedString() + " unknown@unknown" + "\u{0}"
        let payload = Data(encoded.utf8)

        lock.lock()
        cachedPayload = payload
        lock.unlock()
        return payload
    }

    /// 丢掉本机密钥（Keychain + 内存缓存），下次连接重新生成、重新弹授权
    func reset() {
        lock.lock()
        cachedPrivateKey = nil
        cachedPayload = nil
        lock.unlock()
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: keychainService,
            kSecAttrAccount: keychainAccount
        ]
        SecItemDelete(query as CFDictionary)
    }

    // MARK: - Keychain

    private func loadFromKeychain() -> Data? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: keychainService,
            kSecAttrAccount: keychainAccount,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess else { return nil }
        return item as? Data
    }

    private func saveToKeychain(_ data: Data) {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: keychainService,
            kSecAttrAccount: keychainAccount
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData] = data
        add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    // MARK: - DER 解析

    /// 从 PKCS#1 RSAPublicKey DER 里取出模数与指数
    static func parsePKCS1PublicKey(_ der: Data) throws -> (modulus: [UInt8], exponent: UInt32) {
        let bytes = [UInt8](der)
        var i = 0

        func readLength() throws -> Int {
            guard i < bytes.count else { throw ADBError.handshake("公钥解析失败") }
            var length = Int(bytes[i])
            i += 1
            if length & 0x80 != 0 {
                let count = length & 0x7F
                length = 0
                for _ in 0..<count {
                    guard i < bytes.count else { throw ADBError.handshake("公钥解析失败") }
                    length = (length << 8) | Int(bytes[i])
                    i += 1
                }
            }
            return length
        }

        guard bytes.count > 4, bytes[0] == 0x30 else { throw ADBError.handshake("公钥格式不是 PKCS#1") }
        i = 1
        _ = try readLength()

        guard i < bytes.count, bytes[i] == 0x02 else { throw ADBError.handshake("公钥缺少模数") }
        i += 1
        let modulusLength = try readLength()
        guard i + modulusLength <= bytes.count else { throw ADBError.handshake("公钥模数越界") }
        var modulus = Array(bytes[i..<(i + modulusLength)])
        i += modulusLength
        // 去掉 DER 正整数的符号位 0
        while modulus.count > 256 && modulus.first == 0 {
            modulus.removeFirst()
        }
        guard modulus.count == 256 else { throw ADBError.handshake("仅支持 2048 位密钥") }

        guard i < bytes.count, bytes[i] == 0x02 else { throw ADBError.handshake("公钥缺少指数") }
        i += 1
        let exponentLength = try readLength()
        guard i + exponentLength <= bytes.count else { throw ADBError.handshake("公钥指数越界") }
        var exponent: UInt32 = 0
        for k in 0..<exponentLength {
            exponent = (exponent << 8) | UInt32(bytes[i + k])
        }

        return (modulus, exponent)
    }

    // MARK: - adb 公钥结构

    static func makeAdbPublicKeyBlob(modulus: [UInt8], exponent: UInt32) -> Data {
        let n0 = UInt32(modulus[252]) | (UInt32(modulus[253]) << 8)
            | (UInt32(modulus[254]) << 16) | (UInt32(modulus[255]) << 24)
        let inv = inverseMod2to32(n0)
        let n0inv = 0 &- inv

        // rr = R^2 mod n，R = 2^2048：从 1 开始连续翻倍 4096 次
        var rr = [UInt8](repeating: 0, count: 256)
        rr[255] = 1
        for _ in 0..<4096 {
            doubleMod(&rr, modulus)
        }

        var blob = Data()
        appendLE32(&blob, 64)
        appendLE32(&blob, n0inv)
        for word in words(modulus) { appendLE32(&blob, word) }
        for word in words(rr) { appendLE32(&blob, word) }
        appendLE32(&blob, exponent)
        return blob
    }

    /// 大端字节数组 -> 64 个小端 32 位字
    private static func words(_ bigEndian: [UInt8]) -> [UInt32] {
        var result = [UInt32](repeating: 0, count: 64)
        for i in 0..<64 {
            let a = 252 - 4 * i
            result[i] = UInt32(bigEndian[a])
                | (UInt32(bigEndian[a + 1]) << 8)
                | (UInt32(bigEndian[a + 2]) << 16)
                | (UInt32(bigEndian[a + 3]) << 24)
        }
        return result
    }

    private static func appendLE32(_ data: inout Data, _ value: UInt32) {
        var v = value.littleEndian
        withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
    }

    /// a^-1 mod 2^32（Newton 迭代，a 必须为奇数）
    private static func inverseMod2to32(_ a: UInt32) -> UInt32 {
        var x: UInt32 = 1
        for _ in 0..<5 {
            x = x &* (2 &- a &* x)
        }
        return x
    }

    /// x = (x * 2) mod n
    private static func doubleMod(_ x: inout [UInt8], _ n: [UInt8]) {
        var carry: UInt16 = 0
        var i = x.count - 1
        while i >= 0 {
            let v = (UInt16(x[i]) << 1) | carry
            x[i] = UInt8(v & 0xFF)
            carry = v >> 8
            i -= 1
        }
        if carry != 0 || compare(x, n) >= 0 {
            var borrow: Int16 = 0
            var j = x.count - 1
            while j >= 0 {
                let diff = Int16(x[j]) - Int16(n[j]) - borrow
                if diff < 0 {
                    x[j] = UInt8((diff + 256) & 0xFF)
                    borrow = 1
                } else {
                    x[j] = UInt8(diff & 0xFF)
                    borrow = 0
                }
                j -= 1
            }
        }
    }

    private static func compare(_ a: [UInt8], _ b: [UInt8]) -> Int {
        for i in 0..<min(a.count, b.count) {
            if a[i] != b[i] { return a[i] < b[i] ? -1 : 1 }
        }
        return 0
    }
}
