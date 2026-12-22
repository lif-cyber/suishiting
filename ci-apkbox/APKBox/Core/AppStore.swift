import Foundation
import SwiftUI

/// 应用库：负责导入、解析、持久化、图标存取
@MainActor
final class AppStore: ObservableObject {
    @Published var apps: [APKInfo] = []
    @Published var profile = VMProfile() {
        didSet { persistProfile() }
    }
    @Published var engineState: EngineState = .idle
    @Published var importing = false
    @Published var importMessage: String?
    @Published var lastError: String?
    @Published var installProgress: Double?
    @Published var showPlayer = false
    @Published var runningApp: APKInfo?

    private let fm = FileManager.default

    private var root: URL { documents }
    private var apkDir: URL { root.appendingPathComponent("APKs", isDirectory: true) }
    private var iconDir: URL { root.appendingPathComponent("Icons", isDirectory: true) }
    private var libraryURL: URL { root.appendingPathComponent("library.json") }
    private var profileURL: URL { root.appendingPathComponent("profile.json") }

    private var documents: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    init() {
        try? fm.createDirectory(at: apkDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: iconDir, withIntermediateDirectories: true)
        load()
    }

    // MARK: - 持久化

    private func load() {
        if let data = try? Data(contentsOf: libraryURL),
           let list = try? JSONDecoder().decode([APKInfo].self, from: data) {
            apps = list
        }
        if let data = try? Data(contentsOf: profileURL),
           let p = try? JSONDecoder().decode(VMProfile.self, from: data) {
            profile = p
        }
    }

    private func persistLibrary() {
        if let data = try? JSONEncoder().encode(apps) {
            try? data.write(to: libraryURL, options: .atomic)
        }
    }

    private func persistProfile() {
        if let data = try? JSONEncoder().encode(profile) {
            try? data.write(to: profileURL, options: .atomic)
        }
    }

    // MARK: - 图标

    func iconURL(for app: APKInfo) -> URL? {
        guard let name = app.iconFileName else { return nil }
        let url = iconDir.appendingPathComponent(name)
        return fm.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: - 导入

    func importAPK(from url: URL) async {
        importing = true
        importMessage = "正在解析 \(url.lastPathComponent)…"
        defer { importing = false }

        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        do {
            let dest = apkDir.appendingPathComponent(url.lastPathComponent)
            if fm.fileExists(atPath: dest.path) { try? fm.removeItem(at: dest) }
            try fm.copyItem(at: url, to: dest)

            let result = try await Task.detached(priority: .userInitiated) {
                try APKParser.parse(url: dest)
            }.value

            var info = result.info
            if let icon = result.iconData {
                let iconName = info.id.uuidString + ".png"
                try? icon.write(to: iconDir.appendingPathComponent(iconName))
                info.iconFileName = iconName
            }

            // 同包名去重（升级覆盖）
            apps.removeAll { $0.packageName == info.packageName }
            apps.append(info)
            apps.sort { $0.importedAt > $1.importedAt }
            persistLibrary()
            importMessage = "已导入 \(info.displayName) \(info.versionName)"
        } catch {
            lastError = error.localizedDescription
            importMessage = "导入失败：\(error.localizedDescription)"
        }
    }

    func delete(_ app: APKInfo) {
        apps.removeAll { $0.id == app.id }
        try? fm.removeItem(at: apkDir.appendingPathComponent(app.fileName))
        if let icon = app.iconFileName {
            try? fm.removeItem(at: iconDir.appendingPathComponent(icon))
        }
        persistLibrary()
    }

    // MARK: - 路径

    func apkURL(for app: APKInfo) -> URL {
        apkDir.appendingPathComponent(app.fileName)
    }

    var imageDirectory: URL {
        let dir = root.appendingPathComponent("Images", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var imageFiles: [String] {
        let files = (try? fm.contentsOfDirectory(atPath: imageDirectory.path)) ?? []
        return files.filter { $0.hasSuffix(".img") || $0.hasSuffix(".qcow2") || $0.hasSuffix(".iso") }
    }

    /// 当前选中的系统镜像（取第一张）
    var activeImagePath: String {
        guard let name = imageFiles.first else { return "" }
        return imageDirectory.appendingPathComponent(name).path
    }

    // MARK: - 启动

    var qemu: QEMURuntime { RuntimeRegistry.shared.qemu }

    /// 只启动虚拟机，不装应用
    func bootVirtualMachine() async {
        engineState = .preparing("正在启动虚拟机…")
        do {
            try await qemu.prepare(profile: profile, imagePath: activeImagePath)
            engineState = qemu.state
        } catch {
            engineState = .failed(error.localizedDescription)
            lastError = error.localizedDescription
        }
    }

    /// 启动虚拟机 → ADB 安装 APK → 拉起主界面
    func launch(_ app: APKInfo) async {
        engineState = .preparing("正在准备 \(qemu.name)…")
        do {
            try await qemu.prepare(profile: profile, imagePath: activeImagePath)
            engineState = qemu.state
            try await qemu.install(app, apkPath: apkURL(for: app).path) { value in
                self.installProgress = value
            }
            installProgress = nil
            engineState = .ready("已启动 \(app.displayName)")
            runningApp = app
            showPlayer = true
        } catch {
            installProgress = nil
            engineState = .failed(error.localizedDescription)
            lastError = error.localizedDescription
        }
    }

    // MARK: - 统计

    var totalSize: Int64 { apps.reduce(0) { $0 + $1.fileSize } }
    var totalSizeText: String {
        ByteCountFormatter.string(fromByteCount: totalSize, countStyle: .file)
    }
}
