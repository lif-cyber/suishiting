import SwiftUI

struct AppDetailView: View {
    @EnvironmentObject private var store: AppStore
    let app: APKInfo
    @Environment(\.dismiss) private var dismiss
    @State private var launching = false
    @State private var showConfirmDelete = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    hero
                    engineCard
                    infoCard
                    permissionCard
                    actionButtons
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 30)
            }
            .scrollIndicators(.hidden)
            .background(Theme.bgGradient.ignoresSafeArea())
            .navigationTitle(app.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(Theme.accent)
                }
            }
            .confirmationDialog("确定卸载 \(app.displayName)？",
                                isPresented: $showConfirmDelete,
                                titleVisibility: .visible) {
                Button("卸载并删除文件", role: .destructive) {
                    store.delete(app)
                    dismiss()
                }
                Button("取消", role: .cancel) { }
            }
            .fullScreenCover(isPresented: $store.showPlayer) {
                AndroidScreenView(app: store.runningApp ?? app)
                    .environmentObject(store)
            }
        }
    }

    private var hero: some View {
        VStack(spacing: 12) {
            AppIconView(app: app, size: 92, radius: 24)
                .shadow(color: Theme.accent.opacity(0.35), radius: 22, y: 8)
            Text(app.displayName)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(.white)
            Text(app.packageName)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.white.opacity(0.5))
            HStack(spacing: 8) {
                Pill(text: "v\(app.versionName)")
                Pill(text: "大小 \(app.sizeText)", color: Theme.accent2)
                if !app.abis.isEmpty { Pill(text: app.abis.joined(separator: "/"), color: Theme.success) }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private var engineCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(text: "运行引擎")
                HStack(spacing: 10) {
                    Circle()
                        .fill(store.engineState.isReady ? Theme.success : Theme.warn)
                        .frame(width: 8, height: 8)
                    Text(store.engineState.title)
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.8))
                    Spacer()
                    Text("QEMU / TCG")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.4))
                }
                Text("启动会把 APK 送进 Android 虚拟机安装并切到前台。引擎二进制需按 README 接入。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.45))
            }
        }
    }

    private var infoCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "包信息")
                row("版本号", "\(app.versionName) (\(app.versionCode))")
                row("minSdk / targetSdk", "\(app.minSDK) / \(app.targetSDK)")
                row("启动 Activity", app.launchActivity.isEmpty ? "未声明" : app.launchActivity)
                row("架构", app.abis.isEmpty ? "未包含 native 库" : app.abis.joined(separator: ", "))
                row("文件名", app.fileName)
                row("导入时间", app.importedAt.formatted(date: .abbreviated, time: .shortened))
            }
        }
    }

    private var permissionCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(text: "权限（\(app.permissions.count)）")
                if app.permissions.isEmpty {
                    Text("没有声明权限").font(.system(size: 12)).foregroundStyle(.white.opacity(0.45))
                } else {
                    FlowChips(items: app.permissions)
                }
            }
        }
    }

    private var actionButtons: some View {
        VStack(spacing: 10) {
            Button {
                launching = true
                Task {
                    await store.launch(app)
                    launching = false
                }
            } label: {
                HStack(spacing: 8) {
                    if launching { ProgressView().tint(.black) }
                    Text(launching ? "正在启动…" : "启动应用")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(launching)

            Button(role: .destructive) {
                showConfirmDelete = true
            } label: {
                Text("卸载")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
            }
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.red.opacity(0.14))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.red.opacity(0.3)))
            )
            .foregroundStyle(Color.red.opacity(0.9))
        }
    }

    private func row(_ key: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(key)
                .font(.system(size: 12.5))
                .foregroundStyle(.white.opacity(0.45))
                .frame(width: 118, alignment: .leading)
            Text(value)
                .font(.system(size: 12.5))
                .foregroundStyle(.white.opacity(0.85))
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }
}

/// 简单流式标签布局
struct FlowChips: View {
    let items: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(chunks.indices, id: \.self) { index in
                HStack(spacing: 6) {
                    ForEach(chunks[index], id: \.self) { item in
                        Text(item)
                            .font(.system(size: 10.5))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.white.opacity(0.07)))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
            }
        }
    }

    private var chunks: [[String]] {
        var lines: [[String]] = []
        var current: [String] = []
        var length = 0
        for item in items {
            if length + item.count > 26 && !current.isEmpty {
                lines.append(current)
                current = []
                length = 0
            }
            current.append(item)
            length += item.count + 2
        }
        if !current.isEmpty { lines.append(current) }
        return lines
    }
}
