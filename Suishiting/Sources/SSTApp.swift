import SwiftUI

@main
struct SuishitingApp: App {
    @ObservedObject private var library = Library.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(colorScheme)
                .onAppear {
                    Player.shared.restore()
                    Task { await ScriptEngine.shared.bootstrap() }
                }
        }
    }

    private var colorScheme: ColorScheme? {
        switch library.appearance {
        case .light: return .light
        case .dark: return .dark
        case .system: return nil
        }
    }
}

struct RootView: View {
    @ObservedObject private var library = Library.shared
    @ObservedObject private var player = Player.shared
    @Namespace private var np
    @State private var tab = 0
    @State private var showPlayer = false

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack { HomeView() }
                .toolbar(.hidden, for: .tabBar).tag(0)
            NavigationStack { ChartsView() }
                .toolbar(.hidden, for: .tabBar).tag(1)
            NavigationStack { LibraryView() }
                .toolbar(.hidden, for: .tabBar).tag(2)
        }
        .background(SST.bg)
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                if player.current != nil {
                    MiniBar(ns: np, expanded: showPlayer, open: { showPlayer = true })
                        .padding(.horizontal, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                FloatingTab(selection: $tab)
            }
            .padding(.bottom, 8)
        }
        .overlay {
            if showPlayer {
                PlayerView(ns: np, onClose: { showPlayer = false })
                    .transition(.opacity)
                    .zIndex(3)
            }
        }
        .animation(.spring(response: 0.52, dampingFraction: 0.88), value: showPlayer)
        .animation(.easeInOut(duration: 0.22), value: player.current?.id)
    }
}

/// 没有命名空间时退化为普通视图，避免可选绑定到处写 if
extension View {
    @ViewBuilder func npMatch(_ id: String, _ ns: Namespace.ID?, isSource: Bool) -> some View {
        if let ns = ns {
            self.matchedGeometryEffect(id: id, in: ns, isSource: isSource)
        } else {
            self
        }
    }
}

// MARK: - 迷你播放条
struct MiniBar: View {
    @ObservedObject private var player = Player.shared
    var ns: Namespace.ID?
    var expanded: Bool
    var open: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            CoverView(url: player.current?.cover ?? "", size: 44, radius: 10)
                .npMatch("npcover", ns, isSource: !expanded)
            VStack(alignment: .leading, spacing: 2) {
                Text(player.current?.name ?? "").font(SST.font(13.5, .bold))
                    .foregroundStyle(SST.ink).lineLimit(1)
                Text(player.status.isEmpty ? (player.current?.artist ?? "") : player.status)
                    .font(SST.font(11)).foregroundStyle(SST.sub).lineLimit(1)
            }
            Spacer(minLength: 6)
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .foregroundStyle(SST.ink).frame(width: 30, height: 30)
            }
            Button { player.next() } label: {
                Image(systemName: "forward.fill")
                    .foregroundStyle(SST.sub).frame(width: 30, height: 30)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 56)
        .glass(27, tint: 1)
        .overlay(alignment: .bottomLeading) {
            GeometryReader { geo in
                Capsule().fill(SST.accent)
                    .frame(width: max(0, geo.size.width * progress), height: 2)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
    }

    private var progress: CGFloat {
        guard player.duration > 0 else { return 0 }
        return CGFloat(min(1, max(0, player.currentTime / player.duration)))
    }
}

// MARK: - 悬浮玻璃 Tab
struct FloatingTab: View {
    @Binding var selection: Int
    private let items: [(String, String)] = [
        ("house.fill", "主页"), ("chart.bar.fill", "排行榜"), ("music.note.list", "我的")
    ]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<items.count, id: \.self) { i in
                Button {
                    selection = i
                } label: {
                    Image(systemName: items[i].0)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(selection == i ? SST.accent : SST.sub)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(items[i].1)
            }
        }
        .padding(.horizontal, 8)
        .frame(width: 268, height: 54)
        .glass(27, tint: 1)
    }
}
