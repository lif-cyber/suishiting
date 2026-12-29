import Foundation

enum ADBError: LocalizedError {
    case network(String)
    case handshake(String)
    case timeout
    case closed
    case authFailed
    /// 公钥已交给设备、但设备放行后不继续这个连接（多数车机的"允许"只写授权库、不续话）
    case authSilent
    case protocolError(String)
    case device(String)

    var errorDescription: String? {
        switch self {
        case .network(let s):
            return "网络错误：\(s)"
        case .handshake(let s):
            return "握手失败：\(s)"
        case .timeout:
            return "操作超时（设备无响应）"
        case .closed:
            return "连接已断开"
        case .authSilent:
            return "授权已提交，需要重连确认"
        case .authFailed:
            return "设备拒绝授权：请在手机上勾选『一律允许』并点允许，然后重连"
        case .protocolError(let s):
            return "协议错误：\(s)"
        case .device(let s):
            return s
        }
    }

    /// 把 shell 输出里的失败信息变成可读文案
    static func describe(shellOutput: String, fallback: String) -> String {
        let text = shellOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return fallback }
        if text.contains("Failure [") || text.lowercased().contains("error") || text.contains("Exception") {
            return text
        }
        return text
    }
}
