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

/// 放在滚动内容最顶部，高度 0，只负责把当前偏移量报上去。
/// 用 .global 而不是命名坐标空间：命名空间在 ScrollView 上偶尔取不到值，
/// 全局坐标一定有效，用「相对最高点下移了多少」来判断方向更稳。
struct ScrollTopSentinel: View {
    var body: some View {
        GeometryReader { g in
            Color.clear.preference(
                key: ScrollOffsetKey.self,
                value: g.frame(in: .global).minY
            )
        }
        .frame(height: 0)
    }
}

private struct ScrollCollapseTracker: ViewModifier {
    @EnvironmentObject private var hub: ScrollHub
    /// 记录见过的最大 minY（= 回到顶部时的位置）
    @State private var top: CGFloat = -.greatestFiniteMagnitude

    func body(content: Content) -> some View {
        content.onPreferenceChange(ScrollOffsetKey.self) { y in
            guard y != 0 else { return }
            if y > top { top = y }

            // 往下翻超过 44pt 收起；回到顶部附近 12pt 内展开
            let drop = top - y
            if drop > 44, !hub.collapsed {
                set(true)
            } else if drop < 12, hub.collapsed {
                set(false)
            }
        }
    }

    private func set(_ v: Bool) {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
            hub.collapsed = v
        }
    }
}

extension View {
    /// 加在 ScrollView 上；内容顶部还要放一个 ScrollTopSentinel()
    func trackScrollCollapse() -> some View {
        modifier(ScrollCollapseTracker())
    }
}
