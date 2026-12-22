import Foundation
import Network
import Darwin

/// 在同一个 /24 局域网里找开着 adb 端口（默认 5555）的设备，
/// 省得用户自己去手机设置里翻 IP。
enum LANScanner {

    /// 取本机 Wi-Fi 的网段前缀，例如 "192.168.1."
    static func localPrefix() -> String? {
        var addrs: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addrs) == 0, let head = addrs else { return nil }
        defer { freeifaddrs(head) }

        var result: String?
        var ptr: UnsafeMutablePointer<ifaddrs>? = head
        while let current = ptr {
            defer { ptr = current.pointee.ifa_next }
            guard let sa = current.pointee.ifa_addr else { continue }
            guard sa.pointee.sa_family == UInt8(AF_INET) else { continue }

            let name = String(cString: current.pointee.ifa_name)
            // en0 = Wi-Fi，个别机型是 en1；其它前缀跳过
            guard name.hasPrefix("en") else { continue }
            guard let sa4 = UnsafeMutablePointer<sockaddr_in>(OpaquePointer(sa)) else { continue }

            var address = sa4.pointee.sin_addr
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &address, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { continue }

            let text = String(cString: buffer)
            let parts = text.split(separator: ".")
            guard parts.count == 4, text != "127.0.0.1" else { continue }
            result = "\(parts[0]).\(parts[1]).\(parts[2])."
            if name == "en0" { break }   // en0 优先
        }
        return result
    }

    /// 并发探测整个网段，返回端口开着的主机地址
    static func scan(prefix: String, port: UInt16, timeout: Double = 0.7) async -> [String] {
        var found: [String] = []
        await withTaskGroup(of: String?.self) { group in
            for index in 1...254 {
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
