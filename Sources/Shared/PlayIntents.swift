import Foundation
import AppIntents

// MARK: - 快捷指令 / Siri / 主屏小组件共用的动作
//
// 这些 Intent 放在 Shared 目录，App 和 Widget 两个 target 都会编译。
// Widget 扩展里不允许（也不该）去碰 MusicEngine，所以真正的播放逻辑由
// App 启动时注入到 PlayIntentBridge.runner；不管从 Siri 还是小组件按钮触发，
// 系统都是在「App 进程」里执行 perform() 的，那里 runner 必然已经装好。
//
// 用 AudioPlaybackIntent 而不是普通 AppIntent：系统允许它在后台直接起播，
// 不需要把 App 拉到前台，戴耳机 / 锁屏 / 车机蓝牙按 Siri 都能用。

enum PlayShortcutAction: String {
    case favorites
    case recent
    case shuffleAll
    case resume
    case pause
    case next
    case previous
}

enum PlayIntentBridge {
    /// App 启动时赋值；Widget 进程里永远是 nil（也不会走到）
    static var runner: ((PlayShortcutAction) async -> Void)?
}

private func runShortcut(_ action: PlayShortcutAction) async {
    guard let runner = PlayIntentBridge.runner else { return }
    await runner(action)
}

// MARK: - 播放类（后台起播）

struct PlayFavoritesIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "播放我的收藏"
    static var description = IntentDescription("把「我的收藏」加入播放队列并开始播放")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        await runShortcut(.favorites)
        return .result()
    }
}

struct PlayRecentIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "播放最近播放"
    static var description = IntentDescription("把「最近播放」加入播放队列并开始播放")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        await runShortcut(.recent)
        return .result()
    }
}

struct ShuffleAllIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "随机播放"
    static var description = IntentDescription("从收藏、最近播放和歌单里挑歌，切到随机模式开始播放")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        await runShortcut(.shuffleAll)
        return .result()
    }
}

struct ResumePlaybackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "继续播放"
    static var description = IntentDescription("接着上次的位置继续播放；没有队列时自动放收藏或最近播放")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        await runShortcut(.resume)
        return .result()
    }
}

struct PausePlaybackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "暂停播放"
    static var description = IntentDescription("暂停随身听正在播放的歌")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        await runShortcut(.pause)
        return .result()
    }
}

struct NextTrackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "下一首"
    static var description = IntentDescription("切到队列里的下一首歌")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        await runShortcut(.next)
        return .result()
    }
}

struct PreviousTrackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "上一首"
    static var description = IntentDescription("回到上一首歌（播放超过 3 秒时先回到本曲开头）")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        await runShortcut(.previous)
        return .result()
    }
}

// MARK: - Siri 短语注册
//
// 短语里必须带 \(.applicationName)，系统会自动按 App 的显示名（随身听）展开。
// App Shortcuts 每个 App 最多 10 条，这里 7 条。
// 装好 App 后第一次打开一次即注册，不用手动去「快捷指令」里添加。

struct SuishitingShortcuts: AppShortcutsProvider {
    static var shortcutTileColor: ShortcutTileColor = .red

    // 显式 return 一个数组，不依赖 @AppShortcutsBuilder 的作用域推断
    static var appShortcuts: [AppShortcut] {
        return [
        AppShortcut(
            intent: ShuffleAllIntent(),
            phrases: [
                "用\(.applicationName)随机播放",
                "用\(.applicationName)随机放点歌",
                "用\(.applicationName)随便听听"
            ],
            shortTitle: "随机播放",
            systemImageName: "shuffle"
        ),
        AppShortcut(
            intent: PlayFavoritesIntent(),
            phrases: [
                "用\(.applicationName)播放我的收藏",
                "用\(.applicationName)听我的收藏",
                "用\(.applicationName)放我收藏的歌"
            ],
            shortTitle: "播放我的收藏",
            systemImageName: "heart.fill"
        ),
        AppShortcut(
            intent: PlayRecentIntent(),
            phrases: [
                "用\(.applicationName)播放最近播放",
                "用\(.applicationName)接着放刚才那些歌"
            ],
            shortTitle: "播放最近播放",
            systemImageName: "clock.arrow.circlepath"
        ),
        AppShortcut(
            intent: ResumePlaybackIntent(),
            phrases: [
                "用\(.applicationName)继续播放",
                "用\(.applicationName)接着放"
            ],
            shortTitle: "继续播放",
            systemImageName: "play.fill"
        ),
        AppShortcut(
            intent: PausePlaybackIntent(),
            phrases: [
                "用\(.applicationName)暂停",
                "用\(.applicationName)暂停播放"
            ],
            shortTitle: "暂停",
            systemImageName: "pause.fill"
        ),
        AppShortcut(
            intent: NextTrackIntent(),
            phrases: [
                "用\(.applicationName)下一首",
                "用\(.applicationName)切歌"
            ],
            shortTitle: "下一首",
            systemImageName: "forward.end.fill"
        ),
        AppShortcut(
            intent: PreviousTrackIntent(),
            phrases: [
                "用\(.applicationName)上一首",
                "用\(.applicationName)放上一首"
            ],
            shortTitle: "上一首",
            systemImageName: "backward.end.fill"
        )
        ]
    }
}
