import SwiftUI
import UIKit

/// 底部浮动容器：迷你播放条 + 胶囊 Tab 栏
/// 尺寸对照原网页 .dockwrap / .tabbar / .mini：
///   .dockwrap  左右各留 10px，底部 6px + 安全区
///   .tabbar    浮动胶囊，高 64，圆角 999
///   .mini 封面 46×46 圆角 9，标题 14.5 semibold，副标题 12，顶部进度线 2px
struct DockBar: View {
    @Binding var tab: AppTab
    var collapsed: Bool = false
    /// iOS 18 的 zoom 转场要把播放条当「源视图」，这里把 Namespace 传进来
    var playerNS: Namespace.ID? = nil
    var onOpenQueue: () -> Void = {}
    var onOpenPlayer: () -> Void

    var body: some View {
        Group {
            if collapsed {
                // 收起：播放条缩到中间，左右各剩一个圆形入口（苹果是 主页 / 搜索，我们是 主页 / 我的）
                HStack(spacing: 9) {
                    roundTab(.home)
                    MiniPill(onTap: onOpenPlayer, playerNS: playerNS)
                    roundTab(.mine)
                }
                .transition(.opacity)
            } else {
                VStack(spacing: 8) {
                    MiniBar(onTap: onOpenPlayer, onOpenQueue: onOpenQueue, playerNS: playerNS)
                    TabBar(selection: $tab)
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
        .animation(.spring(response: 0.38, dampingFraction: 0.84), value: collapsed)
    }

    private func roundTab(_ item: AppTab) -> some View {
        let on = tab == item
        return Button {
            guard !on else { return }
            withAnimation(.spring(response: 0.34, dampingFraction: 0.62)) { tab = item }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            Image(systemName: on ? item.icon : item.iconOutline)
                .font(.system(size: Theme.size(19), weight: on ? .semibold : .regular))
                .foregroundStyle(on ? Theme.tint : Theme.label2)
                .frame(width: 54, height: 54)
                .glassSurface(Circle())
        }
        .buttonStyle(SpringPressStyle(pressed: 0.88))
    }
}

// MARK: - 收起态的小胶囊

struct MiniPill: View {
    @ObservedObject private var engine = MusicEngine.shared
    var onTap: () -> Void = {}
    /// zoom 转场的源标记，由 DockBar 传进来（Namespace 必须在同一个）
    var playerNS: Namespace.ID? = nil
    @GestureState private var pressed = false

    var body: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.fill)
                if let art = engine.artwork {
                    Image(uiImage: art)
                        .resizable()
                        .scaledToFill()
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: Theme.size(12)))
                        .foregroundStyle(Theme.label3)
                }
            }
            .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 0) {
                Text(engine.current?.name ?? "未在播放")
                    .font(.system(size: Theme.size(13), weight: .semibold))
                    .foregroundStyle(Theme.label)
                    .lineLimit(1)
                if let a = engine.current?.artist, !a.isEmpty {
                    Text(a)
                        .font(.system(size: Theme.size(10)))
                        .foregroundStyle(Theme.label2)
                        .lineLimit(1)
                }
            }

            Button {
                guard engine.current != nil else { return }
                engine.toggle()
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } label: {
                Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: Theme.size(14), weight: .semibold))
                    .foregroundStyle(Theme.label)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(engine.current == nil)
        }
        .padding(.leading, 8)
        .padding(.trailing, 12)
        // 夹在左右两个 54pt 圆钮之间：高度必须一致，
        // 不然收起来就是「一个大圆、一个扁条」，很显眼
        .frame(maxWidth: .infinity)
        .frame(height: 54)
        .glassSurface(Capsule(style: .continuous))
        .overlay(alignment: .bottom) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.09))
                    Capsule()
                        .fill(Theme.tint)
                        .frame(width: max(0, geo.size.width * engine.progress))
                }
            }
            .frame(height: 2)
            .padding(.horizontal, 14)
            .padding(.bottom, 3)
            .opacity(engine.current == nil ? 0 : 1)
            .allowsHitTesting(false)
        }
        .contentShape(Capsule())
        .onTapGesture { if engine.current != nil { onTap() } }
        .modifier(PlayerTransitionSource(ns: playerNS))
    }
}

// MARK: - 迷你播放条

struct MiniBar: View {
    @ObservedObject private var engine = MusicEngine.shared
    var onTap: () -> Void = {}
    var onOpenQueue: () -> Void = {}
    /// iOS 26 的 TabView bottom accessory 自带胶囊底，这时候不要自己再画一层
    var glass: Bool = true
    /// zoom 转场的源标记。Namespace 由 RootView 持有并传进来，
    /// 源和 fullScreenCover 的目标必须用同一个 Namespace 的同一个 id。
    var playerNS: Namespace.ID? = nil
    /// Apple Music 的迷你条按下时整条会轻微内缩，给一点触觉上的重量
    @GestureState private var pressed = false

    private let thumbSide: CGFloat = 36

    var body: some View {
        HStack(spacing: 6) {
            // 「点整条进播放页」必须用 Button，不能用 onTapGesture：
            // tabViewBottomAccessory 是系统托管的容器，普通手势识别器在里面
            // 收不到 touch（表现就是点了完全没反应）；Button 走的是 UIControl
            // 那条路，苹果自己的 accessory 示例放的也是 Button。
            // 同时只让左侧这块（封面+文字+空白）可点，右侧三个图标各管各的，
            // 避免嵌套 Button 和「点播放键却进了播放页」。
            Button {
                guard engine.current != nil else { return }
                onTap()
            } label: {
                HStack(spacing: 10) {
                    cover

                    VStack(alignment: .leading, spacing: 1) {
                        Text(engine.current?.name ?? "未在播放")
                            .font(.system(size: Theme.size(13.5), weight: .semibold))
                            .foregroundStyle(Theme.label)
                            .lineLimit(1)

                        // 歌词行：换句时上一行往上滚出、新行从下面淡入，
                        // 不是在原地「跳」一下。高度固定住，免得换句时整个条子抖。
                        if engine.current != nil {
                        ZStack(alignment: .leading) {
                            Text(subtitle)
                                .font(.system(size: Theme.size(11)))
                                .foregroundStyle(Theme.label2)
                                .lineLimit(1)
                                .id(subtitle)
                                .transition(
                                    .asymmetric(
                                        insertion: .move(edge: .bottom).combined(with: .opacity),
                                        removal: .move(edge: .top).combined(with: .opacity)
                                    )
                                )
                        }
                        .frame(height: 14, alignment: .leading)
                        .clipped()
                        .animation(.easeInOut(duration: 0.3), value: subtitle)
                        }
                    }

                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(engine.current == nil)

            // 右侧三键：图标大小不变，命中区统一撑到 44pt，手指不用瞄准
            HStack(spacing: 0) {
                // 播放列表
                Button {
                    guard engine.current != nil else { return }
                    onOpenQueue()
                } label: {
                    Image(systemName: "music.note.list")
                        .font(.system(size: Theme.size(14)))
                        .foregroundStyle(Theme.label)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(engine.current == nil)
                .accessibilityLabel("播放队列")

                Button {
                    guard engine.current != nil else { return }
                    engine.toggle()
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    Group {
                        if engine.isLoading {
                            ProgressView().tint(Theme.label)
                        } else {
                            Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: Theme.size(16)))
                                .foregroundStyle(Theme.label)
                        }
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(engine.current == nil)
                .accessibilityLabel(engine.isPlaying ? "暂停" : "播放")

                // 下一曲
                Button {
                    guard engine.current != nil else { return }
                    engine.next()
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: Theme.size(14)))
                        .foregroundStyle(Theme.label)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(engine.current == nil)
                .accessibilityLabel("下一首")
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 2)
        .padding(.vertical, 0)
        .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous), enabled: glass)
        .overlay(alignment: .bottom) {
            progressLine
        }
        // 整条作为 zoom 转场的「源」：系统拿它的矩形做变形起点，
        // 关播放页时也从这里缩回去。
        .modifier(PlayerTransitionSource(ns: playerNS))
    }

    private var subtitle: String {
        guard let s = engine.current else { return "搜索一首歌开始" }
        if engine.isLoading { return "加载中…" }

        // 「播放条显示歌词」打开时优先显示当前歌词行（网页版就是这个行为）
        if Library.shared.prefs.lyricInBar,
           engine.lyricLines.indices.contains(engine.lineIndex) {
            let line = engine.lyricLines[engine.lineIndex].text
            if !line.isEmpty { return line }
        }
        if !s.artist.isEmpty { return s.artist }
        return "未知歌手"
    }

    /// 贴底的一条细进度。Apple Music 的小播放条就是这样：
    /// 圆角胶囊内部、左右留白、宽度随进度走，不抢视觉。
    private var progressLine: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.09))
                Capsule()
                    .fill(Theme.tint)
                    .frame(width: max(0, min(geo.size.width, geo.size.width * engine.progress)))
            }
        }
        .frame(height: 2.5)
        .padding(.horizontal, 16)
        .padding(.bottom, 5)
        .opacity(engine.current == nil ? 0 : 1)
        .animation(.linear(duration: 0.25), value: engine.progress)
        .allowsHitTesting(false)
    }

    private var cover: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Theme.fill)
                .overlay(
                    Image(systemName: "music.note")
                        .font(.system(size: Theme.size(16), weight: .medium))
                        .foregroundStyle(Theme.label3)
                )

            if let art = engine.artwork {
                Image(uiImage: art)
                    .resizable()
                    .scaledToFill()
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .transition(.opacity)
            }
        }
        .frame(width: thumbSide, height: thumbSide)
        .animation(.easeOut(duration: 0.2), value: engine.artwork)
    }
}

// MARK: - 胶囊 Tab 栏

struct TabBar: View {
    @Binding var selection: AppTab

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases) { item in
                let on = selection == item

                Button {
                    guard !on else { return }
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.62)) {
                        selection = item
                    }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: on ? item.icon : item.iconOutline)
                            .font(.system(size: Theme.size(20), weight: on ? .semibold : .regular))
                            // 选中放大、未选中小一号：Apple Music 的手感
                            .scaleEffect(on ? 1.14 : 0.96)
                            .animation(.spring(response: 0.34, dampingFraction: 0.58), value: on)

                        Text(item.title)
                            .font(.system(size: Theme.size(10), weight: on ? .semibold : .medium))
                            .scaleEffect(on ? 1.02 : 1)
                            .animation(.spring(response: 0.34, dampingFraction: 0.58), value: on)
                    }
                    .foregroundStyle(on ? Theme.tint : Theme.label2)
                    .frame(maxWidth: .infinity)
                    .frame(height: 64)
                    .contentShape(Rectangle())
                }
                .buttonStyle(SpringPressStyle(pressed: 0.86))
            }
        }
        .glassSurface(Capsule(style: .continuous))
    }
}
