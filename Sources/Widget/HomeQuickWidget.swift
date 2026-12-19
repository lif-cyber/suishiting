import AppIntents
import SwiftUI
import WidgetKit

// MARK: - 主屏幕小组件 · 快捷播放
//
// 说明一个系统限制：免费证书拿不到 App Group，主屏小组件读不到 App 里的沙盒数据
// （当前歌名、歌词、收藏列表都在 App 自己的容器里），所以这里不做「实时歌名」，
// 而是做成一排 iOS 17 的交互按钮：点一下由系统在后台唤起 App 的 Intent 直接干活，
// 不用打开 App。动作和 Siri 共用同一套 PlayIntents。

struct HomeQuickEntry: TimelineEntry {
    let date: Date
}

struct HomeQuickProvider: TimelineProvider {
    func placeholder(in context: Context) -> HomeQuickEntry { HomeQuickEntry(date: Date()) }

    func getSnapshot(in context: Context, completion: @escaping (HomeQuickEntry) -> Void) {
        completion(HomeQuickEntry(date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HomeQuickEntry>) -> Void) {
        // 内容全是静态按钮，不需要按时间刷新；点按钮走 Intent，不依赖时间线
        completion(Timeline(entries: [HomeQuickEntry(date: Date())], policy: .never))
    }
}

struct HomeQuickWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "SuishitingHomeQuick", provider: HomeQuickProvider()) { _ in
            HomeQuickView()
        }
        .configurationDisplayName("随身听 · 快捷播放")
        .description("不用打开 App：继续播放、随机放歌、暂停、切歌。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private let hqBrandA = Color(red: 1.00, green: 0.25, blue: 0.34)
private let hqBrandB = Color(red: 0.74, green: 0.07, blue: 0.20)
private let hqTabRed = Color(red: 0.96, green: 0.20, blue: 0.30)

struct HomeQuickView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if family == .systemSmall { small } else { medium }
        }
        .containerBackground(for: .widget) {
            LinearGradient(colors: [hqBrandA, hqBrandB], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    // MARK: 小号（2×2）

    private var small: some View {
        VStack(alignment: .leading, spacing: 8) {
            brand
            Spacer(minLength: 0)
            Button(intent: ResumePlaybackIntent()) {
                HStack(spacing: 6) {
                    Image(systemName: "play.fill").font(.system(size: 13, weight: .bold))
                    Text("继续播放").font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(hqTabRed)
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.96))
                )
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                iconButton(ShuffleAllIntent(), icon: "shuffle", label: "随机")
                iconButton(NextTrackIntent(), icon: "forward.end.fill", label: "下一首")
            }
        }
    }

    // MARK: 中号（4×2）

    private var medium: some View {
        VStack(alignment: .leading, spacing: 10) {
            brand
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                tile(ResumePlaybackIntent(), icon: "play.fill", label: "继续播放", prominent: true)
                tile(ShuffleAllIntent(), icon: "shuffle", label: "随机放歌")
                tile(PausePlaybackIntent(), icon: "pause.fill", label: "暂停")
                tile(NextTrackIntent(), icon: "forward.end.fill", label: "下一首")
            }
        }
    }

    private var brand: some View {
        HStack(spacing: 6) {
            Image(systemName: "music.note")
                .font(.system(size: 13, weight: .bold))
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.white.opacity(0.22)))
            Text("随身听")
                .font(.system(size: 14, weight: .semibold))
            Spacer(minLength: 0)
            Text("点一下就能放")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.72))
        }
        .foregroundStyle(.white)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    // MARK: 按钮样式

    private func iconButton<I: AppIntent>(_ intent: I, icon: String, label: String) -> some View {
        Button(intent: intent) {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                Text(label).font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.20))
            )
        }
        .buttonStyle(.plain)
    }

    private func tile<I: AppIntent>(_ intent: I, icon: String, label: String, prominent: Bool = false) -> some View {
        Button(intent: intent) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 18, weight: .semibold))
                Text(label).font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(prominent ? hqTabRed : Color.white)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(prominent ? Color.white.opacity(0.96) : Color.white.opacity(0.20))
            )
        }
        .buttonStyle(.plain)
    }
}
