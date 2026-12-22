import Foundation

// MARK: - APK 元信息

struct APKInfo: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var packageName: String
    var displayName: String
    var versionName: String
    var versionCode: String
    var launchActivity: String
    var minSDK: String
    var targetSDK: String
    var permissions: [String]
    var abis: [String]
    var fileName: String
    var fileSize: Int64
    var importedAt: Date
    var iconFileName: String?

    var sizeText: String {
        ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }

    var shortPackage: String { packageName }
}

// MARK: - 虚拟机配置

struct VMProfile: Codable, Equatable {
    var cpuCount: Int = 4
    var memoryMB: Int = 3072
    var width: Int = 1179
    var height: Int = 2556
    var storageGB: Int = 8
    var adbPort: Int = 5555
    var useJIT: Bool = true
    var keepInBackground: Bool = true
    var shareLocation: Bool = false
    var shareMicrophone: Bool = false

    var resolutionText: String { "\(width) × \(height)" }
    var memoryText: String { String(format: "%.1f GB", Double(memoryMB) / 1024.0) }
    var storageText: String { "\(storageGB) GB" }
    var cpuText: String { "\(cpuCount) vCPU" }
}

// MARK: - 引擎状态

enum EngineState: Equatable {
    case idle
    case preparing(String)
    case ready(String)
    case failed(String)

    var title: String {
        switch self {
        case .idle: return "未启动"
        case .preparing(let s): return s
        case .ready(let s): return s
        case .failed(let s): return s
        }
    }

    var isReady: Bool {
        if case .ready = self { return true }
        return false
    }
}

// MARK: - 错误

enum RuntimeError: LocalizedError {
    case engineNotInstalled
    case imageMissing
    case jitUnavailable
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case .engineNotInstalled:
            return "运行引擎尚未内置：需要接入 UTM/QEMU 二进制或 Husk 翻译层后才能真正启动 Android。"
        case .imageMissing:
            return "还没有 Android 系统镜像，请先在「运行环境」中导入 .img。"
        case .jitUnavailable:
            return "当前签名方式没有 JIT 权限，Android 会极慢。建议用 SideStore / StikDebug 打开 JIT。"
        case .unsupported(let s):
            return s
        }
    }
}
