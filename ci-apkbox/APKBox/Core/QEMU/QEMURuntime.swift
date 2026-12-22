import Foundation
import SwiftUI

/// QEMU 引擎的真实接入实现：
/// prepare → 用 QEMUConfig 生成 argv，dlopen QEMU.framework 起 QEMU 线程；
/// install → TCP 连 127.0.0.1:<adbPort>，走 ADB 协议 `pm install -S` 流式装机。
final class QEMURuntime: ObservableObject, AndroidRuntime {

    let name = "QEMU / TCG"
    let detail = "参考 utmapp/UTM 的 sysroot，aarch64 全系统虚拟化"

    @Published var state: EngineState = .idle
    @Published var log: [String] = []
    @Published var installProgress: Double?

    var config = QEMUConfig()
    private var bootedAt: Date?

    private func append(_ line: String) {
        let stamp = Date().formatted(date: .omitted, time: .standard)
        log.append("[\(stamp)] \(line)")
        if log.count > 200 { log.removeFirst(log.count - 200) }
    }

    // MARK: - 启动虚拟机

    func prepare(profile: VMProfile, imagePath: String) async throws {
        if state.isReady, let booted = bootedAt, Date().timeIntervalSince(booted) < 60 * 60 {
            return // 一小时内复用已开机的虚拟机
        }
        state = .preparing("正在启动虚拟机…")

        let installState = QEMUEngine.state()
        append("引擎检测：\(installState.text)")
        guard installState.isReady else {
            state = .failed(RuntimeError.engineNotInstalled.localizedDescription)
            throw RuntimeError.engineNotInstalled
        }
        guard !imagePath.isEmpty, FileManager.default.fileExists(atPath: imagePath) else {
            state = .failed(RuntimeError.imageMissing.localizedDescription)
            throw RuntimeError.imageMissing
        }

        config.cpuCount = profile.cpuCount
        config.memoryMB = profile.memoryMB
        config.adbPort = config.adbPort > 0 ? config.adbPort : 5555

        let bios = QEMUEngine.biosPath()
        append("镜像：\(imagePath)")
        append("命令行：\n" + config.commandPreview(imagePath: imagePath, biosPath: bios))

        try QEMUEngine.start(config: config, imagePath: imagePath, biosPath: bios)
        append("QEMU 已派发，等待 adbd 上线…")

        // 等 adbd：不断尝试 ADB 握手
        let deadline = Date().addingTimeInterval(240)
        var lastError: String = ""
        while Date() < deadline {
            do {
                let client = ADBClient(port: config.adbPort)
                try client.prepareHandshake(timeout: 3)
                let props = try client.shell("getprop ro.build.version.release", timeout: 5)
                client.closeSocket()
                bootedAt = Date()
                state = .ready("Android \(props.trimmingCharacters(in: .whitespacesAndNewlines)) 已就绪")
                append("adbd 上线，Android 版本 \(props.trimmingCharacters(in: .whitespacesAndNewlines))")
                return
            } catch {
                lastError = error.localizedDescription
                if let adbError = error as? ADBClient.ADBError {
                    if case .authRejected = adbError {
                        state = .preparing("等待你在虚拟机里点「允许 USB 调试」…")
                    }
                }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
        state = .failed("虚拟机启动超时：\(lastError)")
        throw RuntimeError.unsupported("虚拟机启动超时：\(lastError)")
    }

    // MARK: - 安装 APK

    func install(_ app: APKInfo, apkPath: String, progress: ((Double) -> Void)?) async throws {
        guard state.isReady else { throw RuntimeError.engineNotInstalled }
        append("开始安装 \(app.displayName)（\(app.sizeText)）")

        let client = ADBClient(port: config.adbPort)
        defer { client.closeSocket() }
        try client.prepareHandshake(timeout: 6)

        let output = try client.install(apkPath: apkPath) { value in
            DispatchQueue.main.async {
                self.installProgress = value
                progress?(value)
            }
        }
        installProgress = nil
        append("安装返回：\(output.trimmingCharacters(in: .whitespacesAndNewlines))")

        // 装完直接拉起主 Activity
        if !app.launchActivity.isEmpty {
            let cmd = "monkey -p \(app.packageName) -c android.intent.category.LAUNCHER 1"
            if let result = try? client.shell(cmd, timeout: 8) {
                append("启动：\(result.trimmingCharacters(in: .whitespacesAndNewlines))")
            }
        }
    }

    func shutdown() {
        QEMUEngine.stop()
        bootedAt = nil
        state = .idle
        append("已请求关机")
    }

    // MARK: - 自检

    /// ADB 连通性测试，返回设备信息
    func probeADB() -> String {
        let client = ADBClient(port: config.adbPort)
        defer { client.closeSocket() }
        do {
            try client.prepareHandshake(timeout: 4)
            let model = try client.shell("getprop ro.product.model", timeout: 5)
            let sdk = try client.shell("getprop ro.build.version.sdk", timeout: 5)
            return "已连接 · \(model.trimmingCharacters(in: .whitespacesAndNewlines)) · SDK \(sdk.trimmingCharacters(in: .whitespacesAndNewlines))"
        } catch {
            return "未连接：\(error.localizedDescription)"
        }
    }
}
