import SwiftUI
import UIKit

// MARK: - 玻璃质感
//
// iOS 26 有真的 Liquid Glass（glassEffect），能跟着背后的内容折射；
// 低版本退回系统毛玻璃。两条路都走同一个调用点，界面代码不用分叉。

extension View {
    @ViewBuilder
    func glassSurface<S: Shape>(_ shape: S, enabled: Bool = true) -> some View {
        if !enabled {
            // 交给系统画底：TabView 的 bottom accessory 自带胶囊背景，
            // 我们再叠一层玻璃就成两层了，边缘会发灰
            self
        } else if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.primary.opacity(0.07), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.06), radius: 10, y: 4)
        }
    }
}

/// 按下缩、松开弹回来。给所有可点的图标用，手感接近系统。
struct SpringPressStyle: ButtonStyle {
    var pressed: CGFloat = 0.9
    var response: Double = 0.28
    var damping: Double = 0.62

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressed : 1)
            .animation(.spring(response: response, dampingFraction: damping), value: configuration.isPressed)
    }
}

// MARK: - 底部柔化

/// 底部栏后面那一段内容原来是一刀切：封面清晰顶在玻璃里，边界又硬又花。
/// 系统在 iOS 26 上的玻璃只做很轻的折射，挡不住深色封面，看起来就像一块透明塑料。
/// 这里在页面底部盖一层真正的毛玻璃（顶部渐隐，不出现硬边），
/// 让滚到底的内容变成「能透出颜色、看不清内容」——这才是玻璃该有的透感。
struct SoftBottomBlur: ViewModifier {
    var height: CGFloat = 132

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            BlurFadeView()
                .frame(height: height)
                .allowsHitTesting(false)
                .ignoresSafeArea(edges: .bottom)
        }
    }
}

extension View {
    func softBottomBlur(height: CGFloat = 132) -> some View {
        modifier(SoftBottomBlur(height: height))
    }
}

private struct BlurFadeView: UIViewRepresentable {
    func makeUIView(context: Context) -> BlurMaskView {
        let v = BlurMaskView()
        v.isUserInteractionEnabled = false
        return v
    }

    func updateUIView(_ uiView: BlurMaskView, context: Context) {}
}

/// UIVisualEffectView + 渐变蒙版：模糊越往下越实，往上渐隐，
/// 这样内容进到模糊区时是「慢慢化开」，而不是被一条直线切断。
final class BlurMaskView: UIView {
    private let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
    private let maskLayer = CAGradientLayer()

    init() {
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        blur.translatesAutoresizingMaskIntoConstraints = false
        addSubview(blur)
        NSLayoutConstraint.activate([
            blur.leadingAnchor.constraint(equalTo: leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: trailingAnchor),
            blur.topAnchor.constraint(equalTo: topAnchor),
            blur.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        // 顶部 0 → 45% 处开始出现，75% 之后完全模糊
        maskLayer.colors = [
            UIColor.white.withAlphaComponent(0).cgColor,
            UIColor.white.withAlphaComponent(0.55).cgColor,
            UIColor.white.withAlphaComponent(1).cgColor
        ]
        maskLayer.locations = [0, 0.42, 0.78]
        maskLayer.startPoint = CGPoint(x: 0.5, y: 0)
        maskLayer.endPoint = CGPoint(x: 0.5, y: 1)
        blur.layer.mask = maskLayer
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        maskLayer.frame = blur.bounds
        CATransaction.commit()
    }
}
