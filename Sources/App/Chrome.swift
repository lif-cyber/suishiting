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
    var onOpenPlayer: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            // 下拉时播放条收进 Tab 栏：高度归零 + 淡出 + 轻微下沉，Tab 栏自己不动
            MiniBar(onTap: onOpenPlayer)
                .frame(height: collapsed ? 0 : nil)
                .opacity(collapsed ? 0 : 1)
                .scaleEffect(collapsed ? 0.94 : 1, anchor: .bottom)
                .offset(y: collapsed ? 14 : 0)
                .clipped()
                .allowsHitTesting(!collapsed)
                .animation(.spring(response: 0.34, dampingFraction: 0.84), value: collapsed)

            TabBar(selection: $tab)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
    }
}

// MARK: - 迷你播放条

struct MiniBar: View {
    @ObservedObject private var engine = MusicEngine.shared
    var onTap: () -> Void = {}

    private let thumbSide: CGFloat = 46

    var body: some View {
        HStack(spacing: 12) {
            cover

            VStack(alignment: .leading, spacing: 1) {
                Text(engine.current?.name ?? "未播放")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(Theme.label)
                    .lineLimit(1)

                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.label2)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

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
                            .font(.system(size: 17))
                            .foregroundStyle(Theme.label)
                    }
                }
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(engine.current == nil)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 6)
        .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(alignment: .top) {
            progressLine
        }
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onTapGesture { if engine.current != nil { onTap() } }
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

    /// 原网页是一整条 2px 的轨道 + tint 填充，贴在最顶部，被圆角裁掉
    private var progressLine: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.primary.opacity(0.06))
                Rectangle()
                    .fill(Theme.tint)
                    .frame(width: max(0, geo.size.width * engine.progress))
            }
        }
        .frame(height: 2)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .allowsHitTesting(false)
    }

    private var cover: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Theme.fill)
                .overlay(
                    Image(systemName: "music.note")
                        .font(.system(size: 16, weight: .medium))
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
                            .font(.system(size: 20, weight: on ? .semibold : .regular))
                            // 选中放大、未选中小一号：Apple Music 的手感
                            .scaleEffect(on ? 1.14 : 0.96)
                            .animation(.spring(response: 0.34, dampingFraction: 0.58), value: on)

                        Text(item.title)
                            .font(.system(size: 10, weight: on ? .semibold : .medium))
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
