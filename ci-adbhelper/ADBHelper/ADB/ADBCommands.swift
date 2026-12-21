import Foundation

extension ADBEngine {

    // MARK: - 基础能力

    /// 执行 shell 命令，返回 stdout + stderr（v1 通道，合并输出）
    func shell(_ command: String) async throws -> String {
        let stream = try await open(service: "shell:" + command)
        var output = Data()
        while let chunk = await read(stream) {
            output.append(chunk)
            if output.count > 8 * 1024 * 1024 { break }
        }
        close(stream)
        return String(decoding: output, as: UTF8.self)
    }

    /// 执行命令并把流当作双向管道用（安装 APK 靠这个）
    func exec(_ command: String) async throws -> String {
        let stream = try await open(service: "exec:" + command)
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
        let resolved = try await shell("cmd package resolve-activity --brief -c android.intent.category.LAUNCHER " + package)
        for raw in resolved.split(separator: "\n").reversed() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.contains("/") && !line.contains("No activity") {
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
    func install(apk url: URL, progress: @escaping (Double) -> Void) async throws -> String {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count > 0 else {
            throw ADBError.device("APK 读取失败：文件为空")
        }

        let size = data.count
        let stream = try await open(service: "exec:cmd package install -r -t -S \(size)")

        var offset = 0
        let chunkSize = 512 * 1024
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

        let text = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains("Success") { return "安装成功" }
        if text.isEmpty { return "安装流程结束（设备无回显）" }
        throw ADBError.device(text)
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
}
