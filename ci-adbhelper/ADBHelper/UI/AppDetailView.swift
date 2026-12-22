import SwiftUI

struct AppDetailView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    let entry: AppEntry

    @State private var info: AppDetailInfo?
    @State private var loading = true
    @State private var busy = false
    @State private var message: String?
    @State private var renameText = ""
    @State private var showRename = false
    @State private var apkSize = "-"
    @State private var exportedAPK: URL?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        Text(String(entry.name.prefix(1)))
                            .font(.title2)
                            .foregroundColor(.white)
                            .frame(width: 52, height: 52)
                            .background(Color.blue)
                            .cornerRadius(12)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.name).font(.headline)
                            Text(entry.packageName)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    if loading {
                        HStack {
                            ProgressView()
                            Text("读取中…").foregroundColor(.secondary)
                        }
                    } else if let info {
                        infoRow("版本名", info.versionName)
                        infoRow("版本号", info.versionCode)
                        infoRow("targetSdk", info.targetSdk)
                        infoRow("minSdk", info.minSdk)
                        infoRow("APK 大小", apkSize)
                        infoRow("首次安装", info.firstInstall)
                        infoRow("最后更新", info.lastUpdate)
                        infoRow("APK 路径", info.apkPath)
                        infoRow("安装来源", info.installer)
                    } else {
                        Text("详情读取失败").foregroundColor(.secondary)
                    }
                } header: {
                    Text("信息")
                }

                Section {
                    Button {
                        run { try await model.open(entry.packageName) }
                    } label: {
                        Label("打开应用", systemImage: "play.circle")
                    }

                    Button {
                        run { try await model.forceStop(entry.packageName) }
                    } label: {
                        Label("强制停止", systemImage: "stop.circle")
                    }

                    Button {
                        run { try await model.clearData(entry.packageName) }
                    } label: {
                        Label("清除应用数据", systemImage: "eraser")
                    }

                    Button {
                        run { try await model.setEnabled(entry.packageName, enabled: false) }
                    } label: {
                        Label("禁用（冻结）应用", systemImage: "snowflake")
                    }

                    Button {
                        run { try await model.setEnabled(entry.packageName, enabled: true) }
                    } label: {
                        Label("启用应用", systemImage: "sun.max")
                    }

                    Button {
                        exportAPK()
                    } label: {
                        Label("提取 APK 到本机", systemImage: "square.and.arrow.up")
                    }

                    if let exportedAPK {
                        ShareLink(item: exportedAPK) {
                            Label("分享已提取的 APK", systemImage: "paperplane")
                        }
                    }

                    Button(role: .destructive) {
                        run { try await model.uninstall(entry.packageName) }
                    } label: {
                        Label("卸载应用", systemImage: "trash")
                    }

                    Button {
                        renameText = entry.name
                        showRename = true
                    } label: {
                        Label("改个名字（只存在本机）", systemImage: "pencil")
                    }
                } header: {
                    Text("操作")
                } footer: {
                    Text("清除数据、禁用/启用都走系统的 pm 命令，不需要 root；禁用后应用图标会从桌面消失，重新启用即可恢复。")
                }

                if let message {
                    Section {
                        Text(message)
                            .font(.footnote)
                            .textSelection(.enabled)
                    } header: {
                        Text("结果")
                    }
                }
            }
            .navigationTitle("应用详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .overlay {
                if busy {
                    ProgressView()
                        .padding(20)
                        .background(.regularMaterial)
                        .cornerRadius(12)
                }
            }
            .task {
                await load()
            }
            .alert("重命名", isPresented: $showRename) {
                TextField("显示名", text: $renameText)
                Button("保存") {
                    model.rename(entry.packageName, to: renameText)
                    message = "已改名为：" + model.displayName(for: entry.packageName)
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("只影响本机显示，不会改动手机里的应用。")
            }
        }
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(title)
                .foregroundColor(.secondary)
                .frame(width: 84, alignment: .leading)
            Text(value.isEmpty ? "-" : value)
                .font(.footnote)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }

    private func load() async {
        do {
            let detail = try await model.loadDetail(entry.packageName)
            let size = (try? await model.apkSize(detail.apkPath)) ?? "-"
            DispatchQueue.main.async {
                self.info = detail
                self.apkSize = size
                self.loading = false
            }
        } catch {
            let text = error.localizedDescription
            DispatchQueue.main.async {
                self.loading = false
                self.message = text
            }
        }
    }

    private func exportAPK() {
        guard let info, !info.apkPath.isEmpty, info.apkPath != "-" else {
            message = "还没读到 APK 路径，稍后再试"
            return
        }
        busy = true
        Task {
            do {
                let url = try await model.exportAPK(package: entry.packageName, path: info.apkPath)
                DispatchQueue.main.async {
                    self.busy = false
                    self.exportedAPK = url
                    self.message = "已提取：\(url.lastPathComponent)，点「分享已提取的 APK」可存到「文件」或发给别人"
                }
            } catch {
                let text = error.localizedDescription
                DispatchQueue.main.async {
                    self.busy = false
                    self.message = text
                }
            }
        }
    }

    private func run(_ action: @escaping () async throws -> String) {
        busy = true
        Task {
            do {
                let result = try await action()
                DispatchQueue.main.async {
                    self.busy = false
                    self.message = result
                }
            } catch {
                let text = error.localizedDescription
                DispatchQueue.main.async {
                    self.busy = false
                    self.message = text
                }
            }
        }
    }
}
