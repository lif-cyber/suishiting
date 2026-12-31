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

    /// 三种握手顺序，自动轮流试（甲壳虫能连的机器，这三条里必有一条通）
    enum HandshakeStrategy: Int, CaseIterable {
        case standard      // 标准：先签名 → 再交公钥（电脑上的 adb 就是这个）
        case pubkeyFirst   // 先交公钥：部分车机只在收公钥时才弹授权框
        case signOnly      // 只签名、不交公钥：设备已经信任这把钥匙时最省事

        var title: String {
            switch self {
            case .standard: return "标准顺序（先签名再交公钥）"
            case .pubkeyFirst: return "先交公钥"
            case .signOnly: return "只签名"
            }
        }
    }

    func connect(host: String, port: UInt16) async throws {
        disconnect()
        cancelled = false

        let text = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                var lastError: Error = ADBError.handshake("握手失败")

                // 只走 AOSP 标准顺序（与电脑上的 adb、与甲壳虫完全一致）；
                // 之前的三种顺序轮换只是在掩盖问题，会让日志和弹窗乱成一片。
                for strategy in [HandshakeStrategy.standard] {
                    if self.cancelled { break }
                    // 每种顺序最多两轮：第 1 轮回合可能只是"提交了授权没续话"，
                    // 第 2 轮用同一把钥匙重连，设备认得就直接 CNXN。
                    for round in 1...2 {
                        if self.cancelled { break }
                        self.trace?("[strategy] 第 \(round) 轮：\(strategy.title)")
                        self.authProgress?("第 \(round) 轮：\(strategy.title)…")
                        do {
                            let banner = try self.handshake(host: host, port: port, strategy: strategy)
                            continuation.resume(returning: banner)
                            return
                        } catch {
                            lastError = error
                            if case ADBError.authSilent = error {
                                self.trace?("[strategy] 授权已提交但设备没续话，1 秒后用同一把钥匙重连…")
                                self.sock.close()
                                Thread.sleep(forTimeInterval: 1.0)
                                continue
                            }
                            self.trace?("[strategy] 失败：\(error.localizedDescription)")
                            self.sock.close()
                            if case ADBError.network = error { break }
                            break
                        }
                    }
                    if self.cancelled { break }
                    if case ADBError.network = lastError { break }
                    continue
                }

                continuation.resume(throwing: lastError)
                return
            }
        }

        banner = text
        startReader()
    }

    /// 握手阶段的进度回调（在后台线程调用），用来把“正在等手机授权”这类状态传给界面
    var authProgress: ((String) -> Void)?

    /// 诊断日志（在后台线程调用）：每条报文一行，出问题时直接看/复制
    var trace: ((String) -> Void)?

    /// 公钥已经交给设备（授权框这一刻出现）：界面据此显示"我已点允许，立即重连"
    var onAwaitingApproval: (() -> Void)?

    /// 兼容模式：第一个 token 就直接交公钥（标准 adb 是先签名再交公钥）。
    /// 有些车机固件只在收到公钥时才弹授权框，签名那轮它会直接丢掉。
    var pubkeyFirst = false

    private func handshake(host: String, port: UInt16, strategy: HandshakeStrategy) throws -> String {
        silentBail = false
        signatureCursor = 0
        trace?("[conn] 连接 \(host):\(port)")
        try sock.connect(host: host, port: port, timeout: 10)

        // 握手阶段必须用**阻塞读**。
        // 以前用 3 秒短超时轮询，读到半个报文头就超时，那半个头被丢掉 → 后面报文全部错位
        // → 设备看起来"反复弹授权、点了允许也没用"。这里改成阻塞读 + 看门狗兜底。
        sock.setReadTimeout(0)

        let budget: TimeInterval = 130
        var done = false
        let stateLock = NSLock()

        let watchdog = DispatchWorkItem { [weak self] in
            stateLock.lock()
            let finished = done
            stateLock.unlock()
            if !finished {
                self?.trace?("[\(ADBTrace.stamp())] [conn] 看门狗：\(Int(budget))s 还没完成，主动断开")
                self?.sock.close()
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + budget, execute: watchdog)
        defer { watchdog.cancel() }

        func markDone() {
            stateLock.lock()
            done = true
            stateLock.unlock()
        }

        // 进度提示：设备长时间沉默时，定期把"还在等"这件事推给界面
        var waitingSince = Date()
        var publicKeySent = false
        let hintTimer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        hintTimer.schedule(deadline: .now() + 3, repeating: 3)
        hintTimer.setEventHandler { [weak self] in
            guard let self else { return }
            let waited = Int(Date().timeIntervalSince(waitingSince))
            stateLock.lock()
            let sent = publicKeySent
            stateLock.unlock()
            if self.cancelRequested { return }
            if sent && waited >= 30 {
                // 很多车机点了"允许"只把 key 写进授权库，不会接着把这条连接走完。
                // 所以给他 120 秒慢慢点，然后断开交给上层重连。
                self.silentBail = true
                self.trace?("[\(ADBTrace.stamp())] [conn] 交公钥后 \(waited)s 仍无回应：断开，交给上层重连")
                self.sock.close()
                return
            }
            if waited >= 12 {
                self.authProgressIfNeeded(waited: waited, publicKeySent: sent)
            }
        }
        hintTimer.resume()
        defer { hintTimer.cancel() }

        let features = Data("host::features=cmd,stat_v2\u{0}".utf8)
        let cnxnMessage = ADBMessage(command: ADBWire.cnxn,
                                     arg0: ADBWire.version,
                                     arg1: ADBWire.localMaxPayload,
                                     payload: features)
        try sock.writeAll(ADBWire.encode(cnxnMessage))
        trace?(ADBTrace.describe(cnxnMessage, arrow: "→"))

        // AOSP 的标准授权顺序（不额外补发任何东西，跟电脑上的 adb 完全一致）：
        //   第 1 个 token → 用本机私钥签名 AUTH(2)
        //   第 2 个 token → 设备不认这把钥匙，交公钥 AUTH(3)，此时手机弹授权框
        //   之后的 token   → 用最新 token 再签一次 AUTH(2)（用户点了允许就会走到这）
        //   设备放行      → 回 CNXN，握手结束
        var tokenCount = 0
        var lastToken: Data?
        var sawAdbMessage = false

        while true {
            let message: ADBMessage?
            do {
                message = try readMessage()
            } catch {
                if let adbError = error as? ADBError {
                    if silentBail || publicKeySent {
                        throw ADBError.authSilent
                    }
                    if case ADBError.timeout = adbError {
                        throw ADBError.handshake("设备 60 秒没有回应。请确认设备上已执行过 adb tcpip 5555，且没有被别的设备占用调试连接。")
                    }
                }
                throw error
            }

            guard let message else {
                if silentBail || publicKeySent {
                    throw ADBError.authSilent
                }
                throw ADBError.network("设备关闭了连接")
            }

            trace?(ADBTrace.describe(message, arrow: "←"))
            waitingSince = Date()

            switch message.command {
            case ADBWire.cnxn:
                remoteMaxPayload = message.arg1 == 0 ? 4096 : message.arg1
                markDone()
                return ADBWire.cString(message.payload)

            case ADBWire.auth:
                // 设备正常不会给我们发 2/3；发了就是杂音，忽略
                guard message.arg0 != 2 && message.arg0 != 3 else { continue }
                sawAdbMessage = true
                guard message.payload.count >= 20 else { continue }

                let previousToken = lastToken
                lastToken = message.payload
                tokenCount += 1

                if tokenCount == 1 {
                    if strategy == .pubkeyFirst {
                        authProgress?("先把公钥交给设备，等它弹授权框…")
                        try sendPublicKey()
                        publicKeySent = true
                    } else {
                        authProgress?("正在用本机密钥签名…")
                        try sendSignature(for: message.payload)
                        authProgress?("等待手机弹出「允许 USB 调试」…")
                    }
                } else if strategy == .signOnly {
                    authProgress?("只签名模式：继续用最新 token 签名…")
                    try sendSignature(for: message.payload)
                    if tokenCount > 4 {
                        throw ADBError.handshake("设备不认这把钥匙（只签名模式 4 次后被拒）。换下一种连接方式。")
                    }
                } else if tokenCount == 2 && !publicKeySent {
                    // 设备第一次见这把钥匙 → 交公钥，手机弹授权框
                    authProgress?("等待手机授权：请在手机上点「允许」/「一律允许」")
                    try sendPublicKey()
                    publicKeySent = true
                    self.onAwaitingApproval?()
                } else {
                    // 用户点了允许，或上一次签名没被接受：对最新 token 再签一次
                    authProgress?("已收到设备回应，正在完成握手…")
                    try sendSignature(for: message.payload)
                    if tokenCount > 16 {
                        let rotating = (previousToken != nil && previousToken != message.payload)
                        throw ADBError.handshake(rotating
                            ? "四种签名方式全被车机拒了，它一直在换新 token 要求重新授权。说明这台车机的 adbd 不接受我们这把钥匙，问题在车机侧授权库。"
                            : "车机反复要求授权但没有放行，问题在车机侧授权库。")
                    }
                }

            case ADBWire.okay:
                // 个别固件在放行后先回一个 OKAY，CNXN 稍后才到：继续等，别当失败
                sawAdbMessage = true
                authProgress?("设备已放行，正在建立会话…")
                trace?("[\(ADBTrace.stamp())] [conn] 收到 OKAY，等 CNXN")

            case ADBWire.stls:
                throw ADBError.handshake("设备要求 TLS 配对（Android 11+ 无线调试）。请先用电脑执行一次 adb tcpip 5555，再连 5555 端口。")

            default:
                if sawAdbMessage { continue }
                throw ADBError.handshake("这台设备在 \(port) 端口上回的不是 ADB 报文（收到 \(ADBTrace.name(message.command))），多半是路由器/网关/别的服务，不是安卓设备。")
            }
        }
    }

    private func sendSignature(for token: Data) throws {
        let candidates = ADBKey.shared.verifiedBlocks(for: token) { [weak self] line in
            self?.trace?("\(ADBTrace.stamp()) \(line)")
        }
        guard !candidates.isEmpty else {
            throw ADBError.authFailed
        }
        signatureCursor += 1
        let pick = candidates[(signatureCursor - 1) % candidates.count]
        let signature = try ADBKey.shared.rawSign(pick.block)
        let message = ADBMessage(command: ADBWire.auth, arg0: 2, arg1: 0, payload: signature)
        try sock.writeAll(ADBWire.encode(message))
        trace?(ADBTrace.describe(message, arrow: "→") + " | 方案\(signatureCursor): \(pick.name)")
        authProgress?("正在尝试第 \(signatureCursor) 种签名方式…（共 \(candidates.count) 种）")
    }

    private func sendPublicKey() throws {
        let publicKey = try ADBKey.shared.publicKeyPayload()
        let message = ADBMessage(command: ADBWire.auth, arg0: 3, arg1: 0, payload: publicKey)
        try sock.writeAll(ADBWire.encode(message))
        trace?(ADBTrace.describe(message, arrow: "→"))
    }

    /// 长时间沉默时给界面一条"还在等"的提示，别让用户以为卡死
    private func authProgressIfNeeded(waited: Int, publicKeySent: Bool = false) {
        let text = publicKeySent
            ? "公钥已经交给设备了，正在等它放行（已 \(waited) 秒）。请在设备屏幕上点「允许 / 一律允许」；点完如果 3 秒内没变绿，就点下面的「我已在设备上点允许，立即重连」。"
            : "还在等设备回应（已 \(waited) 秒）。确认设备上真的执行过 adb tcpip 5555，且没有被别的设备（比如甲壳虫）占用调试连接。"
        trace?("[\(ADBTrace.stamp())] [wait] \(waited)s\(publicKeySent ? "（已交公钥）" : "")")
        authProgress?(text)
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
    private var cancelled = false
    var cancelRequested: Bool { cancelled }
    private var silentBail = false
    private var signatureCursor = 0

    func cancelHandshake() {
        cancelled = true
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
