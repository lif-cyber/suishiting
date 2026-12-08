import SwiftUI
import UIKit

/// 底部迷你播放条：绑定真实播放内核
struct MiniBar: View {
    @ObservedObject private var engine = MusicEngine.shared
    var onTap: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            // 顶部细进度线，不占布局高度
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Theme.sep)
                    Rectangle()
                        .fill(Theme.tint)
                        .frame(width: max(0, geo.size.width * engine.progress))
                }
            }
            .frame(height: 1.5)

            HStack(spacing: 12) {
                cover

                VStack(alignment: .leading, spacing: 2) {
                    Text(engine.current?.name ?? "未播放")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.label)
                        .lineLimit(1)
                    Text(engine.current.map { s in
                        s.artist.isEmpty ? (engine.isLoading ? "加载中…" : "未知歌手") : s.artist
                    } ?? "选择一首歌开始")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.label2)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                Button {
                    guard engine.current != nil else { return }
                    engine.toggle()
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 19))
                        .foregroundStyle(Theme.label)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(engine.current == nil)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
        }
        .contentShape(Rectangle())
        .onTapGesture { if engine.current != nil { onTap() } }
    }

    @ViewBuilder
    private var cover: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Theme.fill)
                .overlay(
                    Text("♪")
                        .font(.system(size: 18, weight: .medium))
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
        .frame(width: 42, height: 42)
        .animation(.easeOut(duration: 0.2), value: engine.artwork)
    }
}

/// 底部 Tab 栏
struct TabBar: View {
    @Binding var selection: AppTab

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases) { item in
                Button {
                    guard selection != item else { return }
                    withAnimation(.easeOut(duration: 0.2)) { selection = item }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: item.icon)
                            .font(.system(size: 21, weight: .regular))
                        Text(item.title)
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(selection == item ? Theme.tint : Theme.label2)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 6)
        .padding(.bottom, 2)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Theme.sep)
                .frame(height: 0.5)
        }
    }
}
