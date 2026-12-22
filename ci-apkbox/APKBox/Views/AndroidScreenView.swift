import SwiftUI
import UIKit

/// 把已经创建好的 MTKView 塞给 SwiftUI（避免 UIViewRepresentable 反复重建视图丢纹理）
struct RenderHost: UIViewRepresentable {
    let view: AndroidRenderView

    func makeUIView(context: Context) -> AndroidRenderView { view }
    func updateUIView(_ uiView: AndroidRenderView, context: Context) { }
}

/// 全屏 Android 画面播放器：Metal 画面 + 触摸注入 + 安卓三大金刚键
struct AndroidScreenView: View {
    let app: APKInfo
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var renderView = AndroidRenderView()
    @State private var fps: Double = 0
    @State private var guestSize: CGSize = .zero
    @State private var hasSignal = false
    @State private var controlsVisible = true
    @State private var bridgeReady = false

    private var bridge: QEMUDisplayBridge { QEMUDisplayBridge.shared }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            RenderHost(view: renderView)
                .ignoresSafeArea()

            if !hasSignal {
                noSignalLayer
            }

            VStack {
                topBar
                Spacer()
                if controlsVisible {
                    controlBar
                }
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear(perform: start)
        .onDisappear { bridge.detach() }
    }

    // MARK: - 启动

    private func start() {
        bridgeReady = bridge.attach()
        renderView.onTouch = { point, down in
            bridge.touch(at: point, in: guestSize, down: down)
        }
        renderView.onFPSUpdate = { value, size in
            fps = value
            guestSize = size
            hasSignal = true
        }
        guard bridgeReady else { return }
        bridge.startPulling { frame in
            renderView.present(frame)
        }
    }

    // MARK: - 无信号

    private var noSignalLayer: some View {
        VStack(spacing: 14) {
            Image(systemName: bridgeReady ? "hourglass" : "tv.slash")
                .font(.system(size: 40))
                .foregroundStyle(Theme.accentGradient)
            Text(bridgeReady ? "等待画面输出…" : "无画面信号")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
            Text(bridgeReady
                 ? "虚拟机已启动，等 virtio-gpu 出第一帧"
                 : "画面桥没加载：确认 Bridge/apkbox_bridge.c 已在 target 里，且 QEMU 头文件路径已配好")
                .font(.system(size: 12))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.45))
                .padding(.horizontal, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.55))
        .allowsHitTesting(false)
    }

    // MARK: - 顶栏

    private var topBar: some View {
        HStack(spacing: 12) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.black.opacity(0.45)))
                    .foregroundStyle(.white)
            }

            Spacer()

            HStack(spacing: 6) {
                Circle()
                    .fill(hasSignal ? Theme.success : Theme.warn)
                    .frame(width: 6, height: 6)
                Text("\(Int(fps)) fps · \(Int(guestSize.width))×\(Int(guestSize.height))")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.8))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(Color.black.opacity(0.45)))

            Button {
                withAnimation(.easeInOut(duration: 0.2)) { controlsVisible.toggle() }
            } label: {
                Image(systemName: controlsVisible ? "eye.slash" : "eye")
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.black.opacity(0.45)))
                    .foregroundStyle(.white)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    // MARK: - 控制条

    private var controlBar: some View {
        HStack(spacing: 10) {
            controlButton("chevron.backward", "返回") { bridge.tap(.back) }
            controlButton("house", "主页") { bridge.tap(.home) }
            controlButton("square.on.square", "多任务") { bridge.tap(.appSwitch) }
            controlButton("speaker.minus", "音量-") { bridge.tap(.volumeDown) }
            controlButton("speaker.plus", "音量+") { bridge.tap(.volumeUp) }
            controlButton("power", "电源") { bridge.tap(.power) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.12)))
        )
        .padding(.bottom, 22)
    }

    private func controlButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                Text(label)
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .frame(minWidth: 44)
            .foregroundStyle(.white.opacity(0.9))
        }
        .buttonStyle(.plain)
    }
}
