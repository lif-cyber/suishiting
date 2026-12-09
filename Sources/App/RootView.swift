import SwiftUI

enum AppTab: String, CaseIterable, Identifiable {
    case home, rank, mine
    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "主页"
        case .rank: return "排行榜"
        case .mine: return "我的"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .rank: return "chart.bar.fill"
        case .mine: return "heart.fill"
        }
    }

    /// 未选中用描边版，选中才变实心——Apple Music 就是这个切换
    var iconOutline: String {
        switch self {
        case .home: return "house"
        case .rank: return "chart.bar"
        case .mine: return "heart"
        }
    }
}

struct RootView: View {
    @State private var tab: AppTab = .home
    @State private var showPlayer = false
    @StateObject private var hub = ScrollHub()
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var engine = MusicEngine.shared

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            content
                .environmentObject(hub)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // 原网页底部是不带底的浮动层，内容能从胶囊两侧透出来，所以这里不能加背景
            DockBar(tab: $tab, collapsed: hub.collapsed, onOpenPlayer: { showPlayer = true })
        }
        .fullScreenCover(isPresented: $showPlayer) {
            PlayerView()
        }
        .task {
            // 启动时静默拉一次音源配置；失败就用本地缓存，不打扰
            RemoteSources.shared.refreshQuietly()
        }
        .onChange(of: phase) { _, now in
            // 从锁屏点开（或从桌面回来）时，只要在播就直接进播放页——
            // 系统卡片点封面本来就会打开 App，这里把「打开后看到歌词」补齐。
            if now == .active, engine.current != nil, engine.isPlaying, !showPlayer {
                showPlayer = true
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .home: HomeView()
        case .rank: RankView()
        case .mine: MineView()
        }
    }
}
