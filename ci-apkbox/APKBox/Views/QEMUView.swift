import SwiftUI

/// QEMU 引擎详情页：状态、命令行预览、ADB 自检、运行日志
struct QEMUView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var runtime = RuntimeRegistry.shared.qemu
    @State private var adbResult: String?
    @State private var booting = false
    @State private var showCommand = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                statusCard
                if let progress = store.installProgress {
                    progressCard(progress)
                }
                actionCard
                commandCard
                logCard
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
        .background(Theme.bgGradient.ignoresSafeArea())
        .navigationTitle("QEMU 引擎")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { runtime.config.adbPort = store.profile.adbPort }
    }

    private func progressCard(_ value: Double) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(text: "正在安装 APK")
                ProgressView(value: value)
                    .tint(Theme.accent)
                Text("\(Int(value * 100))%  通过 ADB 流式传输")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
    }

    private var statusCard: some View {
        GlassCard(padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "cpu.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(Theme.accentGradient)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(runtime.name)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                        Text(runtime.detail)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    Spacer()
                    Pill(text: QEMUEngine.state().isReady ? "引擎已就位" : "引擎缺失",
                         color: QEMUEngine.state().isReady ? Theme.success : Theme.warn)
                }

                Divider().overlay(Color.white.opacity(0.08))

                HStack(spacing: 7) {
                    Circle()
                        .fill(engineColor)
                        .frame(width: 7, height: 7)
                    Text(store.engineState.title)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.white.opacity(0.8))
                }

                Text(QEMUEngine.state().text)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.45))

                Text(JITProbe.summary)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.45))

                if !store.imageFiles.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "internaldrive.fill").font(.system(size: 11))
                        Text(store.imageFiles.joined(separator: ", "))
                            .font(.system(size: 11, design: .monospaced))
                            .lineLimit(1)
                    }
                    .foregroundStyle(Theme.accent2)
                }
            }
        }
    }

    private var engineColor: Color {
        switch store.engineState {
        case .ready: return Theme.success
        case .failed: return .red
        case .preparing: return Theme.warn
        case .idle: return Color.white.opacity(0.3)
        }
    }

    private var actionCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "操作")
                Button {
                    booting = true
                    Task {
                        await store.bootVirtualMachine()
                        booting = false
                    }
                } label: {
                    HStack(spacing: 8) {
                        if booting { ProgressView().tint(.black) }
                        Text(booting ? "正在开机…" : "启动虚拟机")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(booting)

                HStack(spacing: 10) {
                    Button {
                        adbResult = runtime.probeADB()
                    } label: {
                        Label("ADB 自检", systemImage: "bolt.horizontal.circle")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                    }
                    .background(RoundedRectangle(cornerRadius: 13).fill(Color.white.opacity(0.08)))
                    .foregroundStyle(.white.opacity(0.85))

                    Button {
                        runtime.shutdown()
                    } label: {
                        Label("关机", systemImage: "power")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                    }
                    .background(RoundedRectangle(cornerRadius: 13).fill(Color.red.opacity(0.14)))
                    .foregroundStyle(Color.red.opacity(0.9))
                }

                if let adbResult {
                    Text(adbResult)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.25)))
                }
            }
        }
    }

    private var commandCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    SectionTitle(text: "启动命令行")
                    Spacer()
                    Button(showCommand ? "收起" : "展开") {
                        withAnimation(.easeInOut(duration: 0.2)) { showCommand.toggle() }
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                }
                if showCommand {
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(runtime.config.commandPreview(imagePath: store.activeImagePath,
                                                           biosPath: QEMUEngine.biosPath()))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.75))
                            .textSelection(.enabled)
                            .padding(10)
                    }
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.3)))
                } else {
                    Text("按当前 CPU / 内存 / 分辨率生成的 qemu-system-aarch64 参数")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.45))
                }
            }
        }
    }

    private var logCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(text: "运行日志")
                if runtime.log.isEmpty {
                    Text("暂无日志").font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.4))
                } else {
                    let lines = Array(runtime.log.suffix(12))
                    ForEach(0..<lines.count, id: \.self) { index in
                        Text(lines[index])
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.6))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }
}
