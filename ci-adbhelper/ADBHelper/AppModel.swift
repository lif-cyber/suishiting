import Foundation
import Combine

final class AppModel: ObservableObject {

    enum ConnState: Equatable {
        case idle
        case connecting
        case connected
        case failed(String)
    }

    @Published var connState: ConnState = .idle
    @Published var connectingHint: String = ""
    @Published var connectingSeconds: Int = 0
    @Published var awaitingApproval: Bool = false
    @Published var myPublicKeyText: String = ""
    @Published var pubkeyStyle: ADBKey.PubKeyStyle = .withHost {
        didSet {
            ADBKey.pubKeyStyle = pubkeyStyle
            UserDefaults.standard.set(pubkeyStyle.rawValue, forKey: "adbhelper.pubkeyStyle")
            appendTrace("[user] 公钥交付方式切换为：\(pubkeyStyle.title)")
        }
    }
    @Published var compatPubkeyFirst: Bool = UserDefaults.standard.bool(forKey: "compatPubkeyFirst") {
        didSet { UserDefaults.standard.set(compatPubkeyFirst, forKey: "compatPubkeyFirst") }
    }
    private var connectTimer: Timer?
    @Published var deviceSummary: String = ""
    @Published var apps: [AppEntry] = []
    @Published var loadingApps = false
    @Published var installProgress: Double?
    @Published var installingName: String = ""
    @Published var toast: String?
    @Published var terminalLines: [TerminalLine] = []
    @Published var includeSystemApps = false
    @Published var scanning = false
    @Published var scanResults: [LANScanner.Hit] = []
    @Published var scanMessage: String = ""
    @Published var runningCommand = false
    @Published var commandHistory: [String] = []
    @Published var deviceDetail: DeviceDetailInfo?
    @Published var connectionHistory: [ConnectionRecord] = []
    @Published var favoriteCommands: [String] = []
    @Published var traceLines: [String] = []

    let engine = ADBEngine()

    private var customNames: [String: String] = [:]
    private let customNamesKey = "customAppNames"
    private let historyKey = "commandHistory"
    private let connHistoryKey = "connectionHistory"
    private let favoriteKey = "favoriteCommands"

    init() {
        let saved = UserDefaults.standard.integer(forKey: "adbhelper.pubkeyStyle")
        pubkeyStyle = ADBKey.PubKeyStyle(rawValue: saved) ?? .withHost
        ADBKey.pubKeyStyle = pubkeyStyle
        engine.trace = { [weak self] line in
            DispatchQueue.main.async { self?.appendTrace(line) }
        }
        if let stored = UserDefaults.standard.dictionary(forKey: customNamesKey) as? [String: String] {
            customNames = stored
        }
        if let storedHistory = UserDefaults.standard.stringArray(forKey: historyKey) {
            commandHistory = storedHistory
        }
        if let storedFavorites = UserDefaults.standard.stringArray(forKey: favoriteKey) {
            favoriteCommands = storedFavorites
        }
        if let data = UserDefaults.standard.data(forKey: connHistoryKey),
           let decoded = try? JSONDecoder().decode([ConnectionRecord].self, from: data) {
            connectionHistory = decoded
        }
    }

    var isConnected: Bool {
        connState == .connected
    }

    // MARK: - 显示名

    func displayName(for package: String) -> String {
        if let custom = customNames[package], !custom.isEmpty {
            return custom
        }
        if let mapped = AppNameMap.name(for: package) {
            return mapped
        }
        return package
    }

    func rename(_ package: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            customNames.removeValue(forKey: package)
        } else {
            customNames[package] = trimmed
        }
        UserDefaults.standard.set(customNames, forKey: customNamesKey)

        apps = apps.map { entry -> AppEntry in
            var copy = entry
            copy.name = displayName(for: entry.packageName)
            return copy
        }
        sortAppsInPlace()
    }

    private func sortAppsInPlace() {
        apps.sort { a, b in
            let result = a.name.localizedStandardCompare(b.name)
            if result == .orderedSame {
                return a.packageName < b.packageName
            }
            return result == .orderedAscending
        }
    }

    // MARK: - 连接

    private var connectSession = 0

    func connect(host: String, port: UInt16) {
        UserDefaults.standard.set(host, forKey: "lastHost")
        UserDefaults.standard.set(String(port), forKey: "lastPort")

        connectSession += 1
        let session = connectSession

        engine.pubkeyFirst = self.compatPubkeyFirst

        DispatchQueue.main.async {
            self.connState = .connecting
            self.connectingHint = self.compatPubkeyFirst
                ? "兼容模式：正在连接 \(host):\(port)…"
                : "正在连接 \(host):\(port)…"
            self.deviceSummary = ""
            self.connectingSeconds = 0
            self.connectTimer?.invalidate()
            self.connectTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                if self.connState == .connecting {
                    self.connectingSeconds += 1
                } else {
                    self.connectTimer?.invalidate()
                    self.connectTimer = nil
                }
            }
        }

        engine.onAwaitingApproval = { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.connectSession == session else { return }
                self.awaitingApproval = true
            }
        }

        engine.authProgress = { [weak self] text in
            DispatchQueue.main.async {
                guard let self, self.connState == .connecting, self.connectSession == session else { return }
                self.connectingHint = text
            }
        }

        Task {
            do {
                try await engine.connect(host: host, port: port)
                let summary = (try? await engine.deviceSummary()) ?? ""
                let detail = try? await engine.deviceDetail()
                DispatchQueue.main.async {
                    guard self.connectSession == session else { return }
                    self.connState = .connected
                    self.connectingHint = ""
                    self.awaitingApproval = false
                    self.deviceSummary = summary
                    self.deviceDetail = detail
                }
                rememberConnection(host: host, port: port, summary: detail?.summary ?? summary)
                await refreshApps()
            } catch {
                let raw = error.localizedDescription
                // Android 11+ 的「无线调试」端口（随机五位数）+ TLS 配对，连上去会被 RST，
                // 报出来是「读取失败（errno 54）」，很容易被误当成网络问题。
                let looksLikeWirelessDebugPort = port != 5555 && (raw.contains("errno 54")
                                                                  || raw.contains("读取失败")
                                                                  || raw.contains("连接在中途被关闭"))
                let message = looksLikeWirelessDebugPort
                    ? "\(host):\(port) 是 Android 11+ 的「无线调试」端口：要 6 位配对码 + TLS 加密，不是老式 5555 明文 ADB。两种解法：①平板上用数据线连电脑，跑一次 adb tcpip 5555，然后这里端口填 5555；②先用电脑 adb pair 配对后再用电脑操作。"
                    : raw
                self.appendTrace("[error] \(raw)")
                DispatchQueue.main.async {
                    // 用户自己点了取消，就别再报一个吓人的失败
                    guard self.connectSession == session else { return }
                    self.connState = .failed(message)
                    self.connectingHint = ""
                    self.awaitingApproval = false
                }
            }
        }
    }

    /// 连接卡住时用户可以主动中断（老的版本只能杀掉 App）
    func cancelConnect() {
        connectSession += 1
        connectTimer?.invalidate()
        connectTimer = nil
        engine.cancelHandshake()
        DispatchQueue.main.async {
            self.connState = .idle
            self.connectingHint = ""
            self.awaitingApproval = false
        }
    }

    /// 读出本机公钥行（base64 + user@host），用于跟车机 adb_keys 里的记录核对
    func loadMyPublicKey() {
        do {
            let payload = try ADBKey.shared.publicKeyPayload()
            myPublicKeyText = String(data: payload, encoding: .utf8)?
                .trimmingCharacters(in: CharacterSet(charactersIn: "\u{0}")) ?? ""
        } catch {
            myPublicKeyText = "读取失败：\(error.localizedDescription)"
        }
    }

    /// 用户说"我已经在设备上点了允许"：立刻断开当前连接、用同一把钥匙重连一次
    func retryAfterApproval(host: String, port: UInt16) {
        appendTrace("[user] 用户确认已点允许，立即重连")
        awaitingApproval = false
        engine.cancelHandshake()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            self.connect(host: host, port: port)
        }
    }

    private func rememberConnection(host: String, port: UInt16, summary: String) {
        var list = connectionHistory.filter { !($0.host == host && $0.port == port) }
        list.insert(ConnectionRecord(host: host,
                                     port: port,
                                     summary: summary.isEmpty ? "未识别设备" : summary,
                                     lastTime: Date()),
                    at: 0)
        if list.count > 6 { list = Array(list.prefix(6)) }
        connectionHistory = list
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: connHistoryKey)
        }
    }

    func removeConnection(_ record: ConnectionRecord) {
        connectionHistory.removeAll { $0.id == record.id }
        if let data = try? JSONEncoder().encode(connectionHistory) {
            UserDefaults.standard.set(data, forKey: connHistoryKey)
        }
    }

    // MARK: - 命令收藏

    func isFavorite(_ command: String) -> Bool {
        favoriteCommands.contains(command)
    }

    func toggleFavorite(_ command: String) {
        let cmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        if let index = favoriteCommands.firstIndex(of: cmd) {
            favoriteCommands.remove(at: index)
        } else {
            favoriteCommands.insert(cmd, at: 0)
        }
        UserDefaults.standard.set(favoriteCommands, forKey: favoriteKey)
    }

    func disconnect() {
        engine.disconnect()
        DispatchQueue.main.async {
            self.connState = .idle
            self.deviceSummary = ""
            self.deviceDetail = nil
            self.apps = []
            self.installProgress = nil
        }
    }

    // MARK: - 局域网扫描

    /// 当前本机所在网段（只认 iPhone 自己的 Wi-Fi / 热点网卡，绝不看输入框里的旧 IP）
    @Published var networkPrefix: String = LANScanner.localPrefix() ?? ""

    func refreshNetworkPrefix() {
        networkPrefix = LANScanner.localPrefix() ?? ""
    }

    func scanLAN(port: UInt16 = 5555) {
        guard !scanning else { return }
        scanning = true
        scanResults = []

        // 先刷新网段，让用户一眼看到这次扫的是"当前"网段，不是上次那台设备的网段
        let prefix = LANScanner.localPrefix()
        networkPrefix = prefix ?? ""

        guard let prefix else {
            scanning = false
            scanMessage = "没找到可用的局域网地址：请确认 iPhone 已连 Wi-Fi，或热点已开启并有设备接入"
            return
        }

        scanMessage = "正在扫描 \(LANScanner.describe(prefix: prefix)) 网段的 \(port) 端口…（会逐个敲门，确认是不是真的 ADB）"

        Task {
            let found = await LANScanner.scan(prefix: prefix, port: port)
            DispatchQueue.main.async {
                self.scanning = false
                self.scanResults = found
                let isHotspot = prefix == "172.20.10."
                let adbCount = found.filter { $0.isADB }.count
                if found.isEmpty {
                    self.scanMessage = isHotspot
                        ? "\(prefix)x（iPhone 热点网段）没找到开着 \(port) 端口的主机：确认安卓已连上热点，且之前用电脑执行过 adb tcpip \(port)"
                        : "\(prefix)x 网段没找到开着 \(port) 端口的主机"
                } else if adbCount == 0 {
                    self.scanMessage = "\(prefix)x 有 \(found.count) 台开着 \(port)，但都不是 ADB 服务（多半是路由器/网关）。真正的设备不在这个网段，或者 5555 还没打开"
                } else {
                    self.scanMessage = "\(prefix)x 找到 \(adbCount) 台 ADB 设备，点一下填入"
                }
            }
        }
    }

    func appendTrace(_ line: String) {
        traceLines.append(line)
        if traceLines.count > 1200 {
            traceLines.removeFirst(traceLines.count - 1200)
        }
    }

    func clearTrace() {
        traceLines.removeAll()
    }

    /// Keychain 里的密钥如果是老版本留下来的、或与本机缓存不一致，
    /// 设备会一直"要求授权"却永远不认，这里重新生成一把。
    func resetKey() {
        ADBKey.shared.reset()
        appendTrace("[key] 已清除本机密钥，下次连接会重新弹授权框")
    }

    /// 输入框里的地址跟当前网段对不上时给出提示（不阻止连接，只提醒）
    func staleAddressHint(host: String) -> String? {
        let prefix = LANScanner.localPrefix() ?? networkPrefix
        guard !prefix.isEmpty else { return nil }
        guard let hostPrefix = LANScanner.prefix(of: host) else { return nil }
        guard hostPrefix != prefix else { return nil }
        return "注意：\(host) 在 \(hostPrefix)x 网段，你现在在 \(prefix)x 网段，多半连不上"
    }

    func setIncludeSystem(_ value: Bool) {
        includeSystemApps = value
        Task { await refreshApps(includeSystem: value) }
    }

    // MARK: - 应用列表

    func refreshApps(includeSystem: Bool = false) async {
        DispatchQueue.main.async { self.loadingApps = true }
        do {
            let list = try await engine.listPackages(includeSystem: includeSystem)
            var entries: [AppEntry] = []
            entries.reserveCapacity(list.count)
            for item in list {
                entries.append(AppEntry(packageName: item.package,
                                        versionCode: item.versionCode,
                                        name: displayName(for: item.package)))
            }
            DispatchQueue.main.async {
                self.apps = entries
                self.sortAppsInPlace()
                self.loadingApps = false
            }
        } catch {
            let message = error.localizedDescription
            DispatchQueue.main.async {
                self.loadingApps = false
                self.toast = message
            }
        }
    }

    func loadDetail(_ package: String) async throws -> AppDetailInfo {
        try await engine.detail(of: package)
    }

    // MARK: - 操作

    func open(_ package: String) async throws -> String {
        try await engine.launch(package: package)
    }

    func forceStop(_ package: String) async throws -> String {
        try await engine.forceStop(package)
    }

    func uninstall(_ package: String) async throws -> String {
        try await engine.uninstall(package)
    }

    func clearData(_ package: String) async throws -> String {
        try await engine.clearData(package)
    }

    func setEnabled(_ package: String, enabled: Bool) async throws -> String {
        try await engine.setEnabled(package, enabled: enabled)
    }

    func apkSize(_ path: String) async throws -> String {
        try await engine.apkSize(path: path)
    }

    func exportAPK(package: String, path: String) async throws -> URL {
        try await engine.pullAPK(package: package,
                                 path: path,
                                 destination: FileManager.default.temporaryDirectory)
    }

    // MARK: - 安装

    func install(url: URL, name: String) {
        DispatchQueue.main.async {
            self.installingName = name
            self.installProgress = 0
        }

        Task {
            do {
                let result = try await engine.install(apk: url, progress: { value in
                    DispatchQueue.main.async {
                        self.installProgress = value
                    }
                })
                DispatchQueue.main.async {
                    self.installProgress = nil
                    self.toast = result
                }
                await refreshApps()
            } catch {
                let message = error.localizedDescription
                DispatchQueue.main.async {
                    self.installProgress = nil
                    self.toast = "安装失败：" + message
                }
            }
        }
    }

    // MARK: - 终端

    func run(_ command: String) {
        let cmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty, !runningCommand else { return }

        runningCommand = true
        recordHistory(cmd)

        Task {
            do {
                let output = try await engine.shell(cmd)
                DispatchQueue.main.async {
                    self.runningCommand = false
                    self.terminalLines.append(TerminalLine(command: cmd, output: output, failed: false))
                }
            } catch {
                let message = error.localizedDescription
                DispatchQueue.main.async {
                    self.runningCommand = false
                    self.terminalLines.append(TerminalLine(command: cmd, output: message, failed: true))
                }
            }
        }
    }

    private func recordHistory(_ command: String) {
        var list = commandHistory.filter { $0 != command }
        list.insert(command, at: 0)
        if list.count > 15 { list = Array(list.prefix(15)) }
        commandHistory = list
        UserDefaults.standard.set(list, forKey: historyKey)
    }

    func clearHistory() {
        commandHistory = []
        UserDefaults.standard.removeObject(forKey: historyKey)
    }

    func clearTerminal() {
        terminalLines.removeAll()
    }
}
