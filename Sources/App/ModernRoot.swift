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
    @ObservedObject private var router = AppRouter.shared
    @State private var showPlayer = false
    @State private var showQueue = false
    @StateObject private var hub = ScrollHub()
    @ObservedObject private var engine = MusicEngine.shared
    @Namespace private var playerNS

    var body: some View {
        TabView(selection: $router.tab) {
            Tab("主页", systemImage: "house", value: AppTab.home) {
                HomeView()
            }
            Tab("排行榜", systemImage: "chart.bar", value: AppTab.rank) {
                RankView()
            }
            Tab("我的", systemImage: "person.crop.circle", value: AppTab.mine) {
                MineView()
            }
            // role: .search 是唯一能在最小化后保留下来的标签。
            // 苹果的 Music 右边那个圆钮就是它——原本想给「我的」用
            // TabRole.prominent，但 Xcode 26 的 SDK 里还没有这个符号。
            // 四个标签连成一条，不再把搜索拆成右侧独立圆钮。
            // role: .search 会让系统把这个标签单独摘出来（Apple Music 那种右边一个圆钮），
            // 用户要的是一整条四个并排，所以用普通标签。
            Tab("搜索", systemImage: "magnifyingglass", value: AppTab.search) {
                SearchPage()
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .onChange(of: router.tab) { _, _ in Haptics.selection() }
        .tabViewBottomAccessory {
            if engine.current != nil {
                MiniBar(
                    onTap: openPlayer,
                    onOpenQueue: { showQueue = true },
                    glass: false,
                    playerNS: playerNS
                )
            }
        }
        .environmentObject(hub)
        // 播放页：iOS 18 的系统 zoom 转场。
        //
        // 之前两次「点了没反应」不是转场本身的问题，是两个前提没满足：
        //   1. 源视图从没打上 matchedTransitionSource（playerNS 声明了但没人用），
        //      zoom 拿不到起点，系统只能干瞪眼；
        //   2. 触发用的是 onTapGesture，而 accessory 是系统托管的容器，
        //      普通手势识别器在里面收不到 touch —— 连 showPlayer 都没被置上。
        // 现在源在 MiniBar 上（同一 Namespace、同一 id），触发走 Button，
        // fullScreenCover 挂在 TabView 这一层，系统拿得到两端的几何。
        .fullScreenCover(isPresented: $showPlayer) {
            PlayerView(onClose: closePlayer, allowsDrag: false)
                .onAppear {
                    Diag.shared.record(source: "ui", op: "player.cover", ok: true, ms: 0, detail: "presented")
                }
                .navigationTransition(.zoom(sourceID: PlayerAnchor.nowPlaying, in: playerNS))
        }
        .sheet(isPresented: $showQueue) {
            QueueSheet().presentationDetents([.large])
        }
        .task {
            _ = Diag.shared
            RemoteSources.shared.refreshQuietly()
            URLCache.shared = URLCache(
                memoryCapacity: 64 * 1024 * 1024,
                diskCapacity: 512 * 1024 * 1024,
                diskPath: "suishiting-images"
            )
            // 冷启动自动播放：选了「启动时播放」的榜单就放那个榜，否则按开关接上次
            MusicEngine.shared.launchAutoPlaySoon()
        }
    }

    private func openPlayer() {
        // 留一条埋点：万一还是打不开，诊断页能分清是「没点到」还是「没弹出来」
        Diag.shared.record(source: "ui", op: "player.tap", ok: true, ms: 0, detail: "accessory")
        showPlayer = true
    }

    private func closePlayer() {
        showPlayer = false
    }
}
