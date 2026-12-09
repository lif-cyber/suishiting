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

/// 放在滚动内容最顶部，高度 0，只负责把当前偏移量报上去
struct ScrollTopSentinel: View {
    var body: some View {
        GeometryReader { g in
            Color.clear.preference(
                key: ScrollOffsetKey.self,
                value: g.frame(in: .named("pageScroll")).minY
            )
        }
        .frame(height: 0)
    }
}

private struct ScrollCollapseTracker: ViewModifier {
    @EnvironmentObject private var hub: ScrollHub
    @State private var last: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .coordinateSpace(name: "pageScroll")
            .onPreferenceChange(ScrollOffsetKey.self) { y in
                let delta = y - last
                last = y

                // 回到顶部附近一律展开
                if y > -24 {
                    if hub.collapsed { spring(false) }
                    return
                }
                if delta < -8, !hub.collapsed {
                    spring(true)
                } else if delta > 8, hub.collapsed {
                    spring(false)
                }
            }
    }

    private func spring(_ to: Bool) {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
            hub.collapsed = to
        }
    }
}

extension View {
    /// 加在 ScrollView 上；内容顶部还要放一个 ScrollTopSentinel()
    func trackScrollCollapse() -> some View {
        modifier(ScrollCollapseTracker())
    }
}
