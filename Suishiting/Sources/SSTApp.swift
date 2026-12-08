import SwiftUI

@main
struct SuishitingApp: App {
    @ObservedObject private var library = Library.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(colorScheme)
                .onAppear { Player.shared.restore() }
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
    @State private var tab = 0
    @State private var showPlayer = false

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch tab {
                case 0: NavigationStack { HomeView() }
                case 1: NavigationStack { ChartsView() }
                default: NavigationStack { LibraryView() }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack(spacing: 8) {
                if player.current != nil {
                    MiniBar(open: { showPlayer = true })
                        .padding(.horizontal, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                FloatingTab(selection: $tab)
            }
            .padding(.bottom, 8)
        }
        .background(SST.bg)
        .tint(SST.accent)
        .fullScreenCover(isPresented: $showPlayer) { PlayerView() }
        .animation(.easeInOut(duration: 0.22), value: player.current?.id)
    }
}

// MARK: - 迷你播放条
struct MiniBar: View {
    @ObservedObject private var player = Player.shared
    var open: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            CoverView(url: player.current?.cover ?? "", size: 44, radius: 10)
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
