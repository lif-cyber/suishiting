import Foundation

/// 把 ADB 报文压成一行可读文本，用于界面里的「诊断日志」。
/// 出问题时直接把日志复制过来，就能看出对面到底回了什么。
enum ADBTrace {

    static func name(_ command: UInt32) -> String {
        switch command {
        case ADBWire.cnxn: return "CNXN"
        case ADBWire.auth: return "AUTH"
        case ADBWire.open: return "OPEN"
        case ADBWire.okay: return "OKAY"
        case ADBWire.close: return "CLSE"
        case ADBWire.write: return "WRTE"
        case ADBWire.stls: return "STLS"
        case ADBWire.fail: return "FAIL"
        case ADBWire.sync: return "SYNC"
        default: return String(format: "0x%08X", command)
        }
    }

    /// 日志带相对时间，看时间轴就知道卡在哪一步、等了多久
    static let start = Date()

    static func stamp() -> String {
        String(format: "%6.1fs", Date().timeIntervalSince(start))
    }

    static func describe(_ m: ADBMessage, arrow: String) -> String {
        let head = "[\(stamp())] \(arrow) \(name(m.command)) arg0=\(m.arg0) arg1=\(m.arg1) len=\(m.payload.count)"
        guard !m.payload.isEmpty else { return head }
        return head + " | " + preview(m)
    }

    /// 负载预览：能当文本读的给文本，其余给 hex；公钥/签名这类大块只给长度和头尾
    static func preview(_ m: ADBMessage) -> String {
        let p = m.payload
        if m.command == ADBWire.auth {
            if m.arg0 == 3 {
                let text = ADBWire.cString(p)
                return "pubkey \(p.count)B head=\(text.prefix(18))…"
            }
            if m.arg0 == 1 {
                let token = p.prefix(8).map { String(format: "%02x", $0) }.joined()
                return "token \(p.count)B \(token)…"
            }
            let hex = p.prefix(8).map { String(format: "%02x", $0) }.joined()
            return "sig \(p.count)B \(hex)…"
        }
        if m.command == ADBWire.cnxn {
            return ADBWire.cString(p)
        }
        if p.count <= 64, let text = String(data: p, encoding: .utf8), text.unicodeScalars.allSatisfy({ $0.value >= 32 || $0.value == 0 }) {
            let clean = ADBWire.cString(p)
            if !clean.isEmpty { return clean }
        }
        return p.prefix(16).map { String(format: "%02x", $0) }.joined() + (p.count > 16 ? "…" : "")
    }

    /// 端口上第一个报文敲门：给扫描结果做“到底是真 ADB 还是别的服务”的判定
    static func classify(first packet: Data) -> (label: String, isADB: Bool) {
        guard packet.count >= 24 else {
            return ("端口开着，但不是 ADB（回的不是 ADB 报文）", false)
        }
        let command = ADBWire.readU32(packet, 0)
        let magic = ADBWire.readU32(packet, 20)
        guard magic == (command ^ 0xFFFFFFFF) else {
            return ("端口开着，但不是 ADB（报文校验位不对，像是别的服务）", false)
        }
        switch command {
        case ADBWire.stls:
            return ("Android 11+ 无线调试（TLS），本版本不支持", false)
        case ADBWire.auth:
            return ("ADB 设备（要求授权）", true)
        case ADBWire.cnxn:
            return ("ADB 设备（已授权）", true)
        default:
            return ("端口开着，回的是 \(name(command))，不是 ADB 握手", false)
        }
    }
}
