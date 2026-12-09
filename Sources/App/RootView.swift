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
                .transition(.opacity)

            // 播放页不做 fullScreenCover：那样只能从底部硬滑上来。
            // 改成自己做一层，从底部放大 + 淡入，观感接近 Apple Music。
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
        // Apple Music 的打开/收起大约是 0.42s、略带过冲的弹簧
        .animation(.spring(response: 0.42, dampingFraction: 0.88), value: showPlayer)
        .animation(.easeInOut(duration: 0.18), value: tab)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // 播放页打开时把底栏收起来——以前是 fullScreenCover 盖住整屏，
            // 现在改成 overlay，不隐藏的话胶囊会压在播放页上
            if !showPlayer {
                DockBar(tab: $tab, collapsed: hub.collapsed, onOpenPlayer: { showPlayer = true })
                    .transition(.opacity)
            }
        }
        .task {
            // 启动时静默拉一次音源配置；失败就用本地缓存，不打扰
            RemoteSources.shared.refreshQuietly()
            // 封面/榜单图走大一点的 URLCache，别每次进页面都重新下
            URLCache.shared = URLCache(
                memoryCapacity: 64 * 1024 * 1024,
                diskCapacity: 512 * 1024 * 1024,
                diskPath: "suishiting-images"
            )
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
