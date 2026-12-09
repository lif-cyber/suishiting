import SwiftUI

// MARK: - 滚动收起
//
// 学 Apple Music：内容往下翻的时候，底部播放条收缩进 Tab 栏；往回翻一点就重新展开。
//
// 判断依据是「距顶部的距离」而不是「绝对 contentOffset」——
// contentOffset 在顶部并不是 0（它带着安全区偏移），拿它做减法会把
// 初始化时的那一下跳变算成「往下翻了 80pt」，一进 App 就直接是收缩态。

final class ScrollHub: ObservableObject {
    @Published var collapsed = false
}

/// 一次滚动快照。带上 contentSize 是为了识别「布局变化」——
/// 页面加载完数据后内容变高，系统会调整 contentOffset 以保持视觉位置，
/// 那一下会被误当成用户猛滑了一段，结果一进 App 就是收缩态。
private struct ScrollSnapshot: Equatable {
    var offset: CGFloat
    var size: CGFloat
}

struct ScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// iOS 17 走的哨兵（iOS 18 有官方 API，用不上它）。
/// 高度给 1 而不是 0：零尺寸视图 SwiftUI 可能直接跳过布局，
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

    /// 距顶部的距离
    @State private var last: CGFloat?
    /// 同方向累计距离，换方向就清零。
    /// 用「累计位移」而不是「绝对位置」判断，是为了避免
    /// 展开之后手指轻轻一碰又被位置阈值踢回收起态。
    @State private var upTravel: CGFloat = 0
    @State private var downTravel: CGFloat = 0
    /// iOS 17 用：见过的最大 minY
    @State private var maxMinY: CGFloat = -.greatestFiniteMagnitude
    /// 校准基准：页面刚进来时的位置
    @State private var baseline: CGFloat = .greatestFiniteMagnitude
    /// 刚进页面的前 0.4 秒不响应。
    /// 进页面时内容往往还在加载，contentSize 一变 offset 就会跳一下，
    /// 那一下会被算成「往下滑了一大段」，于是 App 一打开就是收缩态。
    @State private var startAt: Date?

    private let topZone: CGFloat = 60      // 距顶部这么近，一律展开
    private let collapseAt: CGFloat = 44   // 连续往下滚这么多才收起
    private let expandBack: CGFloat = 24   // 往回翻这么多就展开

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: ScrollSnapshot.self) { geo in
                // contentOffset 在顶部等于 -contentInsets.top，加回来才是「距顶部」
                ScrollSnapshot(
                    offset: geo.contentOffset.y + geo.contentInsets.top,
                    size: geo.contentSize.height
                )
            } action: { old, new in
                guard new.offset.isFinite else { return }

                // 内容高度变了 → 这次的 offset 跳动是布局造成的，不是手指滑的
                if abs(new.size - old.size) > 1 {
                    last = new.offset
                    upTravel = 0
                    downTravel = 0
                    return
                }

                if new.offset < baseline { baseline = new.offset }
                applyFromTop(new.offset - baseline)
            }
        } else {
            content.onPreferenceChange(ScrollOffsetKey.self) { minY in
                guard minY.isFinite, minY != 0 else { return }
                if minY > maxMinY { maxMinY = minY }
                // 全局 minY 往里滚会变小，取反才和「距顶部」同向
                applyFromTop(maxMinY - minY)
            }
        }
    }

    private func applyFromTop(_ distance: CGFloat) {
        guard distance.isFinite else { return }

        // 预热：进页面的头几帧只看不判
        if startAt == nil { startAt = Date() }
        if let startAt, Date().timeIntervalSince(startAt) < 0.4 {
            last = distance
            return
        }

        apply(distance)
    }

    private func apply(_ distance: CGFloat) {

        // 贴顶一律展开。这一条同时兜住「松手回弹」——
        // 回弹会把距离迅速拉回顶部附近，不会再被当成一次下滑。
        if distance < topZone {
            if hub.collapsed {
                set(false)
            }
            last = distance
            upTravel = 0
            downTravel = 0
            return
        }

        guard let previous = last else {
            last = distance
            return
        }
        last = distance

        let delta = distance - previous
        // 布局跳变（切页面、数据加载完 contentSize 变了）不算滚动
        if abs(delta) > 400 {
            upTravel = 0
            downTravel = 0
            return
        }

        if delta < 0 {
            // 往回翻：累计够了就展开
            downTravel = 0
            upTravel += -delta
            if upTravel > expandBack, hub.collapsed {
                set(false)
                upTravel = 0
            }
        } else {
            // 往下翻：累计够了才收起
            upTravel = 0
            downTravel += delta
            if downTravel > collapseAt, !hub.collapsed {
                set(true)
                downTravel = 0
            }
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
