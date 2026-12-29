import SwiftUI
import MediaPlayer
import AVKit

// MARK: - 系统播放控件
//
// 这两个必须是系统控件，不能自己画：
//
// · 音量：iOS 没有任何公开 API 能「设置系统音量」。`AVPlayer.volume` 只改 App 自己的
//   输出增益，跟音量键不同步，拔耳机、切蓝牙都会串。MPVolumeView 是唯一合法路径，
//   Apple Music 自己用的也是它。
// · AirPlay：AVRoutePickerView 才能拉起系统的输出设备面板，自己画一个按钮点了没反应。

struct SystemVolumeSlider: UIViewRepresentable {
    var tint: UIColor

    func makeUIView(context: Context) -> MPVolumeView {
        let v = MPVolumeView(frame: .zero)
        v.showsRouteButton = false        // 路由按钮单独放，别挤在这里
        v.showsVolumeSlider = true
        v.tintColor = tint
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return v
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {
        uiView.tintColor = tint
    }
}

struct AirPlayRouteButton: UIViewRepresentable {
    var tint: UIColor

    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = tint
        v.activeTintColor = tint
        v.prioritizesVideoDevices = false   // 只关心音频输出
        return v
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tint
    }
}

/// 只读地跟随系统音量，用来换图标（Apple Music 的扬声器图标会随音量变化）。
/// 注意：这里只监听，不写——写系统音量只能通过 MPVolumeView。
final class VolumeWatcher: ObservableObject {
    static let shared = VolumeWatcher()

    @Published private(set) var level: Double = 0
    private var obs: NSKeyValueObservation?

    private init() {
        let session = AVAudioSession.sharedInstance()
        level = Double(session.outputVolume)
        obs = session.observe(\AVAudioSession.outputVolume) { [weak self] s, _ in
            let v = Double(s.outputVolume)
            DispatchQueue.main.async { self?.level = v }
        }
    }

    var icon: String {
        switch level {
        case ..<0.005: return "speaker.slash.fill"
        case ..<0.34: return "speaker.fill"
        case ..<0.67: return "speaker.wave.1.fill"
        default: return "speaker.wave.3.fill"
        }
    }
}

/// 列表行的按压高亮。
/// Apple Music 里点一首歌，整行会先「亮一下」再进播放——这点反馈是
/// 「点到了」和「没点到」的差别，`.plain` 是完全没有的。
struct RowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                Color.primary.opacity(configuration.isPressed ? 0.06 : 0)
            )
            .animation(.easeOut(duration: 0.13), value: configuration.isPressed)
    }
}

// MARK: - 播放页转场

/// 给迷你播放条打上 zoom 转场的「源」标记。
///
/// iOS 18 起系统提供了 zoom transition：把 fullScreenCover 的目标视图和某个源视图
/// 用同一个 Namespace 绑起来，系统会自己做「源视图形态 → 全屏」的连续变形，
/// 连圆角、裁剪、阴影、可中断的交互式关闭都由系统负责。
/// WWDC24 明确说过它支持 fullScreenCover 和 sheet，不只是 NavigationStack push。
///
/// iOS 17 没有这个 API，退回空实现，由 RootView 走自绘的缩放转场。
struct PlayerTransitionSource: ViewModifier {
    var ns: Namespace.ID?

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), let ns {
            content.matchedTransitionSource(id: PlayerAnchor.nowPlaying, in: ns)
        } else {
            content
        }
    }
}

enum PlayerAnchor {
    static let nowPlaying = "now-playing"
}

// MARK: - 下拉关闭

/// 播放页的下拉收起。
///
/// iOS 18 的 zoom 转场自带系统级的交互式关闭（下滑时全屏视图会跟着手指往源视图回缩），
/// 这时再挂一层自己的 DragGesture 会和系统抢同一个手势，结果是两边都不跟手。
/// 所以这个修饰器只在自绘转场的路径下启用。
struct DragToClose: ViewModifier {
    var enabled: Bool
    @Binding var dragY: CGFloat
    var threshold: CGFloat = 120
    var onClose: () -> Void

    func body(content: Content) -> some View {
        if enabled {
            content.gesture(
                DragGesture()
                    .onChanged { v in dragY = max(0, v.translation.height) }
                    .onEnded { v in
                        if v.translation.height > threshold {
                            onClose()
                        } else {
                            withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
                                dragY = 0
                            }
                        }
                    }
            )
        } else {
            content
        }
    }
}

// MARK: - 触感

/// 全应用原来一处触感都没有：播放、收藏、切歌全靠视觉。
/// 统一从这里出，强度只用三档，避免每个按钮各自乱给。
enum Haptics {
    // 复用 Taptic Engine 生成器：以前每次点击都 new 一个再立刻触发，prepare 几乎等于没做，
    // 第一下经常发虚。常驻生成器并在每次触发后重新预热，下一击的延迟更低、手感更实。
    private static let lightGen = UIImpactFeedbackGenerator(style: .light)
    private static let mediumGen = UIImpactFeedbackGenerator(style: .medium)
    private static let heavyGen = UIImpactFeedbackGenerator(style: .heavy)
    private static let softGen = UIImpactFeedbackGenerator(style: .soft)
    private static let rigidGen = UIImpactFeedbackGenerator(style: .rigid)
    private static let selectionGen = UISelectionFeedbackGenerator()
    private static let notifyGen = UINotificationFeedbackGenerator()

    private static func gen(for style: UIImpactFeedbackGenerator.FeedbackStyle) -> UIImpactFeedbackGenerator {
        switch style {
        case .medium: return mediumGen
        case .heavy: return heavyGen
        case .soft: return softGen
        case .rigid: return rigidGen
        default: return lightGen
        }
    }

    /// 设置 › 外观 › 触感反馈 总开关：关了之后所有触感静音
    private static var enabled: Bool {
        Library.shared.prefs.hapticFeedback
    }

    /// 页面出现 / 即将进行连续操作前调用，让 Taptic Engine 先进入待命
    static func prepare() {
        guard enabled else { return }
        lightGen.prepare()
        selectionGen.prepare()
        notifyGen.prepare()
    }

    static func tap(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        guard enabled else { return }
        let g = gen(for: style)
        g.prepare()
        g.impactOccurred()
        g.prepare()   // 为下一次触发预热
    }

    static func selection() {
        guard enabled else { return }
        selectionGen.prepare()
        selectionGen.selectionChanged()
        selectionGen.prepare()
    }

    static func success() {
        guard enabled else { return }
        notifyGen.prepare()
        notifyGen.notificationOccurred(.success)
        notifyGen.prepare()
    }

    static func warning() {
        guard enabled else { return }
        notifyGen.prepare()
        notifyGen.notificationOccurred(.warning)
        notifyGen.prepare()
    }
}
