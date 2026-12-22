import Foundation

extension ADBEngine {

    // MARK: - 基础能力

    /// 执行 shell 命令，返回 stdout + stderr（v1 通道，合并输出）
    /// 默认 20 秒打顶：像 logcat 这种不自己结束的命令不会把界面挂死
    func shell(_ command: String, timeout: Double = 20) async throws -> String {
        let stream = try await open(service: "shell:" + command)
        closeAfter(stream, seconds: timeout)
        var output = Data()
        while let chunk = await read(stream) {
            output.append(chunk)
            if output.count > 8 * 1024 * 1024 { break }
        }
        close(stream)
        var text = String(decoding: output, as: UTF8.self)
        if stream.timedOut {
            text += "\n[已运行 \(Int(timeout)) 秒，超时强制中断]"
        }
        return text
    }

    /// 执行命令并把流当作双向管道用（安装 APK 靠这个）
    func exec(_ command: String, timeout: Double = 60) async throws -> String {
        let stream = try await open(service: "exec:" + command)
        closeAfter(stream, seconds: timeout)
        var output = Data()
        while let chunk = await read(stream) {
            output.append(chunk)
            if output.count > 8 * 1024 * 1024 { break }
        }
        close(stream)
        return String(decoding: output, as: UTF8.self)
    }

    // MARK: - 应用列表

    func listPackages(includeSystem: Bool = false) async throws -> [(package: String, versionCode: String)] {
        let filter = includeSystem ? "" : " -3"
        var text = try await shell("cmd package list packages\(filter) --show-versioncode")

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.contains("Unknown command") || trimmed.contains("Error") {
            text = try await shell("pm list packages\(filter)")
        }

        var result: [(package: String, versionCode: String)] = []
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("package:") else { continue }
            var package = String(line.dropFirst("package:".count))
            var version = ""
            if let range = package.range(of: " versionCode:") {
                version = String(package[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                package = String(package[..<range.lowerBound])
            }
            if package.isEmpty { continue }
            result.append((package: package, versionCode: version))
        }

        if result.isEmpty {
            throw ADBError.device("没有读到应用列表：请确认设备已授权调试")
        }
        return result.sorted { $0.package < $1.package }
    }

    // MARK: - 应用详情

    func detail(of package: String) async throws -> AppDetailInfo {
        let dump = try await shell("dumpsys package " + package)
        let pathText = try await shell("pm path " + package)

        var info = AppDetailInfo(packageName: package)

        for raw in dump.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("versionName=") {
                info.versionName = String(line.dropFirst("versionName=".count))
            } else if line.hasPrefix("versionCode=") {
                let rest = String(line.dropFirst("versionCode=".count))
                let parts = rest.split(separator: " ")
                if let first = parts.first { info.versionCode = String(first) }
                for part in parts where part.hasPrefix("minSdk=") {
                    info.minSdk = String(part.dropFirst("minSdk=".count))
                }
                for part in parts where part.hasPrefix("targetSdk=") {
                    info.targetSdk = String(part.dropFirst("targetSdk=".count))
                }
            } else if line.hasPrefix("targetSdk=") {
                info.targetSdk = String(line.dropFirst("targetSdk=".count))
            } else if line.hasPrefix("minSdk=") {
                info.minSdk = String(line.dropFirst("minSdk=".count))
            } else if line.hasPrefix("firstInstallTime=") {
                info.firstInstall = String(line.dropFirst("firstInstallTime=".count))
            } else if line.hasPrefix("lastUpdateTime=") {
                info.lastUpdate = String(line.dropFirst("lastUpdateTime=".count))
            } else if line.hasPrefix("codePath=") {
                info.codePath = String(line.dropFirst("codePath=".count))
            } else if line.hasPrefix("dataDir=") {
                info.dataDir = String(line.dropFirst("dataDir=".count))
            } else if line.hasPrefix("installerPackageName=") {
                info.installer = String(line.dropFirst("installerPackageName=".count))
            }
        }

        for raw in pathText.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("package:") {
                let p = String(line.dropFirst("package:".count))
                info.apkPath = p
                break
            }
        }

        return info
    }

    // MARK: - 打开 / 停止 / 卸载

    func launch(package: String) async throws -> String {
        var component = ""
        let resolved = try await shell("cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.LAUNCHER " + package)
        for raw in resolved.split(separator: "\n").reversed() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.contains("/") && !line.contains("No activity") && !line.contains("priority=") {
                component = line
                break
            }
        }

        if !component.isEmpty {
            let output = try await shell("am start -n " + component)
            let failed = output.contains("Error") || output.contains("Exception") || output.contains("does not exist")
            if !failed {
                return "已打开：" + component
            }
        }

        let fallback = try await shell("monkey -p " + package + " -c android.intent.category.LAUNCHER 1")
        if fallback.contains("No activities found") {
            throw ADBError.device("该应用没有可启动的桌面入口")
        }
        if fallback.contains("aborted") {
            throw ADBError.device(fallback.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return "已打开（monkey）"
    }

    func forceStop(_ package: String) async throws -> String {
        let output = try await shell("am force-stop " + package)
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "已强制停止" : text
    }

    func uninstall(_ package: String) async throws -> String {
        let output = try await shell("pm uninstall " + package)
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains("Success") { return "已卸载" }
        if text.isEmpty { return "已发送卸载请求" }
        throw ADBError.device(text)
    }

    // MARK: - 安装 APK

    /// 流式安装：把 APK 字节直接写进 `cmd package install -S <字节数>` 的 stdin
    /// 老系统没有 `cmd` 时，自动退回 `pm install -S`
    func install(apk url: URL, progress: @escaping (Double) -> Void) async throws -> String {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw ADBError.device("APK 读取失败：\(error.localizedDescription)")
        }
        guard data.count > 0 else {
            throw ADBError.device("APK 读取失败：文件为空")
        }
        guard data.count > 4, data[0] == 0x50, data[1] == 0x4B else {
            throw ADBError.device("这不是有效的 APK 文件（应为 zip 结构）")
        }

        let size = data.count
        let services = [
            "exec:cmd package install -r -t -S \(size)",
            "exec:pm install -r -t -S \(size)"
        ]

        var lastError: Error = ADBError.device("安装失败")
        for service in services {
            var stream: ADBStream
            do {
                stream = try await open(service: service)
                closeAfter(stream, seconds: 600)
            } catch {
                lastError = error
                continue
            }

            do {
                var offset = 0
                let chunkSize = 256 * 1024
                while offset < size {
                    let end = min(offset + chunkSize, size)
                    try await write(stream, data.subdata(in: offset..<end))
                    offset = end
                    progress(Double(offset) / Double(size))
                }

                var output = Data()
                while let chunk = await read(stream) {
                    output.append(chunk)
                }
                close(stream)

                let text = String(decoding: output, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)

                if text.contains("Success") { return "安装成功" }
                if text.contains("Unknown command") || text.contains("Can't find service") {
                    lastError = ADBError.device(text)
                    continue   // 换下一种安装方式
                }
                if text.contains("INSTALL_FAILED") || text.contains("Failure [") {
                    throw ADBError.device(Self.humanReadableInstallError(text))
                }
                if text.isEmpty { return "安装流程结束（设备无回显，请在手机上确认已安装）" }
                return text
            } catch {
                close(stream)
                lastError = error
            }
        }
        throw lastError
    }

    /// 把 pm 的报错翻译成看得懂的话
    static func humanReadableInstallError(_ raw: String) -> String {
        let map: [(String, String)] = [
            ("INSTALL_FAILED_ALREADY_EXISTS", "已存在同包名应用，且不允许覆盖安装"),
            ("INSTALL_FAILED_VERSION_DOWNGRADE", "设备上已装更高版本，无法降级安装"),
            ("INSTALL_FAILED_UPDATE_INCOMPATIBLE", "签名不一致：设备上的同包名应用不是同一签名，需先卸载"),
            ("INSTALL_FAILED_INSUFFICIENT_STORAGE", "设备存储空间不足"),
            ("INSTALL_FAILED_INVALID_APK", "APK 文件损坏或结构不合法"),
            ("INSTALL_FAILED_OLDER_SDK", "APK 要求的最低系统版本高于本机"),
            ("INSTALL_FAILED_TEST_ONLY", "该 APK 是 testOnly 包，已尝试加 -t，仍失败请重打包"),
            ("INSTALL_FAILED_USER_RESTRICTED", "手机端禁止了通过 USB 安装，请到开发者选项里允许"),
            ("INSTALL_FAILED_ABORTED", "手机端取消了安装")
        ]
        for (key, value) in map where raw.contains(key) {
            return value
        }
        return raw
    }

    /// 设备型号等信息，连接成功后显示在连接页
    func deviceSummary() async throws -> String {
        let model = try await shell("getprop ro.product.model")
        let brand = try await shell("getprop ro.product.brand")
        let version = try await shell("getprop ro.build.version.release")
        let sdk = try await shell("getprop ro.build.version.sdk")
        let clean = { (s: String) -> String in
            s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return "\(clean(brand)) \(clean(model)) · Android \(clean(version)) (API \(clean(sdk)))"
    }

    /// 连接页用的一整套设备信息
    func deviceDetail() async throws -> DeviceDetailInfo {
        var info = DeviceDetailInfo()
        let clean: (String) -> String = { $0.trimmingCharacters(in: .whitespacesAndNewlines) }

        info.brand = clean(try await shell("getprop ro.product.brand"))
        info.model = clean(try await shell("getprop ro.product.model"))
        info.android = clean(try await shell("getprop ro.build.version.release"))
        info.sdk = clean(try await shell("getprop ro.build.version.sdk"))
        info.cpuAbi = clean(try await shell("getprop ro.product.cpu.abi"))

        let sizeText = try await shell("wm size")
        for line in sizeText.split(separator: "\n") {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.contains("Physical size:") {
                info.resolution = text.replacingOccurrences(of: "Physical size:", with: "").trimmingCharacters(in: .whitespaces)
                break
            }
        }
        if info.resolution == "-" {
            let override = sizeText.split(separator: "\n").last.map(String.init) ?? ""
            if override.contains("x") { info.resolution = override }
        }

        let disk = try await shell("df -h /data")
        let lines = disk.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        if let last = lines.last, last.contains("%") {
            let cols = last.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            if cols.count >= 4 {
                info.storage = "\(cols[2]) 已用 / \(cols[1]) 共"
            }
        }
        if info.storage == "-" {
            let fallback = try await shell("df -h /data | tail -1")
            info.storage = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        return info
    }

    // MARK: - 详情页增强操作

    /// APK 文件大小，例如 "23.4 MB"
    func apkSize(path: String) async throws -> String {
        guard !path.isEmpty, path != "-" else { return "-" }
        let text = try await shell("ls -l " + path)
        guard let line = text.split(separator: "\n").first else { return "-" }
        let cols = line.split(separator: " ", omittingEmptySubsequences: true)
        if cols.count >= 5, let bytes = Double(cols[4]) {
            let mb = bytes / 1024 / 1024
            if mb >= 1 { return String(format: "%.1f MB", mb) }
            return String(format: "%.0f KB", bytes / 1024)
        }
        return "-"
    }

    /// 清除应用数据（相当于删除 /data/data 里的内容，但保留应用）
    func clearData(_ package: String) async throws -> String {
        let output = try await shell("pm clear " + package)
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains("Success") || text.contains("success") { return "已清除应用数据" }
        if text.isEmpty { return "已发送清除请求" }
        throw ADBError.device(text)
    }

    /// 禁用 / 启用应用（冻结），不需要 root
    func setEnabled(_ package: String, enabled: Bool) async throws -> String {
        let action = enabled ? "enable" : "disable-user"
        let output = try await shell("pm \(action) --user 0 " + package)
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains("new state") {
            return enabled ? "已启用" : "已禁用（冻结）"
        }
        if text.contains("Exception") || text.contains("Error") || text.contains("Failure") {
            throw ADBError.device(text)
        }
        return enabled ? "已启用" : "已禁用（冻结）"
    }

    /// 把设备上的 APK 拉下来（用 exec 通道，避免 shell 的换行转换把二进制弄坏）
    func pullAPK(package: String, path: String, destination: URL) async throws -> URL {
        guard !path.isEmpty, path != "-" else {
            throw ADBError.device("拿不到 APK 路径")
        }
        let stream = try await open(service: "exec:cat " + path)
        closeAfter(stream, seconds: 180)

        var data = Data()
        while let chunk = await read(stream) {
            data.append(chunk)
            if data.count > 512 * 1024 * 1024 { break }
        }
        close(stream)

        guard data.count > 4, data[0] == 0x50, data[1] == 0x4B else {
            throw ADBError.device("拉取到的内容不是 APK（可能没有读取权限）")
        }

        let url = destination.appendingPathComponent("\(package).apk")
        try? FileManager.default.removeItem(at: url)
        try data.write(to: url, options: .atomic)
        return url
    }
}
