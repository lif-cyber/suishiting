import SwiftUI

// MARK: - 滚动收起
//
// 学 Apple Music：内容往下翻的时候，底部播放条收缩进 Tab 栏；
// 往回翻一点就重新展开。靠一个共享的 hub 让页面和 DockBar 通信。

final class ScrollHub: ObservableObject {
    @Published var collapsed = false
}

struct ScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// iOS 17 走的哨兵（iOS 18 有官方 API，用不上它了）。
/// 注意高度给 1 而不是 0：0 高度的视图 SwiftUI 可能直接跳过不布局，
/// GeometryReader 的 body 不执行，preference 就永远不上报。
struct ScrollTopSentinel: View {
    var body: some View {
        GeometryReader { g in
            Color.clear.preference(
                key: ScrollOffsetKey.self,
                value: g.frame(in: .global).minY
            )
        }
        .frame(height: 1)
        .opacity(0)
        .allowsHitTesting(false)
    }
}

private struct ScrollCollapseTracker: ViewModifier {
    @EnvironmentObject private var hub: ScrollHub

    /// 见过的最靠上的位置。contentOffset 往下滚会变大，所以这里记最小值。
    @State private var top: CGFloat = .greatestFiniteMagnitude
    @State private var lastY: CGFloat = -.greatestFiniteMagnitude

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            // 官方 API：直接读 ScrollGeometry，不依赖 preference 从 ScrollView 里往外传。
            // 之前那套「零高度哨兵 + onPreferenceChange」在 iOS 18 上压根没被触发过，
            // 所以播放条一直不收——不是阈值不对，是信号根本没到。
            content.onScrollGeometryChange(for: CGFloat.self) { geo in
                geo.contentOffset.y
            } action: { _, y in
                apply(y)
            }
        } else {
            // iOS 17：全局坐标 minY 往下滚会变小，取负号统一成「往下滚变大」
            content.onPreferenceChange(ScrollOffsetKey.self) { minY in
                apply(-minY)
            }
        }
    }

    private func apply(_ y: CGFloat) {
        guard y.isFinite, y != lastY else { return }
        lastY = y
        if y < top { top = y }

        // 往下翻超过 44pt 收起；回到顶部附近 12pt 内展开
        let drop = y - top
        if drop > 44, !hub.collapsed {
            set(true)
        } else if drop < 12, hub.collapsed {
            set(false)
        }
    }

    private func set(_ value: Bool) {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
            hub.collapsed = value
        }
    }
}

extension View {
    /// 加在 ScrollView 上；iOS 17 还要在内容顶部放一个 ScrollTopSentinel()
    func trackScrollCollapse() -> some View {
        modifier(ScrollCollapseTracker())
    }
}
