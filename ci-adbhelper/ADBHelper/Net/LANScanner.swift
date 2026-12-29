import Foundation
import Network
import Darwin

/// 在同一个 /24 局域网里找开着 adb 端口（默认 5555）的设备，
/// 省得用户自己去手机设置里翻 IP。
enum LANScanner {

    /// 取本机可用的 IPv4 网段前缀，例如 "192.168.1." 或热点的 "172.20.10."
    /// 优先 Wi-Fi（en*），其次个人热点（bridge*），最后任意私有网段
    static func localPrefix() -> String? {
        var addrs: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addrs) == 0, let head = addrs else { return nil }
        defer { freeifaddrs(head) }

        var wifi: String?
        var bridge: String?
        var fallback: String?

        var ptr: UnsafeMutablePointer<ifaddrs>? = head
        while let current = ptr {
            defer { ptr = current.pointee.ifa_next }
            guard let sa = current.pointee.ifa_addr else { continue }
            guard sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            guard let sa4 = UnsafeMutablePointer<sockaddr_in>(OpaquePointer(sa)) else { continue }

            var address = sa4.pointee.sin_addr
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &address, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { continue }

            let text = String(cString: buffer)
            let parts = text.split(separator: ".")
            guard parts.count == 4, text != "127.0.0.1" else { continue }
            guard let first = Int(parts[0]), let second = Int(parts[1]) else { continue }

            // 只接受私有网段（家里路由器 / 热点 / 企业内网）
            let isPrivate = first == 10
                || (first == 172 && second >= 16 && second <= 31)
                || (first == 192 && second == 168)
            guard isPrivate else { continue }

            let prefix = "\(parts[0]).\(parts[1]).\(parts[2])."
            let name = String(cString: current.pointee.ifa_name)

            if name.hasPrefix("en") {
                if wifi == nil { wifi = prefix }
            } else if name.hasPrefix("bridge") {
                // iPhone 个人热点的网卡就是 bridge100
                if bridge == nil { bridge = prefix }
            } else if fallback == nil {
                fallback = prefix
            }
        }

        return wifi ?? bridge ?? fallback
    }

    /// 把一个 IP 文本折算成 /24 前缀，例如 "172.20.10.4" -> "172.20.10."
    /// 只接受完整、合法的 IPv4 文本
    static func prefix(of ip: String) -> String? {
        let text = ip.trimmingCharacters(in: .whitespaces)
        let parts = text.split(separator: ".")
        guard parts.count == 4 else { return nil }
        var nums: [Int] = []
        for p in parts {
            guard let n = Int(p), n >= 0, n <= 255 else { return nil }
            nums.append(n)
        }
        return "\(nums[0]).\(nums[1]).\(nums[2])."
    }

    /// 给网段加个人话标签，用于提示文案
    static func describe(prefix: String) -> String {
        if prefix == "172.20.10." { return "\(prefix)x（iPhone 热点）" }
        return "\(prefix)x"
    }

    /// 扫描范围：热点 /28 只有 2~14，没必要打 254 个地址
    static func scanRange(prefix: String) -> ClosedRange<Int> {
        if prefix == "172.20.10." { return 2...14 }
        return 1...254
    }

    /// 并发探测整个网段，返回端口开着的主机地址
    static func scan(prefix: String, port: UInt16, timeout: Double = 0.7) async -> [String] {
        var found: [String] = []
        let range = scanRange(prefix: prefix)
        await withTaskGroup(of: String?.self) { group in
            for index in range {
                let host = prefix + String(index)
                group.addTask {
                    let alive = await probe(host: host, port: port, timeout: timeout)
                    return alive ? host : nil
                }
            }
            for await item in group {
                if let item { found.append(item) }
            }
        }
        return found.sorted { lhs, rhs in
            func last(_ s: String) -> Int { Int(s.split(separator: ".").last ?? "0") ?? 0 }
            return last(lhs) < last(rhs)
        }
    }

    /// 单点探测：能建立 TCP 连接就算活着
    private static func probe(host: String, port: UInt16, timeout: Double) async -> Bool {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return false }
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
            let lock = NSLock()
            var finished = false

            func finish(_ value: Bool) {
                lock.lock()
                if finished {
                    lock.unlock()
                    return
                }
                finished = true
                lock.unlock()
                connection.cancel()
                continuation.resume(returning: value)
            }

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    finish(true)
                case .failed, .cancelled:
                    finish(false)
                default:
                    break
                }
            }

            connection.start(queue: DispatchQueue.global(qos: .utility))
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
                finish(false)
            }
        }
    }
}
