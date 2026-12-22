import Foundation
import Darwin
import CryptoKit
import Security

/// 极简 ADB 客户端（host 侧），只做两件事：
/// 1. 握手 + RSA 认证（设备端首次会弹「允许 USB 调试」）
/// 2. `pm install -S <字节数>` 通过 stdin 直接把 APK 流进虚拟机安装
/// 走 TCP：QEMU user 网络已把 host 5555 转发到 guest 的 adbd。
final class ADBClient {

    enum ADBError: LocalizedError {
        case connectFailed(String)
        case handshakeFailed(String)
        case authRejected
        case commandFailed(String)
        case timeout

        var errorDescription: String? {
            switch self {
            case .connectFailed(let s):
                return "连不上 ADB（\(s)）：确认虚拟机已开机，且已打开开发者选项里的 USB 调试"
            case .handshakeFailed(let s):
                return "ADB 握手失败：\(s)"
            case .authRejected:
                return "ADB 认证被拒：请在虚拟机屏幕上点「允许 USB 调试」后重试"
            case .commandFailed(let s):
                return "命令执行失败：\(s)"
            case .timeout:
                return "ADB 操作超时"
            }
        }
    }

    private enum Cmd {
        static let cnxn: UInt32 = 0x4E584E43
        static let auth: UInt32 = 0x48545541
        static let open: UInt32 = 0x4E45504F
        static let okay: UInt32 = 0x59414B4F
        static let wrte: UInt32 = 0x45545257
        static let clse: UInt32 = 0x45534C43
    }

    private let host: String
    private let port: Int
    private var fd: Int32 = -1
    private var nextLocalID: UInt32 = 1
    private let maxPayload = 256 * 1024

    init(host: String = "127.0.0.1", port: Int = 5555) {
        self.host = host
        self.port = port
    }

    deinit { closeSocket() }

    // MARK: - 连接

    func connect(timeout: TimeInterval = 6) throws {
        var hints = addrinfo(ai_flags: 0,
                             ai_family: AF_INET,
                             ai_socktype: SOCK_STREAM,
                             ai_protocol: 0,
                             ai_addrlen: 0,
                             ai_canonname: nil,
                             ai_addr: nil,
                             ai_next: nil)
        var info: UnsafeMutablePointer<addrinfo>?
        let rc = getaddrinfo(host, "\(port)", &hints, &info)
        guard rc == 0, let addr = info else { throw ADBError.connectFailed("解析地址失败") }
        defer { freeaddrinfo(addr) }

        fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ADBError.connectFailed("socket 创建失败") }

        var tv = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        if Darwin.connect(fd, addr.pointee.ai_addr, addr.pointee.ai_addrlen) != 0 {
            closeSocket()
            throw ADBError.connectFailed("端口 \(port) 没开")
        }
    }

    func closeSocket() {
        if fd >= 0 { close(fd); fd = -1 }
    }

    /// 连接 + 握手一步到位
    func prepareHandshake(timeout: TimeInterval = 6) throws {
        try connect(timeout: timeout)
        try handshake()
    }

    // MARK: - 握手

    func handshake() throws {
        try send(command: Cmd.cnxn,
                 arg0: 0x01000001,
                 arg1: UInt32(maxPayload),
                 payload: Data("host::\0".utf8))

        var connected = false
        var keySent = false

        for _ in 0..<10 {
            let msg = try receive()
            if msg.command == Cmd.cnxn {
                connected = true
                break
            }
            if msg.command == Cmd.auth {
                if !keySent, let key = ADBKeyStore.shared.privateKey,
                   let signature = try? ADBKeyStore.shared.sign(token: msg.payload, key: key) {
                    try send(command: Cmd.auth, arg0: 2, arg1: 0, payload: signature)
                    continue
                }
                let pub = ADBKeyStore.shared.publicKeyBase64()
                try send(command: Cmd.auth, arg0: 3, arg1: 0,
                         payload: Data((pub + " apkbox@ios\0").utf8))
                keySent = true
                continue
            }
            if msg.command == Cmd.clse {
                throw ADBError.handshakeFailed("连接被设备关闭")
            }
        }
        guard connected else { throw ADBError.authRejected }
    }

    // MARK: - Shell

    func shell(_ command: String, timeout: TimeInterval = 8) throws -> String {
        var tv = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        let localID = allocateID()
        try send(command: Cmd.open, arg0: localID, arg1: 0,
                 payload: Data(("shell:" + command + "\0").utf8))

        var output = Data()
        var eofSent = false
        while true {
            let msg = try receive()
            if msg.arg1 != localID { continue }
            switch msg.command {
            case Cmd.okay:
                if !eofSent {
                    try send(command: Cmd.wrte, arg0: localID, arg1: 0, payload: Data())
                    eofSent = true
                }
            case Cmd.wrte:
                output.append(msg.payload)
                try send(command: Cmd.okay, arg0: localID, arg1: 0, payload: Data())
            case Cmd.clse:
                return String(decoding: output, as: UTF8.self)
            default:
                continue
            }
        }
    }

    // MARK: - 安装 APK

    /// 用 `pm install -S <size>` 直接把 APK 字节流灌进设备
    func install(apkPath: String, progress: ((Double) -> Void)? = nil) throws -> String {
        let data = try Data(contentsOf: URL(fileURLWithPath: apkPath), options: .mappedIfSafe)
        guard !data.isEmpty else { throw ADBError.commandFailed("APK 文件为空") }

        var tv = timeval(tv_sec: 30, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        let localID = allocateID()
        try send(command: Cmd.open, arg0: localID, arg1: 0,
                 payload: Data("exec:pm install -S \(data.count)\0".utf8))

        var output = Data()
        var sent = 0
        var eofSent = false

        while true {
            let msg = try receive()
            if msg.arg1 != localID { continue }
            switch msg.command {
            case Cmd.okay:
                if sent < data.count {
                    let end = min(sent + maxPayload, data.count)
                    try send(command: Cmd.wrte, arg0: localID, arg1: 0, payload: data[sent..<end])
                    sent = end
                    progress?(Double(sent) / Double(data.count))
                } else if !eofSent {
                    try send(command: Cmd.wrte, arg0: localID, arg1: 0, payload: Data())
                    eofSent = true
                }
            case Cmd.wrte:
                output.append(msg.payload)
                try send(command: Cmd.okay, arg0: localID, arg1: 0, payload: Data())
            case Cmd.clse:
                let text = String(decoding: output, as: UTF8.self)
                if text.contains("Success") { return text }
                throw ADBError.commandFailed(text.isEmpty ? "安装无返回" : text)
            default:
                continue
            }
        }
    }

    // MARK: - 收发

    private func allocateID() -> UInt32 {
        nextLocalID += 1
        if nextLocalID == 0 { nextLocalID = 1 }
        return nextLocalID
    }

    private func send(command: UInt32, arg0: UInt32, arg1: UInt32, payload: Data) throws {
        var packet = Data()
        packet.append(uint32: command)
        packet.append(uint32: arg0)
        packet.append(uint32: arg1)
        packet.append(uint32: UInt32(payload.count))
        packet.append(uint32: crc32(payload))
        packet.append(uint32: command ^ 0xFFFFFFFF)
        packet.append(payload)
        try writeAll(packet)
    }

    private struct Message {
        let command: UInt32
        let arg0: UInt32
        let arg1: UInt32
        let payload: Data
    }

    private func receive() throws -> Message {
        let header = [UInt8](try readExactly(24))
        let command = Self.readUInt32(header, 0)
        let arg0 = Self.readUInt32(header, 4)
        let arg1 = Self.readUInt32(header, 8)
        let length = Int(Self.readUInt32(header, 12))
        guard length >= 0, length <= 4 * 1024 * 1024 else {
            throw ADBError.handshakeFailed("包长度异常 \(length)")
        }
        let body = length > 0 ? try readExactly(length) : Data()
        return Message(command: command, arg0: arg0, arg1: arg1, payload: body)
    }

    private func writeAll(_ data: Data) throws {
        guard fd >= 0 else { throw ADBError.connectFailed("未连接") }
        var sent = 0
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            while sent < data.count {
                let n = Darwin.send(fd, base.advanced(by: sent), data.count - sent, 0)
                if n <= 0 { throw ADBError.connectFailed("发送失败") }
                sent += n
            }
        }
    }

    private func readExactly(_ count: Int) throws -> Data {
        guard fd >= 0 else { throw ADBError.connectFailed("未连接") }
        var buffer = [UInt8](repeating: 0, count: count)
        var received = 0
        while received < count {
            let n = buffer.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.recv(fd, base.advanced(by: received), count - received, 0)
            }
            if n <= 0 { throw ADBError.timeout }
            received += n
        }
        return Data(buffer)
    }

    // MARK: - 工具

    private static func readUInt32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        guard offset + 4 <= bytes.count else { return 0 }
        return UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    private static let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
        }
        return c
    }

    private func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc = (crc >> 8) ^ Self.crcTable[Int((crc ^ UInt32(byte)) & 0xFF)]
        }
        return crc ^ 0xFFFFFFFF
    }
}

// MARK: - ADB 密钥

/// ADB 认证用 RSA 2048 私钥（Keychain 持久化），公钥按 Android 的 PKCS#1 格式 base64 发送
final class ADBKeyStore {
    static let shared = ADBKeyStore()
    private let tag = "com.doubao.apkbox.adbkey"

    private(set) var privateKey: SecKey?
    private var cachedPublicBase64: String?

    private init() {
        privateKey = loadKey() ?? generateKey()
    }

    private func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: Data(tag.utf8),
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA
        ]
    }

    private func loadKey() -> SecKey? {
        var query = baseQuery()
        query[kSecReturnRef as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let item else { return nil }
        return (item as! SecKey)
    }

    private func generateKey() -> SecKey? {
        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: true,
                kSecAttrApplicationTag as String: Data(tag.utf8)
            ]
        ]
        var error: Unmanaged<CFError>?
        return SecKeyCreateRandomKey(attrs as CFDictionary, &error)
    }

    /// ADB 用 SHA1 + PKCS#1 v1.5
    func sign(token: Data, key: SecKey) throws -> Data {
        let digest = Data(Insecure.SHA1.hash(data: token))
        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(key,
                                                   .rsaSignatureDigestPKCS1v15SHA1,
                                                   digest as CFData,
                                                   &error) else {
            throw ADBClient.ADBError.handshakeFailed("RSA 签名失败")
        }
        return signature as Data
    }

    /// Android 要求：PKCS#1 RSAPublicKey DER 的 base64
    func publicKeyBase64() -> String {
        if let cached = cachedPublicBase64 { return cached }
        guard let key = privateKey,
              let pub = SecKeyCopyPublicKey(key),
              let ext = SecKeyCopyExternalRepresentation(pub, nil) else { return "" }
        let value = (ext as Data).base64EncodedString()
        cachedPublicBase64 = value
        return value
    }
}

private extension Data {
    mutating func append(uint32 value: UInt32) {
        var v = value.littleEndian
        withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }
}
