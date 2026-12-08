import ActivityKit
import Foundation

// MARK: - 实时活动桥
//
// 只干三件事：起活动、按节流推状态、收尾。
// 几个必须知道的约束：
// 1. `Activity.request` 只能在 App 处于前台时调用（系统限制），所以从锁屏/耳机
//    按键起播时不会弹卡片，这是正常的，不去硬试。
// 2. 本地 update 没有次数硬上限，但系统会节流，实测 1 秒一帧是安全的。
// 3. ContentState 每秒整包重发，所以里面只放短字段（见 NowPlayingAttributes）。

@MainActor
final class NowPlayingActivity {
    static let shared = NowPlayingActivity()

    private var activity: Activity<NowPlayingAttributes>?
    private var lastPush = Date.distantPast
    private var lastAttempt = Date.distantPast
    private var lastState = NowPlayingAttributes.ContentState()

    private init() {
        // 冷启动时上一轮的卡片全是僵尸，直接收掉
        for old in Activity<NowPlayingAttributes>.activities {
            Task { await old.end(nil, dismissalPolicy: .immediate) }
        }
    }

    var isEnabled: Bool {
        Library.shared.prefs.liveActivity && ActivityAuthorizationInfo().areActivitiesEnabled
    }

    func sync(_ raw: NowPlayingAttributes.ContentState, songKey: String) {
        guard isEnabled else { end(); return }

        var s = raw
        // 两个子开关：只影响卡片内容，不影响活动本身是否存在
        if !Library.shared.prefs.lockLyrics {
            s.lyric = ""
            s.nextLyric = ""
        }
        if !Library.shared.prefs.islandBars {
            s.bars = [0.16, 0.16, 0.16, 0.16]
        }

        let now = Date()

        if activity == nil {
            // 失败（多半在后台）就 30 秒后再试，别每秒 try 一次刷日志
            guard now.timeIntervalSince(lastAttempt) > 30 else { return }
            lastAttempt = now
            do {
                activity = try Activity.request(
                    attributes: NowPlayingAttributes(songKey: songKey),
                    content: ActivityContent(state: s, staleDate: nil),
                    pushType: nil
                )
                lastState = s
                lastPush = now
            } catch {
                activity = nil
            }
            return
        }

        let changed = s != lastState
        guard changed || now.timeIntervalSince(lastPush) >= 0.9 else { return }
        lastPush = now
        lastState = s
        Task { await activity?.update(ActivityContent(state: s, staleDate: nil)) }
    }

    func end() {
        guard let a = activity else { return }
        activity = nil
        lastState = NowPlayingAttributes.ContentState()
        Task { await a.end(nil, dismissalPolicy: .immediate) }
    }
}
