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
    @Published var deviceSummary: String = ""
    @Published var apps: [AppEntry] = []
    @Published var loadingApps = false
    @Published var installProgress: Double?
    @Published var installingName: String = ""
    @Published var toast: String?
    @Published var terminalLines: [TerminalLine] = []

    let engine = ADBEngine()

    private var customNames: [String: String] = [:]
    private let customNamesKey = "customAppNames"

    init() {
        if let stored = UserDefaults.standard.dictionary(forKey: customNamesKey) as? [String: String] {
            customNames = stored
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

    func connect(host: String, port: UInt16) {
        UserDefaults.standard.set(host, forKey: "lastHost")
        UserDefaults.standard.set(String(port), forKey: "lastPort")

        DispatchQueue.main.async {
            self.connState = .connecting
            self.deviceSummary = ""
        }

        Task {
            do {
                try await engine.connect(host: host, port: port)
                let summary = (try? await engine.deviceSummary()) ?? ""
                DispatchQueue.main.async {
                    self.connState = .connected
                    self.deviceSummary = summary
                }
                await refreshApps()
            } catch {
                let message = error.localizedDescription
                DispatchQueue.main.async {
                    self.connState = .failed(message)
                }
            }
        }
    }

    func disconnect() {
        engine.disconnect()
        DispatchQueue.main.async {
            self.connState = .idle
            self.deviceSummary = ""
            self.apps = []
            self.installProgress = nil
        }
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
        guard !cmd.isEmpty else { return }

        Task {
            do {
                let output = try await engine.shell(cmd)
                DispatchQueue.main.async {
                    self.terminalLines.append(TerminalLine(command: cmd, output: output, failed: false))
                }
            } catch {
                let message = error.localizedDescription
                DispatchQueue.main.async {
                    self.terminalLines.append(TerminalLine(command: cmd, output: message, failed: true))
                }
            }
        }
    }

    func clearTerminal() {
        terminalLines.removeAll()
    }
}
