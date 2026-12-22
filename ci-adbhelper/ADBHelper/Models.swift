import Foundation

/// 应用列表里的一行
struct AppEntry: Identifiable, Hashable {
    let packageName: String
    let versionCode: String
    var name: String

    var id: String { packageName }
}

/// 应用详情（来自 dumpsys package + pm path）
struct AppDetailInfo {
    var packageName: String
    var versionName: String = "-"
    var versionCode: String = "-"
    var minSdk: String = "-"
    var targetSdk: String = "-"
    var firstInstall: String = "-"
    var lastUpdate: String = "-"
    var codePath: String = "-"
    var dataDir: String = "-"
    var installer: String = "-"
    var apkPath: String = "-"
}

/// 终端的一行记录
struct TerminalLine: Identifiable {
    let id = UUID()
    let command: String
    let output: String
    let failed: Bool
}

/// 设备概览，连接成功后展示在连接页
struct DeviceDetailInfo {
    var brand: String = "-"
    var model: String = "-"
    var android: String = "-"
    var sdk: String = "-"
    var resolution: String = "-"
    var storage: String = "-"
    var cpuAbi: String = "-"

    var summary: String {
        let name = [brand, model].filter { $0 != "-" && !$0.isEmpty }.joined(separator: " ")
        return name.isEmpty ? "安卓设备" : name
    }
}

/// 连接历史（本机保存，用于一键重连）
struct ConnectionRecord: Codable, Identifiable, Hashable {
    var host: String
    var port: UInt16
    var summary: String
    var lastTime: Date

    var id: String { "\(host):\(port)" }
    var address: String { "\(host):\(port)" }
}
