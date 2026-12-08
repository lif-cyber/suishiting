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

final class NavDepth: ObservableObject {
    @Published var depth: Int = 0
    func push() { depth += 1 }
    func pop() { depth = max(0, depth - 1) }
    func reset() { depth = 0 }
}

struct HideBottomBars: ViewModifier {
    @EnvironmentObject private var nav: NavDepth
    func body(content: Content) -> some View {
        content
            .onAppear { nav.push() }
            .onDisappear { nav.pop() }
    }
}

extension View {
    /// 二级页专用：进页面收起底部播放条与菜单栏，回到一级页再出现
    func hidesBottomBars() -> some View { modifier(HideBottomBars()) }
}

struct RootView: View {
    @ObservedObject private var library = Library.shared
    @ObservedObject private var player = Player.shared
    @ObservedObject private var barState = BarState.shared
    @StateObject private var nav = NavDepth()
    @Namespace private var np
    @State private var tab = 0
    @State private var showPlayer = false

    private var bottomInset: CGFloat {
        if nav.depth > 0 { return 0 }
        return 132
    }

    var body: some View {
        ZStack {
            AppBackdrop()
            TabView(selection: $tab) {
            NavigationStack { HomeView() }
                .toolbar(.hidden, for: .tabBar).tag(0)
            NavigationStack { ChartsView() }
                .toolbar(.hidden, for: .tabBar).tag(1)
            NavigationStack { LibraryView() }
                .toolbar(.hidden, for: .tabBar).tag(2)
        }
        .scaleEffect(showPlayer ? 0.94 : 1, anchor: .center)
        .clipShape(RoundedRectangle(cornerRadius: showPlayer ? 24 : 0, style: .continuous))
        .brightness(showPlayer ? -0.05 : 0)
        .background(Color.clear)
        .environmentObject(nav)
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: bottomInset) }
        }
        .preferredColorScheme(nil)
        .overlay(alignment: .bottom) {
            Group {
                if barState.compact {
                    HStack(spacing: 10) {
                        CircleTab(symbol: "house.fill", on: tab == 0) { tab = 0 }
                        Spacer(minLength: 8)
                        CompactMiniBar(ns: np, expanded: showPlayer) { showPlayer = true }
                            .frame(maxWidth: .infinity)
                        Spacer(minLength: 8)
                        CircleTab(symbol: "music.note.list", on: tab == 2) { tab = 2 }
                    }
                    .padding(.horizontal, 18)
                } else {
                    VStack(spacing: 10) {
                        MiniBar(ns: np, expanded: showPlayer, open: { showPlayer = true })
                            .opacity(showPlayer ? 0 : 1)
                            .allowsHitTesting(!showPlayer)
                            .padding(.horizontal, 12)
                        FloatingTab(selection: $tab)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .background(Color.black.opacity(0.001).contentShape(Rectangle()).onTapGesture { })
            .opacity(nav.depth > 0 ? 0 : 1)
            .allowsHitTesting(nav.depth == 0)
            .animation(.spring(response: 0.36, dampingFraction: 0.86), value: barState.compact)
            .animation(.easeInOut(duration: 0.22), value: player.current?.id)
            .animation(.easeInOut(duration: 0.2), value: nav.depth)
        }
        .overlay {
            if showPlayer {
                PlayerView(ns: np, onClose: { showPlayer = false })
                    .transition(.opacity)
                    .zIndex(3)
            }
        }
        .animation(.spring(response: 0.46, dampingFraction: 0.86), value: showPlayer)
        .onChange(of: tab) { _ in nav.reset() }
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

    private var song: Song? { player.current }

    var body: some View {
        HStack(spacing: 10) {
            CoverView(url: song?.cover ?? "", size: 44, radius: 10, letter: String((song?.name ?? "").prefix(1)))
                .npMatch("npcover", ns, isSource: !expanded)
            VStack(alignment: .leading, spacing: 2) {
                Text(song?.name ?? "未在播放").font(SST.font(13.5, .bold))
                    .foregroundStyle(song == nil ? SST.sub : SST.ink).lineLimit(1)
                Text(song == nil ? "点右边随机放一首，或去主页挑"
                     : (player.status.isEmpty ? (song?.artist ?? "") : player.status))
                    .font(SST.font(11)).foregroundStyle(SST.sub).lineLimit(1)
            }
            Spacer(minLength: 6)
            if song == nil {
                Button { player.startSomething() } label: {
                    Image(systemName: "play.fill")
                        .foregroundStyle(SST.accent).frame(width: 34, height: 30)
                }
                .buttonStyle(.plain)
            } else {
                Button { player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .foregroundStyle(SST.ink).frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                Button { player.next() } label: {
                    Image(systemName: "forward.fill")
                        .foregroundStyle(SST.sub).frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .frame(height: 58)
        .contentShape(Rectangle())
        .glass(26)
        .overlay(alignment: .bottom) {
            if song != nil {
                GeometryReader { geo in
                    let w = geo.size.width - 28
                    Capsule().fill(SST.accent.opacity(0.9))
                        .frame(width: max(0, w * progress), height: 2)
                        .offset(x: 14, y: geo.size.height - 2)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if song == nil { player.startSomething() } else { open() }
        }
    }

    private var progress: CGFloat {
        guard player.duration > 0 else { return 0 }
        return CGFloat(min(1, max(0, player.currentTime / player.duration)))
    }
}

// MARK: - 悬浮玻璃 Tab
struct FloatingTab: View {
    @Binding var selection: Int
    @Namespace private var pill
    private let items: [(String, String)] = [
        ("house.fill", "主页"), ("chart.bar.fill", "排行榜"), ("music.note.list", "我的")
    ]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<items.count, id: \.self) { i in
                Button {
                    selection = i
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: items[i].0)
                            .font(.system(size: 15, weight: .semibold))
                        Text(items[i].1).font(.system(size: 9.5, weight: .medium))
                    }
                    .foregroundStyle(selection == i ? SST.accent : SST.sub)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(items[i].1)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 56)
        .background {
            Rectangle().fill(.ultraThinMaterial)
                .overlay(alignment: .top) {
                    Rectangle().fill(SST.ink.opacity(0.06)).frame(height: 0.5)
                }
                .ignoresSafeArea(.container, edges: .bottom)
        }
    }
}


/// 收起态：两侧圆形按钮
struct CircleTab: View {
    var symbol: String
    var on: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(on ? SST.accent : SST.sub)
                .frame(width: 54, height: 54)
                .contentShape(Circle())
                .glass(26)
        }
        .buttonStyle(.plain)
    }
}

/// 收起态：中间一条很窄的播放胶囊
struct CompactMiniBar: View {
    @ObservedObject private var player = Player.shared
    var ns: Namespace.ID? = nil
    var expanded: Bool = false
    var open: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            CoverView(url: player.current?.cover ?? "", size: 34, radius: 8,
                      letter: String((player.current?.name ?? "").prefix(1)))
                .npMatch("npcover", ns, isSource: !expanded)
            if let song_ = player.current {
                Text(song_.name).font(SST.font(11.5, .semibold)).foregroundStyle(SST.ink)
                    .lineLimit(1).layoutPriority(0)
            } else {
                Text("未在播放").font(SST.font(11)).foregroundStyle(SST.sub).lineLimit(1)
            }
            Button {
                if player.current == nil { player.startSomething() } else { player.toggle() }
            } label: {
                Image(systemName: player.current == nil ? "play.fill"
                      : (player.isPlaying ? "pause.fill" : "play.fill"))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(SST.ink)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .frame(height: 52)
        .glass(26)
        .contentShape(Rectangle())
        .onTapGesture { if player.current == nil { player.startSomething() } else { open() } }
    }
}
