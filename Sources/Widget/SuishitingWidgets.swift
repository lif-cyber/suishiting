import ActivityKit
import SwiftUI
import WidgetKit

// MARK: - 小组件入口

@main
struct SuishitingWidgets: WidgetBundle {
    var body: some Widget {
        NowPlayingLiveActivity()
    }
}

// MARK: - 正在播放（锁屏 + 灵动岛）
//
// 说明一句大实话：Live Activity 拿不到音频电平，也不允许跑自定义动画，
// 所以「律动条」是 App 在后台按 1 秒一帧推上来的（用时间轴算正弦包络），
// 看着跟节奏在跳，但不是真实频谱。真要真实频谱得走 AVAudioEngine tap，
// 而音频在 AVPlayer 手里，拿不到 —— 这条是系统限制，不是偷懒。

struct NowPlayingLiveActivity: Widget {

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NowPlayingAttributes.self) { context in
            LockCard(state: context.state)
                .activityBackgroundTint(Color.black.opacity(0.55))
                .activitySystemActionForegroundColor(.white)

        } dynamicIsland: { context in
            let s = context.state
            let accent = Color.accent(s.accent)

            // 闭包里有两行 let，隐式返回失效，必须显式 return
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ArtBlock(accent: accent, playing: s.isPlaying, size: 40)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(s.total > 0 ? Player.mmss(s.total) : "")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.55))
                        .padding(.trailing, 2)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(s.artist)
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        if !s.lyric.isEmpty {
                            Text(s.lyric)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white.opacity(0.95))
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        HStack(spacing: 8) {
                            Equalizer(bars: s.bars, tint: accent, height: 12)
                            ProgressView(value: max(0, min(s.progress, 1)))
                                .progressViewStyle(.linear)
                                .tint(accent)
                        }
                    }
                }
            } compactLeading: {
                Equalizer(bars: s.bars, tint: accent, height: 14)
                    .padding(.leading, 2)
            } compactTrailing: {
                // 小圆环比细长条更容易在灵动岛里看清
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.18), lineWidth: 2.5)
                    Circle()
                        .trim(from: 0, to: max(0.02, min(s.progress, 1)))
                        .stroke(accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 15, height: 15)
                .padding(.trailing, 2)
            } minimal: {
                Equalizer(bars: s.bars, tint: accent, height: 12)
            }
            .keylineTint(accent)
        }
    }
}

// MARK: - 锁屏卡片

private struct LockCard: View {
    let state: NowPlayingAttributes.ContentState

    private var accent: Color { Color.accent(state.accent) }

    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 11) {
                ArtBlock(accent: accent, playing: state.isPlaying, size: 46)

                VStack(alignment: .leading, spacing: 2) {
                    Text(state.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(state.artist)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                Text(state.total > 0 ? Player.mmss(state.total) : "")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.45))
            }

            // 歌词是这张卡的主角：当前行亮、下一句暗
            if !state.lyric.isEmpty {
                VStack(alignment: .leading, spacing: 1) {
                    Text(state.lyric)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !state.nextLyric.isEmpty {
                        Text(state.nextLyric)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.45))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 8) {
                Equalizer(bars: state.bars, tint: accent, height: 10)
                ProgressView(value: max(0, min(state.progress, 1)))
                    .progressViewStyle(.linear)
                    .tint(accent)
                Text(Player.mmss(state.elapsed))
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.45))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}

// MARK: - 小部件

/// Live Activity 里不能用 AsyncImage（拉不了网络图），
/// 所以封面位用一个「取封面主色的渐变方块 + 音符」代替。
/// 这样既轻（state 里只传 6 个字节的颜色）又不至于空荡荡。
private struct ArtBlock: View {
    var accent: Color
    var playing: Bool
    var size: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [accent, accent.opacity(0.45)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
            )
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: playing ? "waveform" : "pause.fill")
                    .font(.system(size: size * 0.38, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
            )
    }
}

private struct Equalizer: View {
    var bars: [Double]
    var tint: Color
    var height: CGFloat

    var body: some View {
        HStack(alignment: .center, spacing: 1.8) {
            ForEach(Array(bars.enumerated()), id: \.offset) { pair in
                Capsule()
                    .fill(tint)
                    .frame(width: 2.4, height: max(2.5, height * min(max(pair.element, 0), 1)))
            }
        }
        .frame(height: height, alignment: .center)
    }
}

// MARK: - 时长格式化（小部件里不能用 App 里的 PlayerView）

private enum Player {
    static func mmss(_ t: Double) -> String {
        guard t.isFinite, t > 0 else { return "0:00" }
        let s = Int(t.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
