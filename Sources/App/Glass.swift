import SwiftUI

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
            // .interactive() 让系统自己给触摸反馈（按下缩放、高光、折射），
            // 手感跟系统控件一致，不用再靠 ButtonStyle 自绘缩放
            self.glassEffect(.regular.interactive(), in: shape)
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

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        if #available(iOS 26.0, *) {
            // iOS 26 的玻璃本身带系统交互反馈，再叠自绘缩放会和系统动画打架
            configuration.label
        } else {
            configuration.label
                .scaleEffect(configuration.isPressed ? pressed : 1)
                .animation(.spring(response: response, dampingFraction: damping), value: configuration.isPressed)
        }
    }
}

extension View {
    /// 横向滚动行滚到边缘时，别让内容被屏幕切出一条直边——
    /// 在左右两端各留一点点渐隐（默认 16pt），用页面底色收口。
    /// 用 mask 而不是白色遮罩：它只是把内容透明度降下去，不会叠一层更实的东西，
    /// 浅色底、深色底都不会出现一条白杠。
    func edgeFade(_ width: CGFloat = 16) -> some View {
        mask(
            HStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: width)
                Rectangle().fill(.black)
                LinearGradient(colors: [.black, .clear],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: width)
            }
        )
    }
}
