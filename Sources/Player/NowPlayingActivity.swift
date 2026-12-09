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
    /// 暂停后延迟收起。给用户一个「按播放继续」的窗口，
    /// 又不至于清后台之后卡片还挂在那儿。
    private var endTask: Task<Void, Never>?
    private var pendingEnd = false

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

        // 在播 → 取消待执行的收起；暂停 → 排一次
        if raw.isPlaying {
            if pendingEnd {
                endTask?.cancel()
                endTask = nil
                pendingEnd = false
            }
        } else if !pendingEnd {
            pendingEnd = true
            scheduleEnd()
        }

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
                    // staleDate 是兜底：App 被强制退出后没人调 end，
                    // 系统会在 8 分钟后把卡片标记为过期，不会一直挂着
                    content: ActivityContent(state: s, staleDate: Date().addingTimeInterval(480)),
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
        endTask?.cancel()
        endTask = nil
        pendingEnd = false
        guard let a = activity else { return }
        activity = nil
        lastState = NowPlayingAttributes.ContentState()
        Task { await a.end(nil, dismissalPolicy: .immediate) }
    }

    private func scheduleEnd(after seconds: Double = 30) {
        endTask?.cancel()
        endTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.pendingEnd = false
                self?.end()
            }
        }
    }
}
