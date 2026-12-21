import Foundation

/// 一条 ADB 报文（24 字节头 + 可选负载）
struct ADBMessage {
    let command: UInt32
    let arg0: UInt32
    let arg1: UInt32
    let payload: Data

    init(command: UInt32, arg0: UInt32 = 0, arg1: UInt32 = 0, payload: Data = Data()) {
        self.command = command
        self.arg0 = arg0
        self.arg1 = arg1
        self.payload = payload
    }
}

/// ADB 线上协议常量与编解码
///
/// 帧头 24 字节，全部小端：
///   command(4) arg0(4) arg1(4) data_length(4) data_checksum(4) magic(4) = command ^ 0xFFFFFFFF
enum ADBWire {

    static let sync: UInt32  = 0x434E5953  // "SYNC"
    static let cnxn: UInt32  = 0x4E584E43  // "CNXN"
    static let auth: UInt32  = 0x48545541  // "AUTH"
    static let open: UInt32  = 0x4E45504F  // "OPEN"
    static let okay: UInt32  = 0x59414B4F  // "OKAY"
    static let close: UInt32 = 0x45534C43  // "CLSE"
    static let write: UInt32 = 0x45545257  // "WRTE"
    static let stls: UInt32  = 0x534C5453  // "STLS"
    static let fail: UInt32  = 0x4C494146  // "FAIL"

    /// adb 版本号：0x01000001
    static let version: UInt32 = 0x01000001

    /// 本端能接收的最大负载，实际使用 min(本端, 对端)
    static let localMaxPayload: UInt32 = 256 * 1024

    static func checksum(_ data: Data) -> UInt32 {
        var sum: UInt32 = 0
        for b in data {
            sum = sum &+ UInt32(b)
        }
        return sum
    }

    static func encode(_ m: ADBMessage) -> Data {
        var out = Data(capacity: 24 + m.payload.count)
        out.append(le32(m.command))
        out.append(le32(m.arg0))
        out.append(le32(m.arg1))
        out.append(le32(UInt32(m.payload.count)))
        out.append(le32(checksum(m.payload)))
        out.append(le32(m.command ^ 0xFFFFFFFF))
        if !m.payload.isEmpty {
            out.append(m.payload)
        }
        return out
    }

    static func le32(_ v: UInt32) -> Data {
        var x = v.littleEndian
        return Data(bytes: &x, count: 4)
    }

    static func readU32(_ data: Data, _ offset: Int) -> UInt32 {
        var v: UInt32 = 0
        withUnsafeMutableBytes(of: &v) { dst in
            data.withUnsafeBytes { src in
                guard let base = src.baseAddress else { return }
                dst.copyMemory(from: UnsafeRawBufferPointer(start: base.advanced(by: offset), count: 4))
            }
        }
        return UInt32(littleEndian: v)
    }

    /// 去掉 C 字符串结尾的 0 并转成 Swift 字符串
    static func cString(_ data: Data) -> String {
        let trimmed = data.prefix { $0 != 0 }
        return String(decoding: trimmed, as: UTF8.self)
    }
}
