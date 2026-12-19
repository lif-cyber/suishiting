import SwiftUI

enum AppTab: String, CaseIterable, Identifiable {
    case home, rank, mine, search
    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "主页"
        case .rank: return "排行榜"
        case .mine: return "我的"
        case .search: return "搜索"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .rank: return "chart.bar.fill"
        case .mine: return "person.crop.circle.fill"
        case .search: return "magnifyingglass"
        }
    }

    /// 未选中用描边版，选中才变实心——Apple Music 就是这个切换
    var iconOutline: String {
        switch self {
        case .home: return "house"
        case .rank: return "chart.bar"
        case .mine: return "person.crop.circle"
        case .search: return "magnifyingglass"
        }
    }
}

/// 全局当前 tab。空态里的“去主页逛逛”和以后任何跨页跳转都从这里改，
/// 两个根视图（iOS 26 / 旧版）共用同一个状态。
final class AppRouter: ObservableObject {
    static let shared = AppRouter()
    @Published var tab: AppTab = .home
    /// 首页不再有搜索框，点话题胶囊/兜底搜索时把关键词交给搜索页：
    /// 先写这个、再切到搜索 tab，搜索页出现后自动带词搜一次。
    @Published var searchSeed: String = ""
    /// 系统搜索框（TabView 上的 .searchable）绑的文本。
    /// 搜索标签要真正并进底部那条，system 要求 role: .search + TabView 上的 searchable 配套。
    @Published var searchText: String = ""
    /// 请求打开播放页。列表里点到的正好是正在播的那一行时用它——
    /// 根视图监听后把播放页浮起来，不再走一次「重载重播」。
    @Published var playerRequestTick: Int = 0
    func requestOpenPlayer() { playerRequestTick &+= 1 }
}

/// 入口分流：iOS 26 用系统的 TabView（原生最小化 + bottom accessory），
/// 低版本用自绘的底部栏。两条路的观感差距就在于「收起」是系统算的还是我算的。
struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if #available(iOS 26.0, *) {
                ModernRoot()
            } else {
                LegacyRoot()
            }
        }
        // 切后台/被划掉前再兜底落一次盘：收藏、歌单、偏好、播放进度
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                Library.shared.flush()
                MusicEngine.shared.saveStateNow()
            }
        }
    }
}

struct LegacyRoot: View {
    @ObservedObject private var router = AppRouter.shared
    @State private var showPlayer = false
    @StateObject private var hub = ScrollHub()
    @ObservedObject private var engine = MusicEngine.shared

    /// 迷你播放条和播放页共用。iOS 18 的 zoom 转场靠这个 Namespace 配对。
    @Namespace private var playerNS

    var body: some View {
        // iOS 18 起用系统 zoom 转场：封面从播放条的矩形连续放大成全屏，
        // 圆角、裁剪、阴影、以及「拖到一半能反悔」的交互全部由系统实现。
        // 这是 Apple Music 自己在 iOS 18 用的同一套。
        if #available(iOS 18.0, *) {
            shell
                .fullScreenCover(isPresented: $showPlayer) {
                    PlayerView(onClose: { showPlayer = false }, allowsDrag: false)
                        .navigationTransition(.zoom(sourceID: PlayerAnchor.nowPlaying, in: playerNS))
                }
        } else {
            shell
                .overlay { legacyPlayer }
                .animation(.spring(response: 0.42, dampingFraction: 0.88), value: showPlayer)
        }
    }

    private var shell: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()

            content
                .environmentObject(hub)
                .transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.18), value: router.tab)
        .onChange(of: router.tab) { _, _ in Haptics.selection() }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !hidesDock {
                DockBar(
                    tab: $router.tab,
                    // 没有正在播放的歌时，收缩态没有意义（中间只会显示「未播放」），
                    // 所以这时候强制保持展开
                    collapsed: hub.collapsed && engine.current != nil,
                    playerNS: playerNS,
                    onOpenQueue: { QueueSheet.present() }
                ) {
                    showPlayer = true
                }
                .transition(.opacity)
            }
        }
        .task {
            // 先把诊断日志在主线程读起来，避免第一次搜索时从后台线程初始化
            _ = Diag.shared
            // 启动时静默拉一次音源配置；失败就用本地缓存，不打扰
            RemoteSources.shared.refreshQuietly()
            // 封面/榜单图走大一点的 URLCache，别每次进页面都重新下
            URLCache.shared = URLCache(
                memoryCapacity: 64 * 1024 * 1024,
                diskCapacity: 512 * 1024 * 1024,
                diskPath: "suishiting-images"
            )
            // 冷启动自动播放：选了「启动时播放」的榜单就放那个榜，否则按开关接上次
            MusicEngine.shared.launchAutoPlaySoon()
        }
        .onChange(of: router.playerRequestTick) { _, _ in
            guard engine.current != nil else { return }
            showPlayer = true
        }
        .onChange(of: engine.current == nil) { _, isEmpty in
            // 从「没歌」变成「有歌」时展开一次，别让用户一放歌就看到缩起来的条子
            if !isEmpty {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                    hub.collapsed = false
                }
            }
        }
    }

    /// zoom 转场在播放页关闭时还要拿播放条当落点，所以这时不能把底栏拿掉
    /// （fullScreenCover 会盖住它，看不见不影响）。只有自绘 overlay 那条路才需要隐藏。
    private var hidesDock: Bool {
        if #available(iOS 18.0, *) { return false }
        return showPlayer
    }

    @ViewBuilder
    private var legacyPlayer: some View {
        if showPlayer {
            PlayerView(onClose: { showPlayer = false })
                .zIndex(2)
                .transition(
                    .asymmetric(
                        insertion: .scale(scale: 0.92, anchor: .bottom).combined(with: .opacity),
                        removal: .scale(scale: 0.95, anchor: .bottom).combined(with: .opacity)
                    )
                )
        }
    }

    @ViewBuilder
    private var content: some View {
        switch router.tab {
        case .home: HomeView()
        case .rank: RankView()
        case .mine: MineView()
        case .search: SearchPage()
        }
    }
}
