import Foundation
import Security
import CryptoKit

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
    private var cachedBlob: Data?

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

    /// 裸 RSA 私钥运算（不做任何填充）：输入必须是 256 字节，等价于 openssl pkeyutl -sign -pkeyopt rsa_padding_mode:none
    func rawSign(_ block: Data) throws -> Data {
        let key = try privateKey()
        var error: Unmanaged<CFError>?
        guard let sig = SecKeyCreateSignature(key, .rsaSignatureRaw, block as CFData, &error) else {
            throw ADBError.authFailed
        }
        return sig as Data
    }

    /// 生成"可被本机公钥原样还原"的签名块候选，并逐个用公钥做裸 RSA 反算自检。
    /// 不同 adbd 固件对 256 字节块的期望不一样，所以一次给出全部常见格式，由连接流程轮着试。
    func verifiedBlocks(for token: Data, trace: ((String) -> Void)? = nil) -> [(name: String, block: Data)] {
        guard let key = try? privateKey(), let pub = SecKeyCopyPublicKey(key) else { return [] }
        let digestInfo: [UInt8] = [0x30, 0x21, 0x30, 0x09, 0x06, 0x05,
                                   0x2B, 0x0E, 0x03, 0x02, 0x1A, 0x05, 0x00, 0x04, 0x14]
        let sha1 = Data(Insecure.SHA1.hash(data: token))

        func pad(_ payload: Data) -> Data {
            var d = Data([0x00, 0x01])
            let ff = 256 - 3 - payload.count
            if ff > 0 { d.append(contentsOf: [UInt8](repeating: 0xFF, count: ff)) }
            d.append(0x00)
            d.append(payload)
            return d
        }

        // AOSP adbd 的校验是 RSA_verify(NID_sha1, token, token_size, sig, ...)，
        // 会先对 token 做 SHA1 再比 DigestInfo||digest，所以正确块就是第一条。
        let candidates: [(String, Data)] = [
            ("DigestInfo+SHA1(token)（AOSP adbd 口径）", pad(Data(digestInfo) + sha1)),
            ("DigestInfo+token（AdbLib 口径）", pad(Data(digestInfo) + token)),
            ("SHA1(token) 原样（无 DigestInfo）", pad(sha1)),
            ("token 原样（无 DigestInfo）", pad(token))
        ]

        var result: [(String, Data)] = []
        for (name, block) in candidates {
            guard let sig = try? rawSign(block) else { continue }
            guard let recovered = SecKeyCreateEncryptedData(pub, .rsaEncryptionRaw, sig as CFData, nil) as Data? else { continue }
            if recovered == block {
                result.append((name, block))
            } else {
                trace?("[key] 候选「\(name)」自检不通过（裸 RSA 运算不可用），已跳过")
            }
        }
        trace?("[key] 可用签名方案 \(result.count) 种：\(result.map { $0.0 }.joined(separator: " / "))")
        return result
    }

    static func hex<C: Collection>(_ bytes: C) -> String where C.Element == UInt8 {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func readLE32(_ data: Data, at offset: Int) -> UInt32 {
        let b = [UInt8](data)
        guard offset + 4 <= b.count else { return 0 }
        return UInt32(b[offset]) | (UInt32(b[offset + 1]) << 8)
            | (UInt32(b[offset + 2]) << 16) | (UInt32(b[offset + 3]) << 24)
    }

    /// 纯算术自检：把即将发出去的 524 字节结构拆开，跟私钥对应的模数逐一比对。
    /// 全部通过 = 车机如果记住了这段，就一定能验过我们的签名；那它还不认，就是它没记。
    func selfCheckBlob(trace: ((String) -> Void)?) {
        guard let key = try? privateKey(),
              let pub = SecKeyCopyPublicKey(key),
              let cfDER = SecKeyCopyExternalRepresentation(pub, nil),
              let (modulus, exponent) = try? Self.parsePKCS1PublicKey(cfDER as Data) else {
            trace?("[check] 自检跳过：拿不到密钥或公钥结构")
            return
        }
        guard let blob = try? publicKeyBlob(), blob.count == 524 else {
            trace?("[check] 拦截：公钥结构与私钥不一致，本次不发送这把钥匙")
            return
        }

        let blobN = Self.decodeModulusFromBlob(blob) ?? []
        let nOk = blobN == modulus
        let blobExp = Self.readLE32(blob, at: 520)
        let eOk = blobExp == exponent
        let blobInv = Self.readLE32(blob, at: 4)
        let n0 = UInt32(modulus[252]) | (UInt32(modulus[253]) << 8)
            | (UInt32(modulus[254]) << 16) | (UInt32(modulus[255]) << 24)
        let invOk = (n0 &* blobInv) == UInt32.max

        var blobRR = Array([UInt8](blob)[264..<520])
        blobRR.reverse()
        var rr = [UInt8](repeating: 0, count: 256)
        rr[255] = 1
        for _ in 0..<4096 { Self.doubleModForCheck(&rr, modulus) }
        let rrOk = rr == blobRR

        trace?("[check] 公钥结构自检：模数\(nOk ? "一致" : "不一致")｜指数\(eOk ? "一致(65537)" : "不一致")｜n0inv\(invOk ? "正确" : "错误")｜rr\(rrOk ? "正确" : "错误")")

        let digestInfo: [UInt8] = [0x30, 0x21, 0x30, 0x09, 0x06, 0x05,
                                   0x2B, 0x0E, 0x03, 0x02, 0x1A, 0x05, 0x00, 0x04, 0x14]
        let token = Data((0..<20).map { _ in 0 })
        let sha1 = Data(Insecure.SHA1.hash(data: token))
        var payload = Data(digestInfo)
        payload.append(sha1)
        var block = Data([0x00, 0x01])
        block.append(contentsOf: [UInt8](repeating: 0xFF, count: 256 - 3 - payload.count))
        block.append(0x00)
        block.append(payload)
        guard let sig = try? rawSign(block),
              let recovered = SecKeyCreateEncryptedData(pub, .rsaEncryptionRaw, sig as CFData, nil) as Data? else {
            trace?("[check] 签名往返自检：不可用")
            return
        }
        trace?("[check] 签名往返自检：\(recovered == block ? "通过" : "失败")（块尾 20 字节 = \(Self.hex(recovered.suffix(20)))）")
    }

    private static func doubleModForCheck(_ x: inout [UInt8], _ n: [UInt8]) {
        var carry: UInt16 = 0
        var i = x.count - 1
        while i >= 0 {
            let v = (UInt16(x[i]) << 1) | carry
            x[i] = UInt8(v & 0xFF)
            carry = v >> 8
            i -= 1
        }
        if carry != 0 || compareForCheck(x, n) >= 0 {
            var borrow: Int16 = 0
            var j = x.count - 1
            while j >= 0 {
                let diff = Int16(x[j]) - Int16(n[j]) - borrow
                if diff < 0 { x[j] = UInt8((diff + 256) & 0xFF); borrow = 1 }
                else { x[j] = UInt8(diff & 0xFF); borrow = 0 }
                j -= 1
            }
        }
    }

    private static func compareForCheck(_ a: [UInt8], _ b: [UInt8]) -> Int {
        for i in 0..<min(a.count, b.count) {
            if a[i] != b[i] { return a[i] < b[i] ? -1 : 1 }
        }
        return 0
    }

    /// 要发出去的 524 字节结构（自检和发送共用这一份，绝不再做多余的编解码）
    func publicKeyBlob() throws -> Data {
        let key = try privateKey()
        guard let publicKey = SecKeyCopyPublicKey(key),
              let cfDER = SecKeyCopyExternalRepresentation(publicKey, nil) else {
            throw ADBError.authFailed
        }
        let (modulus, exponent) = try Self.parsePKCS1PublicKey(cfDER as Data)
        let blob = Self.makeAdbPublicKeyBlob(modulus: modulus, exponent: exponent)

        // 发送前的最后一道闸：按 adbd 的解码方式还原，必须和当前私钥的模数逐字节相同。
        // 对不上就不发——否则车机会记住一把我们签不出来的钥匙，永远弹窗。
        guard let back = Self.decodeModulusFromBlob(blob), back == modulus else {
            throw ADBError.handshake("公钥结构与私钥不一致，已拦截（未向车机发送一把对不上的钥匙）")
        }
        return blob
    }

    static func makeAdbPublicKeyBlob(modulus: [UInt8], exponent: UInt32) -> Data {
        let n0 = UInt32(modulus[252]) | (UInt32(modulus[253]) << 8)
            | (UInt32(modulus[254]) << 16) | (UInt32(modulus[255]) << 24)
        let inv = inverseMod2to32(n0)
        let n0inv = 0 &- inv

        // rr = R^2 mod n，R = 2^2048
        var rrBE = [UInt8](repeating: 0, count: 256)
        rrBE[255] = 1
        for _ in 0..<4096 {
            doubleMod(&rrBE, modulus)
        }

        // AOSP: BN_bn2bin_padded 得到大端 256 字节，再 reverse_bytes(buffer, 256) 整体倒序
        var nStored = modulus
        nStored.reverse()
        var rrStored = rrBE
        rrStored.reverse()

        var blob = Data()
        appendLE32(&blob, 64)
        appendLE32(&blob, n0inv)
        blob.append(contentsOf: nStored)
        blob.append(contentsOf: rrStored)
        appendLE32(&blob, exponent)
        return blob
    }

    /// 按 adbd 的 android_pubkey_decode 反向解析，取出它真正会用的模数
    static func decodeModulusFromBlob(_ blob: Data) -> [UInt8]? {
        guard blob.count == 524 else { return nil }
        let b = [UInt8](blob)
        var stored = Array(b[8..<264])
        stored.reverse()
        return stored
    }

    /// AUTH(3) 的负载有三种写法，不同固件认的不一样：
    /// 0 = base64 + " unknown@unknown" + NUL（AOSP / 电脑版 adb 的写法）
    /// 1 = base64 + NUL（不带计算机名，有些车机只认这个）
    /// 2 = base64 + " " + NUL（留一个空格占位）
    enum PubKeyStyle: Int, CaseIterable {
        case withHost = 0
        case bare = 1
        case spaceOnly = 2

        var title: String {
            switch self {
            case .withHost: return "标准(带计算机名)"
            case .bare: return "只发base64"
            case .spaceOnly: return "base64+空格"
            }
        }
    }

    static var pubKeyStyle: PubKeyStyle = .withHost {
        didSet {
            shared.lock.lock()
            shared.cachedPayload = nil
            shared.lock.unlock()
        }
    }

    func publicKeyPayload() throws -> Data {
        lock.lock()
        if let cached = cachedPayload {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let blob = try publicKeyBlob()
        let encoded: String
        switch ADBKey.pubKeyStyle {
        case .withHost:  encoded = blob.base64EncodedString() + " unknown@unknown" + "\u{0}"
        case .bare:      encoded = blob.base64EncodedString() + "\u{0}"
        case .spaceOnly: encoded = blob.base64EncodedString() + " " + "\u{0}"
        }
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
        cachedBlob = nil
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
