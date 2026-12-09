import SwiftUI

// MARK: - iOS 26 原生底部栏
//
// 之前几轮我一直在自己实现「滚动收缩」：算 contentOffset、调阈值、
// 处理橡皮筋回弹、对齐高度……其实这套能力 iOS 26 直接给了 TabView：
//
//   · `.tabBarMinimizeBehavior(.onScrollDown)` —— 向下滚动时 TabBar 自动最小化，
//     向上滚动自动恢复。方向、阈值、回弹全由系统判断，不需要自己算。
//   · `.tabViewBottomAccessory { }` —— 在 TabBar 上方停靠一个播放条。
//     最小化时系统会把它缩进 TabBar 那一行，当前 tab 收成圆钮，高度自动对齐。
//
// Apple Music 在 iOS 26 上用的就是这同一套 API。
@available(iOS 26.0, *)
struct ModernRoot: View {
    @State private var tab: AppTab = .home
    @State private var showPlayer = false
    @State private var showQueue = false
    @StateObject private var hub = ScrollHub()
    @ObservedObject private var engine = MusicEngine.shared
    @Namespace private var playerNS

    var body: some View {
        TabView(selection: $tab) {
            Tab("主页", systemImage: "house", value: AppTab.home) {
                HomeView()
            }
            Tab("排行榜", systemImage: "chart.bar", value: AppTab.rank) {
                RankView()
            }
            Tab("我的", systemImage: "heart", value: AppTab.mine) {
                MineView()
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory {
            // 没在播的时候不显示——Apple Music 也是这样，
            // 空着一条「未播放」反而占地方
            if engine.current != nil {
                MiniBar(
                    onTap: { showPlayer = true },
                    onOpenQueue: { showQueue = true },
                    glass: false
                )
                .modifier(PlayerTransitionSource(ns: playerNS))
            }
        }
        .environmentObject(hub)
        .fullScreenCover(isPresented: $showPlayer) {
            PlayerView(onClose: { showPlayer = false }, allowsDrag: false)
                .navigationTransition(.zoom(sourceID: PlayerAnchor.nowPlaying, in: playerNS))
        }
        .sheet(isPresented: $showQueue) {
            QueueSheet().presentationDetents([.medium, .large])
        }
        .task {
            _ = Diag.shared
            RemoteSources.shared.refreshQuietly()
            URLCache.shared = URLCache(
                memoryCapacity: 64 * 1024 * 1024,
                diskCapacity: 512 * 1024 * 1024,
                diskPath: "suishiting-images"
            )
        }
    }
}
