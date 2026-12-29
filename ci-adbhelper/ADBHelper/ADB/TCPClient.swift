import Foundation
import Darwin

/// 阻塞式 TCP 客户端（BSD socket），读写在独立线程上执行
final class TCPClient {

    private(set) var fd: Int32 = -1

    /// 读超时只读到一半的字节：留着下次接着读，绝不丢弃。
    /// 丢掉半个报文头会让后面的报文全部错位（表现就是设备反复弹授权、怎么点都不通）。
    private var pending = Data()
    private let lock = NSLock()

    deinit {
        close()
    }

    var isOpen: Bool {
        lock.lock(); defer { lock.unlock() }
        return fd >= 0
    }

    // MARK: - 连接

    func connect(host: String, port: UInt16, timeout: TimeInterval = 10) throws {
        close()

        var hints = addrinfo(ai_flags: 0,
                             ai_family: AF_UNSPEC,
                             ai_socktype: SOCK_STREAM,
                             ai_protocol: 0,
                             ai_addrlen: 0,
                             ai_canonname: nil,
                             ai_addr: nil,
                             ai_next: nil)
        var result: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(host, String(port), &hints, &result)
        guard status == 0, let head = result else {
            throw ADBError.network("无法解析地址 \(host)")
        }
        defer { freeaddrinfo(head) }

        var lastError = "无法连接到 \(host):\(port)"
        var cursor: UnsafeMutablePointer<addrinfo>? = head

        while let info = cursor {
            let s = socket(info.pointee.ai_family, info.pointee.ai_socktype, info.pointee.ai_protocol)
            if s >= 0 {
                var one: Int32 = 1
                setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
                setsockopt(s, IPPROTO_TCP, TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))

                let originalFlags = fcntl(s, F_GETFL, 0)
                _ = fcntl(s, F_SETFL, originalFlags | O_NONBLOCK)

                let r = Darwin.connect(s, info.pointee.ai_addr, info.pointee.ai_addrlen)

                if r == 0 {
                    _ = fcntl(s, F_SETFL, originalFlags)
                    adopt(s)
                    return
                }

                if errno == EINPROGRESS {
                    var pfd = pollfd(fd: s, events: Int16(POLLOUT), revents: 0)
                    let pr = poll(&pfd, 1, Int32(timeout * 1000))
                    if pr > 0 {
                        var soError: Int32 = 0
                        var length = socklen_t(MemoryLayout<Int32>.size)
                        getsockopt(s, SOL_SOCKET, SO_ERROR, &soError, &length)
                        if soError == 0 {
                            _ = fcntl(s, F_SETFL, originalFlags)
                            adopt(s)
                            return
                        }
                        lastError = "连接被拒绝（errno \(soError)）"
                    } else if pr == 0 {
                        lastError = "连接超时，检查手机与 iPhone 是否在同一个 Wi-Fi"
                    } else {
                        lastError = "连接失败（errno \(errno)）"
                    }
                } else {
                    lastError = "连接失败（errno \(errno)）"
                }

                Darwin.close(s)
            }
            cursor = info.pointee.ai_next
        }

        throw ADBError.network(lastError)
    }

    private func adopt(_ s: Int32) {
        lock.lock()
        fd = s
        lock.unlock()
    }

    // MARK: - 超时设置

    /// seconds == 0 表示永久阻塞
    func setReadTimeout(_ seconds: Int) {
        lock.lock()
        let s = fd
        lock.unlock()
        guard s >= 0 else { return }
        var tv = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }

    // MARK: - 读写

    /// 读取恰好 count 字节；连接在读到任何数据前结束返回 nil
    func readExact(_ count: Int) throws -> Data? {
        guard count > 0 else { return Data() }

        var buffer = Data()
        if !pending.isEmpty {
            buffer.append(pending)
            pending.removeAll()
        }

        var scratch = [UInt8](repeating: 0, count: max(count, 4096))

        while buffer.count < count {
            let want = min(scratch.count, max(count - buffer.count, 1))
            let n = recv(currentFD(), &scratch, want, 0)
            if n > 0 {
                buffer.append(contentsOf: scratch[0..<n])
                continue
            }
            if n == 0 {
                if buffer.isEmpty { return nil }
                pending = buffer
                throw ADBError.network("连接在传输过程中被关闭")
            }
            if errno == EINTR { continue }
            if errno == EAGAIN || errno == EWOULDBLOCK {
                // 超时：已经读到的先存着，下次接着拼，绝不丢弃
                pending = buffer
                throw ADBError.timeout
            }
            if buffer.isEmpty { return nil }
            pending = buffer
            throw ADBError.network("读取失败（errno \(errno)）")
        }

        let result = buffer.prefix(count)
        if buffer.count > count {
            pending = Data(buffer.dropFirst(count))
        }
        return Data(result)
    }

    func writeAll(_ data: Data) throws {
        guard !data.isEmpty else { return }
        let s = currentFD()
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let n = send(s, base.advanced(by: offset), raw.count - offset, 0)
                if n > 0 {
                    offset += n
                    continue
                }
                if n < 0 && errno == EINTR { continue }
                throw ADBError.network("写入失败（errno \(errno)）")
            }
        }
    }

    private func currentFD() -> Int32 {
        lock.lock(); defer { lock.unlock() }
        return fd
    }

    // MARK: - 关闭

    func close() {
        lock.lock()
        let s = fd
        fd = -1
        pending.removeAll()
        lock.unlock()

        guard s >= 0 else { return }
        shutdown(s, SHUT_RDWR)
        Darwin.close(s)
    }
}
