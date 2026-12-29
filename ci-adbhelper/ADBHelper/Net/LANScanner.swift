import Foundation
import Network
import Darwin

/// 在同一个 /24 局域网里找 ADB 设备（默认 5555），
/// 并且真的去敲一下门、看对面回的是不是 ADB 报文——
/// 只判断“端口开没开”会把路由器、热点网关当成设备，连上去必然握手死循环。
enum LANScanner {

    struct Hit: Identifiable, Hashable {
        let ip: String
        let label: String
        let isADB: Bool
        var id: String { ip }
    }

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

    /// 探测一台主机：TCP 建连 → 发一个 CNXN 敲门 → 看它的第一个报文
    static func identify(host: String, port: UInt16, timeout: Double = 1.8) async -> Hit? {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }
        let features = Data("host::features=cmd,stat_v2\u{0}".utf8)
        let knock = ADBWire.encode(ADBMessage(command: ADBWire.cnxn,
                                              arg0: ADBWire.version,
                                              arg1: ADBWire.localMaxPayload,
                                              payload: features))

        return await withCheckedContinuation { (continuation: CheckedContinuation<Hit?, Never>) in
            let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
            let lock = NSLock()
            var finished = false
            var connected = false
            var knocked = false

            func finish(_ value: Hit?) {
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

            func knockOnce() {
                lock.lock()
                let already = knocked
                knocked = true
                lock.unlock()
                guard !already else { return }
                connection.send(content: knock, completion: .contentProcessed { _ in })
                connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { data, _, _, error in
                    if let data, data.count >= 24 {
                        let verdict = ADBTrace.classify(first: data)
                        finish(Hit(ip: host, label: verdict.label, isADB: verdict.isADB))
                    } else if error != nil {
                        lock.lock()
                        let wasConnected = connected
                        lock.unlock()
                        if wasConnected {
                            finish(Hit(ip: host, label: "端口开着，但没回 ADB 报文", isADB: false))
                        } else {
                            finish(nil)
                        }
                    }
                }
            }

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    lock.lock()
                    connected = true
                    lock.unlock()
                    knockOnce()
                case .failed, .cancelled:
                    finish(nil)
                default:
                    break
                }
            }

            connection.start(queue: DispatchQueue.global(qos: .utility))
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
                lock.lock()
                let wasConnected = connected
                lock.unlock()
                if wasConnected {
                    finish(Hit(ip: host, label: "端口开着，但没回 ADB 报文（多半不是 ADB，或设备正忙）", isADB: false))
                } else {
                    finish(nil)
                }
            }
        }
    }

    /// 并发探测整个网段，返回所有“端口开着”的主机
    static func scan(prefix: String, port: UInt16, timeout: Double = 1.8) async -> [Hit] {
        var found: [Hit] = []
        let range = scanRange(prefix: prefix)
        await withTaskGroup(of: Hit?.self) { group in
            for index in range {
                let host = prefix + String(index)
                group.addTask {
                    await identify(host: host, port: port, timeout: timeout)
                }
            }
            for await item in group {
                if let item { found.append(item) }
            }
        }
        return found.sorted { lhs, rhs in
            if lhs.isADB != rhs.isADB { return lhs.isADB }
            func last(_ s: String) -> Int { Int(s.split(separator: ".").last ?? "0") ?? 0 }
            return last(lhs.ip) < last(rhs.ip)
        }
    }
}
