import SwiftUI

// MARK: - iOS 26 原生底部栏
//
// 之前几轮我一直在自己实现「滚动收缩」：算 contentOffset、调阈值、
// 处理橡皮筋回弹、对齐高度……其实这套能力 iOS 26 直接给了 TabView：
//
//   · `.tabBarMinimizeBehavior(.onScrollDown)` —— 向下滚动时 TabBar 自动最小化，
//     向上滚动自动恢复。方向、阈值、回弹全由系统判断。
//   · `.tabViewBottomAccessory { }` —— 在 TabBar 上方停靠一个播放条。
//     最小化时系统会把它缩进 TabBar 那一行，当前 tab 收成圆钮，高度自动对齐。
//   · `TabRole.prominent` —— 官方文档：「只有一个标签能获得 prominent 处理；
//     没有 .prominent 时，.search 标签默认获得」。最小化后它和当前 tab 一起留在屏幕上。
//     苹果的 Music 是靠一个 role: .search 的标签占住右边，我们把它给「我的」。
//
// Apple Music 在 iOS 26 上用的就是这套。
@available(iOS 26.0, *)
struct ModernRoot: View {
    @State private var tab: AppTab = .home
    @State private var showPlayer = false
    @State private var showQueue = false
    @StateObject private var hub = ScrollHub()
    @ObservedObject private var engine = MusicEngine.shared
    @Namespace private var playerNS

    var body: some View {
        ZStack {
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
                // role: .search 是唯一能在最小化后保留下来的标签。
                // 苹果的 Music 右边那个圆钮就是它——原本想给「我的」用
                // TabRole.prominent，但 Xcode 26 的 SDK 里还没有这个符号。
                Tab(value: AppTab.search, role: .search) {
                    SearchPage()
                }
            }
            .tabBarMinimizeBehavior(.onScrollDown)
            .tabViewBottomAccessory {
                if engine.current != nil {
                    MiniBar(
                        onTap: { showPlayer = true },
                        onOpenQueue: { showQueue = true },
                        glass: false
                    )
                    // accessory 是系统容器，里面单靠 MiniBar 自己的 onTapGesture
                    // 有时收不到点击（内容被裁剪后命中区变空），外面再兜一层
                    .contentShape(Rectangle())
                    .onTapGesture { showPlayer = true }
                }
            }
            .environmentObject(hub)

            // 播放页不走 fullScreenCover 了。
            // 它在 TabView 容器里连着两次静默失败（点了完全没反应，
            // 连错误都没有），继续猜没有意义。直接叠一层最可靠。
            if showPlayer {
                PlayerView(onClose: { showPlayer = false })
                    .zIndex(10)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: showPlayer)
        // 放在 TabView 外层：挂在 TabView 上时，presentation 会和它自己的
        // 容器打架，表现就是「点了没反应」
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
