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
