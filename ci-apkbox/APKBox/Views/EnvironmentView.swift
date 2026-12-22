import SwiftUI

struct EnvironmentView: View {
    @EnvironmentObject private var store: AppStore
    @State private var showingImageImporter = false
    @State private var images: [String] = []

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    statusCard
                    hardwareCard
                    imageCard
                    capabilityCard
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
            .navigationTitle("运行环境")
            .navigationBarTitleDisplayMode(.large)
            .fileImporter(isPresented: $showingImageImporter,
                          allowedContentTypes: [.data],
                          allowsMultipleSelection: true) { result in
                if case .success(let urls) = result {
                    for url in urls { copyImage(url) }
                }
            }
            .onAppear { images = store.imageFiles }
        }
    }

    // MARK: - 卡片

    private var statusCard: some View {
        GlassCard(padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: "cpu.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(Theme.accentGradient)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("QEMU / TCG 引擎")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("参考 utmapp/UTM 架构")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    Spacer()
                    Pill(text: RuntimeRegistry.shared.hasJIT ? "JIT 可用" : "无 JIT",
                         color: RuntimeRegistry.shared.hasJIT ? Theme.success : Theme.warn)
                }

                Divider().overlay(Color.white.opacity(0.08))

                HStack(spacing: 8) {
                    Circle().fill(store.engineState.isReady ? Theme.success : Theme.warn)
                        .frame(width: 7, height: 7)
                    Text(store.engineState.title)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.white.opacity(0.75))
                }
                Text(JITProbe.summary)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.45))

                NavigationLink {
                    QEMUView().environmentObject(store)
                } label: {
                    HStack {
                        Text("引擎设置 · 命令行 · 日志")
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 11))
                    }
                    .padding(.vertical, 11)
                    .padding(.horizontal, 14)
                    .background(RoundedRectangle(cornerRadius: 13).fill(Color.white.opacity(0.08)))
                    .foregroundStyle(.white.opacity(0.85))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var hardwareCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                SectionTitle(text: "虚拟硬件")

                stepperRow(title: "CPU 核心", value: store.profile.cpuText,
                           onMinus: { if store.profile.cpuCount > 1 { store.profile.cpuCount -= 1 } },
                           onPlus: { if store.profile.cpuCount < 8 { store.profile.cpuCount += 1 } })

                stepperRow(title: "内存", value: store.profile.memoryText,
                           onMinus: { if store.profile.memoryMB > 1024 { store.profile.memoryMB -= 512 } },
                           onPlus: { if store.profile.memoryMB < 6144 { store.profile.memoryMB += 512 } })

                stepperRow(title: "存储", value: store.profile.storageText,
                           onMinus: { if store.profile.storageGB > 2 { store.profile.storageGB -= 2 } },
                           onPlus: { if store.profile.storageGB < 64 { store.profile.storageGB += 2 } })

                HStack {
                    Text("分辨率")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.7))
                    Spacer()
                    Picker("", selection: Binding(
                        get: { "\(store.profile.width)×\(store.profile.height)" },
                        set: { newValue in
                            let parts = newValue.split(separator: "×").compactMap { Int($0) }
                            if parts.count == 2 {
                                store.profile.width = parts[0]
                                store.profile.height = parts[1]
                            }
                        })) {
                        Text("1179×2556").tag("1179×2556")
                        Text("1284×2778").tag("1284×2778")
                        Text("1080×1920").tag("1080×1920")
                        Text("1600×2560").tag("1600×2560")
                    }
                    .pickerStyle(.menu)
                    .tint(Theme.accent)
                }
            }
        }
    }

    private var imageCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "系统镜像")
                if images.isEmpty {
                    Text("还没有镜像。需要一份 Android ARM64 可启动 .img（含内核与系统分区）。")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.5))
                } else {
                    ForEach(images, id: \.self) { name in
                        HStack(spacing: 10) {
                            Image(systemName: "internaldrive.fill")
                                .foregroundStyle(Theme.accent2)
                            Text(name)
                                .font(.system(size: 12.5, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.85))
                                .lineLimit(1)
                            Spacer()
                        }
                    }
                }
                Button {
                    showingImageImporter = true
                } label: {
                    Label("导入镜像 (.img)", systemImage: "square.and.arrow.down")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                }
                .background(RoundedRectangle(cornerRadius: 13).fill(Color.white.opacity(0.08)))
                .foregroundStyle(.white.opacity(0.85))
            }
        }
    }

    private var capabilityCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "能力开关")
                toggleRow("后台保持运行", isOn: Binding(
                    get: { store.profile.keepInBackground },
                    set: { store.profile.keepInBackground = $0 }))
                toggleRow("共享定位", isOn: Binding(
                    get: { store.profile.shareLocation },
                    set: { store.profile.shareLocation = $0 }))
                toggleRow("共享麦克风", isOn: Binding(
                    get: { store.profile.shareMicrophone },
                    set: { store.profile.shareMicrophone = $0 }))
            }
        }
    }

    // MARK: - 组件

    private func stepperRow(title: String, value: String,
                            onMinus: @escaping () -> Void,
                            onPlus: @escaping () -> Void) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.7))
            Spacer()
            HStack(spacing: 14) {
                Button(action: onMinus) {
                    Image(systemName: "minus")
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
                Text(value)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(minWidth: 66)
                Button(action: onPlus) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
            }
            .foregroundStyle(.white.opacity(0.8))
        }
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.75))
        }
        .tint(Theme.accent)
    }

    // MARK: - 镜像管理

    private func imageDirectory() -> URL {
        store.imageDirectory
    }

    private func refreshImages() {
        images = store.imageFiles
    }

    private func copyImage(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let dest = imageDirectory().appendingPathComponent(url.lastPathComponent)
        try? FileManager.default.removeItem(at: dest)
        try? FileManager.default.copyItem(at: url, to: dest)
        refreshImages()
    }
}
