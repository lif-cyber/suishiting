import SwiftUI

// MARK: - 玻璃质感
//
// iOS 26 有真的 Liquid Glass（glassEffect），能跟着背后的内容折射；
// 低版本退回系统毛玻璃。两条路都走同一个调用点，界面代码不用分叉。

extension View {
    @ViewBuilder
    func glassSurface<S: Shape>(_ shape: S) -> some View {
        if #available(iOS 26.0, *) {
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
