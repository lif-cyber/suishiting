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
}

struct RootView: View {
    @State private var tab: AppTab = .home
    @State private var showPlayer = false

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            content
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                MiniBar { showPlayer = true }
                TabBar(selection: $tab)
            }
            .background(.bar, ignoresSafeAreaEdges: .bottom)
        }
        .fullScreenCover(isPresented: $showPlayer) {
            PlayerView()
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
