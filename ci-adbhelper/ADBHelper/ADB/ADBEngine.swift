import Foundation

/// 一条 ADB stream（shell / exec 之类的通道）
final class ADBStream {
    let localId: UInt32
    var remoteId: UInt32 = 0
    var buffer = Data()
    var peerClosed = false
    var localClosed = false
    var timedOut = false

    var openWaiter: (token: UInt64, done: (Error?) -> Void)?
    var writeWaiter: (token: UInt64, done: (Error?) -> Void)?
    var readWaiter: CheckedContinuation<Data?, Never>?
    var tokenCounter: UInt64 = 0

    init(localId: UInt32) {
        self.localId = localId
    }
}

/// ADB host 端连接：握手、认证、stream 收发
final class ADBEngine {

    private let sock = TCPClient()
    private let stateQueue = DispatchQueue(label: "adb.state")
    private let readQueue = DispatchQueue(label: "adb.read")
    private let sendLock = NSLock()

    private var streams: [UInt32: ADBStream] = [:]
    private var nextLocalId: UInt32 = 1
    private var remoteMaxPayload: UInt32 = 4096
    private(set) var banner: String = ""
    private var running = false

    var maxPayload: UInt32 {
        min(ADBWire.localMaxPayload, max(4096, remoteMaxPayload))
    }

    var isReady: Bool { running }

    // MARK: - 连接

    func connect(host: String, port: UInt16) async throws {
        disconnect()

        let text = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let banner = try self.handshake(host: host, port: port)
                    continuation.resume(returning: banner)
                } catch {
                    self.sock.close()
                    continuation.resume(throwing: error)
                }
            }
        }

        banner = text
        startReader()
    }

    /// 握手阶段的进度回调（在后台线程调用），用来把“正在等手机授权”这类状态传给界面
    var authProgress: ((String) -> Void)?

    private func handshake(host: String, port: UInt16) throws -> String {
        try sock.connect(host: host, port: port, timeout: 10)
        // 授权弹窗要等用户手动点，这里给 90 秒；点完允许一般几百毫秒内就回 CNXN
        sock.setReadTimeout(90)

        let features = Data("host::features=cmd,stat_v2\u{0}".utf8)
        try sock.writeAll(ADBWire.encode(ADBMessage(command: ADBWire.cnxn,
                                                     arg0: ADBWire.version,
                                                     arg1: ADBWire.localMaxPayload,
                                                     payload: features)))

        // AOSP 的授权顺序：
        //   第 1 个 token  -> 用本机私钥签名（AUTH 2）
        //   第 2 个 token  -> 设备不认这把钥匙，交公钥（AUTH 3），设备此时弹窗
        //   第 3 个及以后  -> 用户点“允许”后设备会带着新 token 再来一次，必须再签一次（AUTH 2）
        // 老版本在第 3 个 token 处直接干等，于是用户点完“允许”就一直卡在“连接中”。
        var tokenCount = 0

        while true {
            guard let message = try readMessage() else {
                if tokenCount >= 2 {
                    throw ADBError.handshake("手机拒绝了这次授权。请在弹窗里点「一律允许」，或到手机的「开发者选项 → 撤销 USB 调试授权」后重新连接。")
                }
                throw ADBError.network("设备关闭了连接")
            }

            switch message.command {
            case ADBWire.cnxn:
                remoteMaxPayload = message.arg1 == 0 ? 4096 : message.arg1
                sock.setReadTimeout(0)
                return ADBWire.cString(message.payload)

            case ADBWire.auth:
                // arg0 == 1 表示设备发来待签名的 token
                guard message.arg0 == 1 else { continue }
                tokenCount += 1

                if tokenCount == 1 {
                    authProgress?("正在用本机密钥签名…")
                    let signature = try ADBKey.shared.sign(token: message.payload)
                    try sock.writeAll(ADBWire.encode(ADBMessage(command: ADBWire.auth,
                                                                 arg0: 2,
                                                                 arg1: 0,
                                                                 payload: signature)))
                } else if tokenCount == 2 {
                    // 设备第一次见这把钥匙：把公钥交上去，手机上会弹出授权框
                    authProgress?("等待手机授权：请在手机上点「允许」")
                    let publicKey = try ADBKey.shared.publicKeyPayload()
                    try sock.writeAll(ADBWire.encode(ADBMessage(command: ADBWire.auth,
                                                                 arg0: 3,
                                                                 arg1: 0,
                                                                 payload: publicKey)))
                } else {
                    // 用户点了允许，或者上一次签名没被接受：用最新 token 再签一次
                    authProgress?("已收到手机确认，正在完成握手…")
                    let signature = try ADBKey.shared.sign(token: message.payload)
                    try sock.writeAll(ADBWire.encode(ADBMessage(command: ADBWire.auth,
                                                                 arg0: 2,
                                                                 arg1: 0,
                                                                 payload: signature)))
                    if tokenCount > 8 {
                        throw ADBError.handshake("手机反复要求授权但没有放行。请到手机「开发者选项」里删除本机的授权记录，再点一次「允许」。")
                    }
                }

            case ADBWire.stls:
                throw ADBError.handshake("设备要求 TLS 配对（Android 11+ 无线调试）。请先用电脑执行一次 adb tcpip 5555，再连 5555 端口。")

            default:
                continue
            }
        }
    }

    private func readMessage() throws -> ADBMessage? {
        guard let header = try sock.readExact(24), header.count == 24 else { return nil }
        let command = ADBWire.readU32(header, 0)
        let arg0 = ADBWire.readU32(header, 4)
        let arg1 = ADBWire.readU32(header, 8)
        let length = Int(ADBWire.readU32(header, 12))

        var payload = Data()
        if length > 0 {
            guard let body = try sock.readExact(length), body.count == length else { return nil }
            payload = body
        }
        return ADBMessage(command: command, arg0: arg0, arg1: arg1, payload: payload)
    }

    private func startReader() {
        running = true
        readQueue.async { [weak self] in
            guard let self else { return }
            while self.running {
                let message: ADBMessage?
                do {
                    message = try self.readMessage()
                } catch {
                    break
                }
                guard let m = message else { break }
                self.stateQueue.async { self.handle(m) }
            }
            self.stateQueue.async { self.shutdownStreams() }
            self.running = false
        }
    }

    func disconnect() {
        running = false
        sock.close()
        stateQueue.async {
            self.shutdownStreams()
        }
    }

    /// 取消正在进行的握手（界面上的“取消”按钮）：直接掐断 socket，让阻塞中的读立刻返回
    func cancelHandshake() {
        sock.close()
    }

    private func shutdownStreams() {
        for (_, stream) in streams {
            if let waiter = stream.openWaiter {
                stream.openWaiter = nil
                waiter.done(ADBError.closed)
            }
            if let waiter = stream.writeWaiter {
                stream.writeWaiter = nil
                waiter.done(ADBError.closed)
            }
            if let reader = stream.readWaiter {
                stream.readWaiter = nil
                reader.resume(returning: nil)
            }
        }
        streams.removeAll()
    }

    // MARK: - 报文分发（始终运行在 stateQueue 上）

    private func handle(_ message: ADBMessage) {
        // 报文语义（与 AOSP adb 一致）：arg0 = 发送方的 local id，arg1 = 对端的 id。
        // 所以设备 → 本机时，本机的 local id 在 arg1 上，用 arg1 找 stream；
        // 设备自己的 id 在 arg0 上。
        switch message.command {
        case ADBWire.okay:
            guard let stream = streams[message.arg1] else { break }
            if message.arg0 != 0 {
                stream.remoteId = message.arg0
            }
            if let waiter = stream.openWaiter {
                stream.openWaiter = nil
                waiter.done(nil)
            } else if let waiter = stream.writeWaiter {
                stream.writeWaiter = nil
                waiter.done(nil)
            }

        case ADBWire.write:
            guard let stream = streams[message.arg1] else {
                // 未知 stream：回 CLSE（arg0 = 本机 id，arg1 = 对端 id）
                send(ADBMessage(command: ADBWire.close, arg0: message.arg1, arg1: message.arg0))
                break
            }
            if message.arg0 != 0 {
                stream.remoteId = message.arg0
            }
            stream.buffer.append(message.payload)

            // 流控：收到数据必须回 OKAY
            send(ADBMessage(command: ADBWire.okay, arg0: stream.localId, arg1: stream.remoteId))

            if let reader = stream.readWaiter, !stream.buffer.isEmpty {
                stream.readWaiter = nil
                let chunk = stream.buffer
                stream.buffer.removeAll(keepingCapacity: true)
                reader.resume(returning: chunk)
            }

        case ADBWire.close, ADBWire.fail:
            guard let stream = streams[message.arg1] else { break }
            if message.command == ADBWire.fail {
                // 把设备给的失败原因当输出交给调用方，避免只看到空结果
                let reason = ADBWire.cString(message.payload)
                let text = reason.isEmpty ? "设备拒绝了该请求" : "设备拒绝：" + reason
                stream.buffer.append(Data((text + "\n").utf8))
            }
            stream.peerClosed = true
            if !stream.localClosed {
                stream.localClosed = true
                send(ADBMessage(command: ADBWire.close,
                                arg0: stream.localId,
                                arg1: stream.remoteId))
            }
            if let reader = stream.readWaiter {
                stream.readWaiter = nil
                if stream.buffer.isEmpty {
                    reader.resume(returning: nil)
                } else {
                    let chunk = stream.buffer
                    stream.buffer.removeAll(keepingCapacity: true)
                    reader.resume(returning: chunk)
                }
            }
            if let waiter = stream.writeWaiter {
                stream.writeWaiter = nil
                waiter.done(ADBError.closed)
            }
            if let waiter = stream.openWaiter {
                stream.openWaiter = nil
                waiter.done(ADBError.closed)
            }
            streams.removeValue(forKey: stream.localId)

        case ADBWire.open:
            // 设备主动发起的流（如 reverse 转发），本工具不支持，直接关掉
            send(ADBMessage(command: ADBWire.close, arg0: 0, arg1: message.arg0))

        default:
            break
        }
    }

    private func send(_ message: ADBMessage) {
        sendLock.lock()
        defer { sendLock.unlock() }
        try? sock.writeAll(ADBWire.encode(message))
    }

    private func sendThrowing(_ message: ADBMessage) throws {
        sendLock.lock()
        defer { sendLock.unlock() }
        try sock.writeAll(ADBWire.encode(message))
    }

    // MARK: - stream API

    func open(service: String) async throws -> ADBStream {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ADBStream, Error>) in
            stateQueue.async {
                guard self.running else {
                    continuation.resume(throwing: ADBError.closed)
                    return
                }

                let id = self.nextLocalId
                self.nextLocalId = self.nextLocalId &+ 1
                let stream = ADBStream(localId: id)
                self.streams[id] = stream

                stream.tokenCounter += 1
                let token = stream.tokenCounter

                stream.openWaiter = (token, { error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: stream)
                    }
                })

                do {
                    try self.sendThrowing(ADBMessage(command: ADBWire.open,
                                                     arg0: id,
                                                     arg1: 0,
                                                     payload: Data((service + "\u{0}").utf8)))
                } catch {
                    stream.openWaiter = nil
                    self.streams.removeValue(forKey: id)
                    continuation.resume(throwing: error)
                    return
                }

                self.stateQueue.asyncAfter(deadline: .now() + 25) {
                    if let waiter = stream.openWaiter, waiter.token == token {
                        stream.openWaiter = nil
                        self.streams.removeValue(forKey: stream.localId)
                        waiter.done(ADBError.timeout)
                    }
                }
            }
        }
    }

    func read(_ stream: ADBStream) async -> Data? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            stateQueue.async {
                if !stream.buffer.isEmpty {
                    let chunk = stream.buffer
                    stream.buffer.removeAll(keepingCapacity: true)
                    continuation.resume(returning: chunk)
                    return
                }
                if stream.peerClosed || stream.localClosed {
                    continuation.resume(returning: nil)
                    return
                }
                stream.readWaiter = continuation
            }
        }
    }

    func write(_ stream: ADBStream, _ data: Data) async throws {
        guard !data.isEmpty else { return }
        // 单包上限取双方协商值，再保守压到 64KB，避免个别 adbd 缓冲异常
        let chunkSize = min(Int(maxPayload), 64 * 1024)
        var offset = 0
        while offset < data.count {
            let end = min(offset + chunkSize, data.count)
            try await sendChunk(stream, data.subdata(in: offset..<end))
            offset = end
        }
    }

    private func sendChunk(_ stream: ADBStream, _ chunk: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            stateQueue.async {
                if stream.peerClosed || stream.localClosed {
                    continuation.resume(throwing: ADBError.closed)
                    return
                }

                stream.tokenCounter += 1
                let token = stream.tokenCounter

                stream.writeWaiter = (token, { error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                })

                do {
                    try self.sendThrowing(ADBMessage(command: ADBWire.write,
                                                     arg0: stream.localId,
                                                     arg1: stream.remoteId,
                                                     payload: chunk))
                } catch {
                    stream.writeWaiter = nil
                    continuation.resume(throwing: error)
                    return
                }

                self.stateQueue.asyncAfter(deadline: .now() + 45) {
                    if let waiter = stream.writeWaiter, waiter.token == token {
                        stream.writeWaiter = nil
                        waiter.done(ADBError.timeout)
                    }
                }
            }
        }
    }

    /// 到点强制关流：用于 terminal 里跑 logcat 这种不会自己结束的命令
    func closeAfter(_ stream: ADBStream, seconds: Double) {
        stateQueue.asyncAfter(deadline: .now() + seconds) {
            guard self.streams[stream.localId] != nil else { return }
            stream.timedOut = true
            self.close(stream)
        }
    }

    func close(_ stream: ADBStream) {
        stateQueue.async {
            guard !stream.localClosed else { return }
            stream.localClosed = true
            self.streams.removeValue(forKey: stream.localId)
            if let reader = stream.readWaiter {
                stream.readWaiter = nil
                reader.resume(returning: nil)
            }
            self.send(ADBMessage(command: ADBWire.close,
                                 arg0: stream.localId,
                                 arg1: stream.remoteId))
        }
    }
}
