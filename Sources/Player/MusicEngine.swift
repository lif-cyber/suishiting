import Foundation
import AVFoundation
import MediaPlayer
import UIKit
import Combine

/// 播放内核：AVPlayer + 后台音频 + 锁屏/控制中心 + 队列
/// 设计原则：
/// 1. 所有状态变更都在主线程，UI 直接观察
/// 2. 音频会话只在真正要出声时激活，避免抢占其他 App 的音频
/// 3. 队列/模式/音量/倍速落盘，冷启动可恢复上次进度（但不自动播放）
@MainActor
final class MusicEngine: NSObject, ObservableObject {

    static let shared = MusicEngine()

    // MARK: - 对外状态

    @Published private(set) var queue: [Song] = []
    @Published private(set) var index: Int = -1
    @Published private(set) var isPlaying = false
    @Published private(set) var isLoading = false
    @Published private(set) var time: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var errorText: String?
    @Published private(set) var artwork: UIImage?
    /// 正在手动切换音源（播放页音质那行显示“正在切源…”）
    @Published private(set) var switchingSource = false
    /// 当前这首本次播放显式选的音质档位（"320"/"192"/"128"）；nil = 按默认
    @Published private(set) var currentTier: String?

    // MARK: 歌词 / 视觉

    @Published private(set) var lyricLines: [LyricLine] = []
    /// 当前行下标，-1 表示还在前奏
    @Published private(set) var lineIndex: Int = -1
    /// 封面主色，取不到就是品牌红
    @Published private(set) var accentHex: String = AccentPalette.fallback
    /// 当前实际拿到的音频容器（MP3 / FLAC / M4A）。
    /// 之前设置页那个「优先音质」是假的——聚合站不吃音质参数，
    /// 与其骗人，不如如实显示这一首到底是什么格式。
    @Published private(set) var currentFormat: String = ""
    /// 封面降采样后的模糊背景（32×32，交给系统拉伸）
    @Published private(set) var artworkBlur: UIImage?

    @Published var mode: PlayMode = .sequential {
        didSet {
            if mode == .shuffle && oldValue != .shuffle { shuffleBack.removeAll(); shuffleRecent.removeAll() }
            persist(); notifyNowPlaying()
        }
    }

    @Published var rate: Double = 1.0 {
        didSet {
            persist()
            if isPlaying { player.rate = Float(rate) }
        }
    }

    /// 「播完当前这首就停」的标记，由 next 时消费
    private var stopAfterCurrent = false
    /// 2027-01-01 智能随机：最近随机播过的歌 key、上一首回退栈
    private var shuffleRecent: [String] = []
    private var shuffleBack: [Int] = []
    /// 这一首的「播完/切走」是否已经记进口味模型，避免播完 + next() 重复记两笔
    private var pwEndNoted = false
    private var sleepTask: Task<Void, Never>?
    /// 撤销队列操作时，等新 item 就绪后要恢复到的播放位置（普通切歌为 nil）
    private var pendingRestoreSeek: Double?

    @Published var volume: Double = 1.0 {
        didSet {
            player.volume = Float(volume)
            persist()
        }
    }

    var current: Song? {
        guard queue.indices.contains(index) else { return nil }
        return queue[index]
    }

    /// 0…1，未知时长时返回 0
    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(max(time / duration, 0), 1)
    }

    // MARK: - 内部

    private let player = AVPlayer()
    private var timeObserver: Any?

    /// 主动暂停时置 false，用于打断结束后判断是否该恢复
    private var wasPlayingBeforeInterruption = false
    /// 用户在加载失败后连续跳过的次数，防止整队列死循环
    private var consecutiveFailures = 0

    private let queueFile = "queue.json"
    private let stateFile = "player-state.json"

    private struct Snapshot: Codable {
        var queue: [Song]
        var index: Int
        var time: Double
        var mode: PlayMode
        var rate: Double
        var volume: Double
    }

    // MARK: - 生命周期

    override init() {
        super.init()
        player.actionAtItemEnd = .pause
        player.volume = Float(volume)
        configureSession()
        installObservers()
        installRemoteCommands()
        restore()
        installTimeObserver()
    }

    private func installTimeObserver() {
        // 0.1s：行切换（滚动 + 高亮）靠这个推，太粗会「唱到第二句了才翻页」
        let interval = CMTime(seconds: 0.1, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] t in
            Task { @MainActor in
                guard let self else { return }
                self.time = t.seconds.isFinite ? t.seconds : 0
                if let d = self.player.currentItem?.duration.seconds, d.isFinite, d > 0 {
                    self.duration = d
                }
                self.refreshLyricLine()
                // 实时活动有系统级刷新预算，0.1s 推一次纯属浪费，0.9s 一次足够
                self.pushLiveActivityThrottled()
            }
        }
    }

    private var lastLivePush: TimeInterval = 0

    private func pushLiveActivityThrottled() {
        let now = Date().timeIntervalSince1970
        guard now - lastLivePush > 0.9 else { return }
        lastLivePush = now
        pushLiveActivity()
    }

    // MARK: - 歌词与实时活动

    /// 歌词专用时间轴。
    /// yrc/TTML 的时间是「媒体时间」，直接取播放器的 currentTime，
    /// 不再用 0.25s 定时器缓存的那个值（那东西最多滞后 250ms，
    /// 一个字才 300ms，看上去就是一颗一颗跳）。
    /// 用户能再加一个全局延迟，兜那些版本来去对不上的歌。
    var lyricNow: Double { time + Library.shared.prefs.lyricOffset }

    /// 逐帧读的真实时间：给歌词涂色用，不走 @Published。
    /// AVPlayer.currentTime() 是本地计算，60Hz 调用没有代价；
    /// 一旦用状态变量，SwiftUI 就得为每帧重建整棵播放页。
    func liveTime() -> Double {
        let t = player.currentTime().seconds
        let base = t.isFinite && t >= 0 ? t : time
        return base
    }

    var lyricNowLive: Double { liveTime() + Library.shared.prefs.lyricOffset }

    /// 行判定用的时间。跟字内涂色一样提前 45ms：
    /// 人耳听到某字比它的时间戳略晚，不补这一点换行总是差一口气。
    private var lineNow: Double { lyricNow + 0.045 }

    private func refreshLyricLine() {
        guard !lyricLines.isEmpty else { return }
        let idx = Lyrics.index(at: lineNow, in: lyricLines)
        if idx != lineIndex {
            lineIndex = idx
            // 2027-01-02 蓝牙歌词：开着开关时，换行就把「副标题」同步给蓝牙设备（只在换行时推，别每 0.1 秒刷一次）
            if Library.shared.prefs.btLyric { notifyNowPlaying() }
        }
    }

    /// 蓝牙歌词那一行：当前歌词行文本（无歌词/前奏/空行 → nil）
    private var btLyricLine: String? {
        guard Library.shared.prefs.btLyric, lyricLines.indices.contains(lineIndex) else { return nil }
        let t = lyricLines[lineIndex].text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        return t.count > 28 ? String(t.prefix(28)) : t
    }

    /// 先用缓存秒开，再异步补一次网络。取不到词就保持空数组，界面自动退回封面视图
    private func loadLyrics(_ song: Song) {
        lyricLines = Lyrics.cached(song) ?? []
        lineIndex = Lyrics.index(at: lineNow, in: lyricLines)
        // 本地文件不联外网取词：按名字搜回来十有八九是别的版本
        guard song.source != "local" else { return }
        guard lyricLines.isEmpty else {
            // 内存缓存/磁盘逐字词里可能还没有译文，补一次
            applyTranslationIfNeeded(song)
            return
        }

        Task { [weak self] in
            // 1) 行级歌词先出，别让人对着空屏等
            let quick = await Lyrics.fetchLines(song)
            guard let self, self.current?.id == song.id else { return }
            if !quick.isEmpty, self.lyricLines.isEmpty {
                self.lyricLines = quick
                self.lineIndex = Lyrics.index(at: self.lineNow, in: quick)
                self.pushLiveActivity()
                self.applyTranslationIfNeeded(song)
            }

            // 2) 逐字到了再无缝替换（AMLL 是网络请求，慢一点但值）
            if let karaoke = await Lyrics.fetchKaraoke(song),
               karaoke.contains(where: { $0.chars != nil }) {
                guard self.current?.id == song.id else { return }
                self.lyricLines = karaoke
                self.lineIndex = Lyrics.index(at: self.lineNow, in: karaoke)
                self.pushLiveActivity()
                self.applyTranslationIfNeeded(song)
            }
        }
    }

    /// 给当前歌词补译文（网易云 tlyric）。异步回来时校验歌和歌词快照都没变，
    /// 免得把上一首/上一版歌词的译文盖到新歌词上。
    private func applyTranslationIfNeeded(_ song: Song) {
        guard Library.shared.prefs.showTranslation else { return }
        let base = lyricLines
        guard !base.isEmpty,
              !base.contains(where: { !($0.translation ?? "").isEmpty }) else { return }
        Task { [weak self] in
            let tr = await Lyrics.withTranslation(song, base)
            guard let self, self.current?.id == song.id else { return }
            guard self.lyricLines.count == base.count,
                  zip(self.lyricLines, base).allSatisfy({ $0.time == $1.time }) else { return }
            if tr.contains(where: { !($0.translation ?? "").isEmpty }) {
                self.lyricLines = tr
                self.pushLiveActivity()
            }
        }
    }

    /// 设置里切换「歌词翻译」开关后立刻生效，不用等下一首
    func reloadLyricsTranslation() {
        guard let song = current else { return }
        if Library.shared.prefs.showTranslation {
            applyTranslationIfNeeded(song)
        } else if lyricLines.contains(where: { $0.translation != nil }) {
            lyricLines = lyricLines.map { l in
                var c = l
                c.translation = nil
                return c
            }
            pushLiveActivity()
        }
    }

    /// 律动条。说明白：这不是真实频谱 —— AVPlayer 不给电平，
    /// 这里是按播放时间算的双正弦包络，看起来在跟节奏跳而已。
    /// 真频谱要 AVAudioEngine tap，而音频不经过我们，拿不到。
    private static func bars(at t: Double, playing: Bool) -> [Double] {
        guard playing else { return [0.16, 0.16, 0.16, 0.16] }
        return (0..<4).map { i in
            let speed = 2.6 + Double(i) * 1.45
            let phase = Double(i) * 2.1
            let a = sin(t * speed + phase)
            let b = sin(t * speed * 0.47 + phase * 1.7)
            return 0.28 + 0.72 * abs(a * 0.62 + b * 0.38)
        }
    }

    private func pushLiveActivity() {
        guard let song = current else {
            NowPlayingActivity.shared.end()
            return
        }
        // 冷启动恢复出来的队列还没真正载入播放器，这时候别平白弹一张锁屏卡片
        guard isPlaying || player.currentItem != nil else { return }
        let pair = Lyrics.pair(at: lineIndex, in: lyricLines)
        let state = NowPlayingAttributes.ContentState(
            title: song.name,
            artist: song.artist,
            lyric: pair.current,
            nextLyric: pair.next,
            progress: progress,
            elapsed: time,
            total: duration > 0 ? duration : song.duration,
            isPlaying: isPlaying,
            bars: Self.bars(at: time, playing: isPlaying),
            accent: Library.shared.prefs.dynamicAccent ? accentHex : AccentPalette.fallback
        )
        // 桥内部按 0.9 秒节流，这里 0.25 秒调一次没关系
        NowPlayingActivity.shared.sync(state, songKey: song.dedupeKey)
    }

    private func configureSession() {
        let s = AVAudioSession.sharedInstance()
        do {
            try s.setCategory(.playback, mode: .default, options: [])
            try s.setActive(true)
        } catch {
            errorText = "音频会话初始化失败：\(error.localizedDescription)"
        }
    }

    private func installObservers() {
        let nc = NotificationCenter.default

        nc.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil, queue: .main
        ) { [weak self] note in
            guard let item = note.object as? AVPlayerItem else { return }
            Task { @MainActor in
                guard let self else { return }
                guard item === self.player.currentItem else { return }
                self.handleTrackEnd()
            }
        }

        nc.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil, queue: .main
        ) { [weak self] note in
            Task { @MainActor in
                self?.handleInterruption(note)
            }
        }

        nc.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor in
                guard let self else { return }
                guard let raw,
                      let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
                // 拔出耳机时立刻暂停，和系统音乐一致
                if reason == .oldDeviceUnavailable {
                    self.pause()
                }
            }
        }
    }

    // MARK: - 控制中心 / 锁屏

    private func installRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()

        c.playCommand.addTarget { _ in
            Task { @MainActor in MusicEngine.shared.resume() }
            return .success
        }
        c.pauseCommand.addTarget { _ in
            Task { @MainActor in MusicEngine.shared.pause() }
            return .success
        }
        c.togglePlayPauseCommand.addTarget { _ in
            Task { @MainActor in MusicEngine.shared.toggle() }
            return .success
        }
        c.nextTrackCommand.addTarget { _ in
            Task { @MainActor in MusicEngine.shared.next(userInitiated: true) }
            return .success
        }
        c.previousTrackCommand.addTarget { _ in
            Task { @MainActor in MusicEngine.shared.previous() }
            return .success
        }
        c.changePlaybackPositionCommand.addTarget { event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in MusicEngine.shared.seek(to: e.positionTime) }
            return .success
        }
    }

    private func notifyNowPlaying() {
        guard let song = current else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.name,
            // 2027-01-02 蓝牙歌词开关：打开时把「副标题」换成当前歌词行（蓝牙/车机只认标题+副标题，没有歌词字段）
            MPMediaItemPropertyArtist: btLyricLine ?? song.artist,
            MPMediaItemPropertyAlbumTitle: song.album,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: time,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? rate : 0,
            MPMediaItemPropertyPlaybackDuration: duration > 0 ? duration : song.duration
        ]
        if let art = artwork {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: art.size) { _ in art }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func loadArtwork(_ song: Song) {
        artwork = nil
        artworkBlur = nil
        accentHex = AccentPalette.fallback
        guard let url = URL(string: song.cover), !song.cover.isEmpty else { return }
        Task { [weak self] in
            guard let self else { return }
            let image = await Self.fetchImage(url)
            guard let image else { return }
            guard self.current?.id == song.id else { return }   // 切歌后丢弃旧封面
            self.artwork = image
            // 播放页背景要一张「糊成一片色」的图。缩小到 32×32 再由系统拉伸，
            // 比每帧对全屏图跑 blur(60) 便宜几个数量级。
            self.artworkBlur = Self.downscaled(image, side: 32)
            // 主色在这里顺手算掉：12×12 缩略图取最饱和的一格，代价可以忽略
            self.accentHex = AccentPalette.hex(from: image) ?? AccentPalette.fallback
            self.notifyNowPlaying()
            self.pushLiveActivity()
        }
    }

    /// 等比缩到最长边 side 像素。给模糊背景用，失真无所谓，要的是快。
    private static func downscaled(_ image: UIImage, side: CGFloat) -> UIImage {
        let w = image.size.width, h = image.size.height
        guard w > 0, h > 0 else { return image }
        let k = side / max(w, h)
        let size = CGSize(width: max(1, w * k), height: max(1, h * k))
        let fmt = UIGraphicsImageRendererFormat.default()
        fmt.scale = 1
        fmt.opaque = true
        return UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private static func fetchImage(_ url: URL) async -> UIImage? {        var req = URLRequest(url: url)
        req.timeoutInterval = 12
        req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
        return UIImage(data: data)
    }

    // MARK: - 播放入口

    /// 载入整队列并从 start 开始播放
    func play(_ songs: [Song], startAt start: Int = 0) {
        guard !songs.isEmpty else { return }
        queue = songs
        index = min(max(start, 0), songs.count - 1)
        consecutiveFailures = 0
        shuffleRecent.removeAll(); shuffleBack.removeAll()
        loadCurrent(autoPlay: true)
    }

    /// 列表行点击的统一入口。点的正好是当前这首时**不重载重播**：
    /// 正在放就打开播放页（看看词、拖进度），暂停中就接着放。
    /// 其它情况才照常载入队列从这一首开始。
    func playRow(_ songs: [Song], startAt i: Int) {
        guard songs.indices.contains(i) else { return }
        if let cur = current, cur.id == songs[i].id {
            if isPlaying { AppRouter.shared.requestOpenPlayer() } else { toggle() }
            return
        }
        play(songs, startAt: i)
    }

    /// 单曲播放（清空队列）
    func play(_ song: Song) {
        play([song], startAt: 0)
    }

    /// 把一首歌插到当前歌之后
    func playNext(_ song: Song) {
        guard !queue.isEmpty else { return play(song) }
        queue.insert(song, at: min(index + 1, queue.count))
        persist()
    }

    /// 队列页拖动排序。移动前记住当前歌的 id，移动后把 index 重新对上，
    /// 否则拖完一首歌，正在播的那首会被标到别的行。
    func move(fromOffsets: IndexSet, toOffset: Int) {
        let currentID = current?.id
        let src = fromOffsets.sorted()
        guard !src.isEmpty else { return }

        // SwiftUI 的 Array.move 在 SwiftUI 模块里，这里只依赖 Foundation，
        // 所以手写一遍：先取出、再删、最后按修正后的目标位插入。
        var arr = queue
        let moving = src.map { arr[$0] }
        for i in src.reversed() { arr.remove(at: i) }
        let shift = src.filter { $0 < toOffset }.count
        let dest = min(max(toOffset - shift, 0), arr.count)
        arr.insert(contentsOf: moving, at: dest)
        queue = arr

        if let currentID, let i = queue.firstIndex(where: { $0.id == currentID }) {
            index = i
        }
        persist()
    }

    /// 把队列里第 i 首挪到「下一首播放」：只调整顺序、不复制，
    /// 正在播的那首位置保持不变（它前面少了一首就往前补一格）。
    func moveToNext(at i: Int) {
        guard queue.indices.contains(i), i != index else { return }
        let currentID = current?.id
        var arr = queue
        let s = arr.remove(at: i)
        // 取出的那首在当前歌前面时，当前歌的下标会往前挪一格
        let cur = i < index ? index - 1 : index
        let dest = min(cur + 1, arr.count)
        arr.insert(s, at: dest)
        queue = arr
        if let currentID, let ni = queue.firstIndex(where: { $0.id == currentID }) {
            index = ni
        }
        persist()
    }

    /// 队列撤销 / 恢复：把整条队列和当前歌放回原样，并回到当时的播放位置。
    /// 队列清空或误删后点「撤销」走这里；歌曲地址会重新解析，但位置和播放状态保持一致。
    func restoreQueue(_ songs: [Song], startAt start: Int, at seconds: Double, autoPlay: Bool) {
        guard !songs.isEmpty else { return }
        queue = songs
        index = min(max(start, 0), songs.count - 1)
        consecutiveFailures = 0
        shuffleRecent.removeAll(); shuffleBack.removeAll()
        loadCurrent(autoPlay: autoPlay, restoreTo: max(0, seconds))
    }

    func append(_ songs: [Song]) {
        let known = Set(queue.map { $0.dedupeKey })
        let fresh = songs.filter { !known.contains($0.dedupeKey) }
        guard !fresh.isEmpty else { return }
        queue.append(contentsOf: fresh)
        persist()
    }

    private func loadCurrent(autoPlay: Bool, restoreTo: Double? = nil) {
        pendingRestoreSeek = restoreTo
        guard let song = current else { return }
        let forcedTier = pendingTier
        pendingTier = nil
        let skipOffline = skipOfflineOnce
        skipOfflineOnce = false
        currentTier = forcedTier

        // 本地文件直接按路径播，不走任何源
        if song.source == "local", !song.url.isEmpty {
            let p = song.url.hasPrefix("file://")
                ? URL(string: song.url)!
                : URL(fileURLWithPath: song.url)
            startPlayback(url: p, autoPlay: autoPlay)
            return
        }

        // 离线缓存命中：直接放本机文件，零等待、没网也能听
        if !skipOffline, let off = AudioCache.shared.localURL(for: song) {
            startPlayback(url: off, autoPlay: autoPlay)
            return
        }

        // 只用内存缓存里的直链（10 分钟内有效）；指定了新档位时不走旧直链
        if forcedTier == nil, let direct = cachedURL(for: song), let url = URLSafe.url(direct) {
            startPlayback(url: url, autoPlay: autoPlay, remote: direct)
            return
        }

        // 刚判定死过的先别急着再打一轮
        if let until = deadUntil[cacheKey(song)], until > Date() {
            errorText = "《\(song.name)》刚才取址失败，已跳过（可点重试）"
            advanceAfterFailure()
            return
        }

        // 队列里的歌只有源内 id，直链要在播放前现取。
        // 这样搜索可以极快出列表，取址失败也只影响这一首。
        isLoading = true
        errorText = nil
        Task { [weak self] in
            guard let self else { return }
            do {
                let resolveTier: String? = forcedTier ?? {
                    if song.source == SourceID.kuwo {
                        let q = Library.shared.prefs.quality
                        return ["320", "192", "128"].contains(q) ? q : "320"
                    }
                    if song.source == SourceID.migu {
                        return Library.shared.prefs.quality == "128" ? "128" : "320"
                    }
                    return nil
                }()
                let raw = try await SourceRegistry.resolve(song, quality: resolveTier)
                guard self.current?.id == song.id else { return }   // 解析期间用户已切歌

                // 最后一道闸。有些源（酷狗/酷我在没版权时最典型）会回一张
                // 「请下载客户端」的网页，状态码 200、Content-Type 是 text/html。
                // 每个源内部虽然也有检查，但兜底链路分支太多，这里统一再验一次，
                // 宁可多花一百毫秒，也别把网页丢给 AVPlayer 让它卡在那里。
                guard await HTTP.looksLikeAudio(raw) else {
                    throw HTTPError.notAudio
                }

                self.cacheURL(raw, for: song)
                guard let url = URLSafe.url(raw) else { throw HTTPError.badURL }
                self.startPlayback(url: url, autoPlay: autoPlay, remote: raw)
            } catch {
                guard self.current?.id == song.id else { return }
                self.isLoading = false
                self.deadUntil[self.cacheKey(song)] = Date().addingTimeInterval(90)
                Diag.shared.record(
                    source: song.source, op: "resolve.fail", ok: false, ms: 0,
                    detail: "\(song.name) - \(song.artist) · \(error)"
                )
                Log.add("resolve failed: \(song.source) \(song.name) - \(song.artist) · \(error)")

                // 自动换源：同一首歌去别的源再找一遍，找到就替换队列里这一首，
                // 而不是直接跳到下一首。只换一次，仍失败才跳过。
                if await self.switchToAlternate(for: song) { return }

                // 换源也失败，这时才把「已跳过」写到界面上；
                // 否则换源成功的一两秒里会先闪一句错误文案。
                if let he = error as? HTTPError, case .notAudio = he {
                    self.errorText = "《\(song.name)》所有源都只回了网页，没拿到音频，已跳到下一首"
                } else {
                    self.errorText = "《\(song.name)》换源后仍没取到地址，已跳到下一首"
                }
                self.advanceAfterFailure()
            }
        }
    }

    /// 解析出的直链只缓存在内存里，10 分钟过期。
    /// 不能写回队列落盘：咪咕、网易这些地址带 Tim/Key 时间戳，
    /// 存到第二天就是死链，而且因为 url 非空就再也不会重新取址。
    private var urlCache: [String: (url: String, at: Date)] = [:]

    private func cacheKey(_ song: Song) -> String { song.source + ":" + song.id }

    /// 取址失败的负缓存：90 秒内同一首不再重走整条兜底链，
    /// 否则一首死歌每次轮到它都要打四五个接口。
    private var deadUntil: [String: Date] = [:]
    /// 已经尝试过自动换源的歌，避免同一首在两个源之间来回换
    private var swappedKeys: Set<String> = []
    /// 下一次 loadCurrent 要用的音质档位（只消费一次）
    private var pendingTier: String?
    /// 下一次 loadCurrent 先不走离线文件（手动换档位时保证真的重新取链）
    private var skipOfflineOnce = false

    /// 播放失败后已经强制换过一次源的歌。每首只给一次机会，
    /// 免得一个恒定失败的地址把播放页卡在「重试→失败」的循环里。
    private var retriedSongs: Set<String> = []

    private func cacheURL(_ url: String, for song: Song) {
        urlCache[cacheKey(song)] = (url, Date())
    }

    private func cachedURL(for song: Song) -> String? {
        guard let e = urlCache[cacheKey(song)],
              Date().timeIntervalSince(e.at) < 600 else { return nil }
        return e.url
    }

    private func startPlayback(url: URL, autoPlay: Bool, remote: String? = nil) {
        guard let song = current else { return }

        // 口味模型：每次真正开始播都记一次（单曲循环重播会在这里被识别成重复播放）
        pwEndNoted = false
        PlayWeight.shared.onStart(song)

        isLoading = true
        errorText = nil
        duration = song.duration
        time = pendingRestoreSeek ?? 0
        if pendingRestoreSeek != nil { refreshLyricLine() }

        // AVURLAssetHTTPHeaderFieldsKey 从来不是公开 API，新版 SDK 里连符号都没了，
        // 只能用字符串键。取不到就退回不带头的版本，不要因此整首播不了。
        // 本机文件（本地导入 / 离线缓存）不带网络头，直接交给播放器
        let asset: AVURLAsset
        if url.isFileURL {
            asset = AVURLAsset(url: url)
        } else {
            asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": Self.playHeaders(for: song, url: url)])
        }
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 4
        // 可选音质增强：通过 audioMix tap 挂在 AVPlayer 上，不换播放内核、后台播放照旧
        // 2027-01-01：MTAudioProcessingTap 音效链在真机上会导致 AVPlayer 只走时长不出声（关掉增强即恢复），先停用挂载，保证播放正常
        // if Library.shared.prefs.enhance { item.audioMix = AudioDSP.shared.makeMix() }

        // 监听就绪/失败，只处理当前 item（显式写根类型，避免类型推断失败）
        item.publisher(for: \AVPlayerItem.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak item] (status: AVPlayerItem.Status) in
                let d = item?.duration.seconds
                Task { @MainActor in
                    guard let self, let item, item === self.player.currentItem else { return }
                    switch status {
                    case .readyToPlay:
                        self.isLoading = false
                        self.consecutiveFailures = 0
                        if let d, d.isFinite, d > 0 { self.duration = d }
                        if let targetTime = self.pendingRestoreSeek {
                            self.pendingRestoreSeek = nil
                            let upper: Double
                            if let d, d.isFinite, d > 0 { upper = d } else { upper = targetTime }
                            let target = max(0, min(targetTime, upper))
                            self.player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                            self.time = target
                            self.refreshLyricLine()
                        }
                        if autoPlay { self.resume() } else { self.notifyNowPlaying() }
                        // 能正常起播了才缓存：Wi‑Fi 下自动存一份到本机（设置可关）
                        if let cur = self.current, cur.id == song.id {
                            AudioCache.shared.cacheIfNeeded(cur, remote: remote, isCurrent: cur.id == song.id)
                        }
                    case .failed:
                        self.isLoading = false
                        if let cur = self.current {
                            let key = self.cacheKey(cur)
                            if self.retriedSongs.insert(key).inserted {
                                // 解析阶段验过是音频，播放时才挂，多半是 CDN 临时
                                // 拒绝或地址过期。清掉缓存强制重取（内部会自动换源），
                                // 别直接跳下一首让用户以为「这首歌不能播」。
                                self.urlCache.removeValue(forKey: key)
                                self.errorText = "《\(cur.name)》加载失败，正在换源重试"
                                self.loadCurrent(autoPlay: autoPlay, restoreTo: self.pendingRestoreSeek)
                            } else {
                                self.errorText = "《\(cur.name)》加载失败，已跳过"
                                self.advanceAfterFailure()
                            }
                        } else {
                            self.advanceAfterFailure()
                        }
                    default:
                        break
                    }
                }
            }
            .store(in: &cancellables)

        player.replaceCurrentItem(with: item)
        currentFormat = url.isFileURL ? url.pathExtension.uppercased() : Self.formatOf(url)
        prefetchNext()

        loadArtwork(song)
        loadLyrics(song)
        Library.shared.pushRecent(song)
        persist()
        notifyNowPlaying()
        pushLiveActivity()
    }

    private var cancellables = Set<AnyCancellable>()

    /// 各音源防盗链要求不同的 Referer。
    ///
    /// 注意：换源之后「歌的 source」和「实际直链的 host」经常不是一家
    /// （比如一首网易的歌最终放的是 QQ 的 CDN），这时候按 song.source 发
    /// 酷我/网易的 Referer 反而会被判定成盗链。所以以 URL 的 host 为准，
    /// host 认不出来再退回 song.source。
    static func playHeaders(for song: Song, url: URL? = nil) -> [String: String] {
        var h: [String: String] = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        ]

        let host = (url?.host ?? "").lowercased()
        if host.contains("qq.com") || host.contains("gtimg") || host.contains("qqmusic") {
            h["Referer"] = "https://y.qq.com/"
        } else if host.contains("126.net") || host.contains("127.net") || host.contains("163.com") {
            h["Referer"] = "https://music.163.com/"
        } else if host.contains("kugou.com") {
            h["Referer"] = "https://www.kugou.com/"
        } else if host.contains("kuwo.cn") {
            h["Referer"] = "https://www.kuwo.cn/"
        } else if host.contains("migu.cn") {
            h["Referer"] = "https://music.migu.cn/"
        } else {
            switch song.source {
            case SourceID.netease: h["Referer"] = "https://music.163.com/"
            case SourceID.qq: h["Referer"] = "https://y.qq.com/"
            case SourceID.kugou: h["Referer"] = "https://www.kugou.com/"
            case SourceID.kuwo: h["Referer"] = "https://www.kuwo.cn/"
            default: break
            }
        }
        return h
    }

    // MARK: - 传输控制

    func resume() {
        guard current != nil else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        fadeIn()
        player.play()
        player.rate = Float(rate)
        isPlaying = true
        notifyNowPlaying()
        pushLiveActivity()
    }

    /// 150 毫秒音量渐入。开关关掉就直接给目标音量。
    private func fadeIn() {
        let target = Float(volume)
        guard Library.shared.prefs.fadeIn, target > 0 else {
            player.volume = target
            return
        }
        player.volume = 0
        let steps = 6
        for i in 1...steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.025) { [weak self] in
                guard let self, self.isPlaying else { return }
                self.player.volume = target * Float(i) / Float(steps)
            }
        }
    }

    /// 提前把下一首的地址解析好放进缓存。关闭开关或队列就一首时不做。
    /// 设置里开关「音质增强」时即时生效（下次播放同样按开关挂载）
    func refreshDSP() {
        guard let item = player.currentItem else { return }
        item.audioMix = nil   // 音效链已停用（见 startPlayback 注释）
    }

    private func prefetchNext() {
        guard Library.shared.prefs.prefetchNext,
              queue.count > 1,
              index >= 0,
              mode != .single else { return }

        let ni = (index + 1) % queue.count
        guard queue.indices.contains(ni) else { return }
        let next = queue[ni]
        guard cachedURL(for: next) == nil else { return }

        Task { [weak self] in
            guard let raw = try? await SourceRegistry.resolve(next) else { return }
            self?.cacheURL(raw, for: next)
            // Wi‑Fi 下顺手把下一首也存到本机：轮到它时直接从磁盘起播，切歌几乎无停顿
            AudioCache.shared.cacheIfNeeded(next, remote: raw)
        }
    }

    /// 按直链后缀判断容器。判断不出来就留空，界面不显示。
    private static func formatOf(_ url: URL) -> String {
        let s = url.absoluteString.lowercased()
        if s.contains(".flac") { return "FLAC" }
        if s.contains(".m4a") { return "M4A" }
        if s.contains(".mp3") || s.contains("audio/mpeg") { return "MP3" }
        return ""
    }

    func pause() {
        player.pause()
        isPlaying = false
        notifyNowPlaying()
        // 暂停后 periodic observer 不再触发，卡片上的律动条要主动拍一次才肯停
        pushLiveActivity()
        persist()
    }

    func toggle() {
        isPlaying ? pause() : resume()
    }

    // MARK: - 睡眠定时
    //
    // 洛雪、MusicFree 都有这个，睡前听歌离不开。这里不用 Timer 轮询，
    // 直接挂一个 Task 睡到点再 pause，后台被系统掐掉也不影响（掐了本来就不播了）。
    @Published private(set) var sleepDeadline: Date?

    /// minutes = nil 取消；0 表示「播完当前这首就停」
    func setSleep(after minutes: Int?) {
        sleepTask?.cancel()
        sleepTask = nil
        guard let minutes else {
            sleepDeadline = nil
            return
        }
        if minutes == 0 {
            sleepDeadline = nil
            stopAfterCurrent = true
            return
        }
        stopAfterCurrent = false
        let deadline = Date().addingTimeInterval(Double(minutes) * 60)
        sleepDeadline = deadline
        sleepTask = Task { [weak self] in
            let secs = UInt64(Double(minutes) * 60 * 1_000_000_000)
            try? await Task.sleep(nanoseconds: secs)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.sleepDeadline = nil
                self?.pause()
            }
        }
    }

    /// 剩余秒数，给播放页显示倒计时用；没设定就是 nil
    var sleepRemaining: Int? {
        guard let d = sleepDeadline else { return nil }
        return max(0, Int(d.timeIntervalSinceNow.rounded()))
    }

    static func sourceDisplayName(_ id: String) -> String {
        switch id {
        case SourceID.kuwo: return "酷我"
        case SourceID.netease: return "网易云"
        case SourceID.qq: return "QQ音乐"
        case SourceID.kugou: return "酷狗"
        case SourceID.migu: return "咪咕"
        default: return id
        }
    }

    /// 播放页手动切源 / 切音质档位。quality 传 "320"/"192"/"128"，nil = 用音源默认。
    /// 同源换档只重新取链；换到别的平台先搜同名同歌手的版本，找不到就保持当前播放不动。
    func switchToSource(_ sourceID: String, quality: String? = nil) {
        guard let song = current else { return }
        guard !switchingSource else { return }
        if let q = quality {
            Library.shared.prefs.quality = q
            Library.shared.flush()
        }
        if song.source == sourceID {
            // 同源换档：清掉内存直链强制重新解析；若本机有离线缓存，这次先绕过它，保证真按新档位放
            pendingTier = quality
            currentTier = quality
            urlCache.removeValue(forKey: cacheKey(song))
            deadUntil[cacheKey(song)] = nil
            errorText = nil
            retriedSongs.remove(cacheKey(song))
            skipOfflineOnce = true
            loadCurrent(autoPlay: true)
            return
        }
        switchingSource = true
        errorText = nil
        Task { [weak self] in
            guard let self else { return }
            let q = song.artist.isEmpty ? song.name : "\(song.name) \(song.artist)"
            let list = await SourceRegistry.search(q, sources: [sourceID], page: 1, useFallback: false)
            guard self.current?.id == song.id else {
                self.switchingSource = false
                return
            }
            // 只在歌名对得上、评分够高的候选里挑；翻唱/live/伴奏会被 matchScore 压下去
            let scored = list.map { (SourceRegistry.matchScore($0, song), $0) }
                .filter { $0.0 >= 6 }
                .sorted { $0.0 > $1.0 }
            self.switchingSource = false
            guard let pick = scored.first?.1 else {
                self.errorText = "《\(song.name)》在\(Self.sourceDisplayName(sourceID))没找到同名版本，继续播放当前音源"
                return
            }
            if self.queue.indices.contains(self.index) {
                self.queue[self.index] = pick
            }
            self.pendingTier = quality
            self.currentTier = quality
            self.skipOfflineOnce = true
            Diag.shared.record(source: pick.source, op: "resolve.swap", ok: true, ms: 0,
                               detail: "\(song.name) 手动切源 \(song.source)→\(pick.source) \(quality ?? "默认")")
            self.loadCurrent(autoPlay: true)
        }
    }

    /// 取址失败后手动重试：把这首的缓存清掉再重新解析一次
    func retryCurrent() {
        guard let song = current else { return }
        urlCache[cacheKey(song)] = nil
        deadUntil[cacheKey(song)] = nil
        errorText = nil
        loadCurrent(autoPlay: true)
    }

    func seek(to seconds: Double) {
        guard seconds.isFinite else { return }
        let clamped = max(0, min(seconds, duration > 0 ? duration : seconds))
        player.seek(
            to: CMTime(seconds: clamped, preferredTimescale: 600),
            toleranceBefore: .zero, toleranceAfter: .zero
        )
        time = clamped
        refreshLyricLine()
        notifyNowPlaying()
    }

    func next(userInitiated: Bool = true) {
        guard !queue.isEmpty else { return }
        // 「播完当前这首就停」：自动切歌时才消费，手动点下一首不受影响
        if !userInitiated, stopAfterCurrent {
            stopAfterCurrent = false
            pause()
            seek(to: 0)
            return
        }
        if userInitiated { consecutiveFailures = 0 }
        notePlayEnd(natural: false)

        switch mode {
        case .single:
            // 手动切歌时单曲循环不该原地重放，按列表顺序走
            index = min(index + 1, queue.count - 1)
        case .shuffle:
            if queue.indices.contains(index) {
                shuffleBack.append(index)
                if shuffleBack.count > 100 { shuffleBack.removeFirst() }
                shuffleRecent.append(queue[index].dedupeKey)
                if shuffleRecent.count > 40 { shuffleRecent.removeFirst() }
            }
            index = smartShuffleIndex()
        case .sequential, .loop:
            if index + 1 < queue.count {
                index += 1
            } else if mode == .loop {
                index = 0
            } else {
                pause()
                seek(to: 0)
                return
            }
        }
        loadCurrent(autoPlay: isPlaying || userInitiated)
    }

    func previous() {
        guard !queue.isEmpty else { return }
        // 超过 3 秒先回到本曲开头，符合主流播放器习惯
        if time > 3 {
            seek(to: 0)
            return
        }
        notePlayEnd(natural: false)
        // 随机模式：优先回退到上一首随机播过的歌（和安卓 PlayerService.prev 一致）
        if mode == .shuffle, let pi = shuffleBack.popLast(), queue.indices.contains(pi), pi != index {
            index = pi
            loadCurrent(autoPlay: true)
            return
        }
        if index > 0 {
            index -= 1
        } else if mode == .loop {
            index = queue.count - 1
        } else {
            seek(to: 0)
            return
        }
        loadCurrent(autoPlay: true)
    }

    func jump(to i: Int) {
        guard queue.indices.contains(i) else { return }
        index = i
        loadCurrent(autoPlay: true)
    }

    func remove(at offsets: IndexSet) {
        let playingKey = current?.dedupeKey
        for i in offsets.sorted(by: >) where queue.indices.contains(i) {
            queue.remove(at: i)
        }
        if queue.isEmpty {
            player.replaceCurrentItem(with: nil)
            index = -1
            isPlaying = false
            time = 0
            duration = 0
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        } else if let key = playingKey, let ni = queue.firstIndex(where: { $0.dedupeKey == key }) {
            index = ni
        } else {
            index = min(index, queue.count - 1)
        }
        persist()
    }

    func clearQueue() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        queue = []
        index = -1
        shuffleRecent.removeAll(); shuffleBack.removeAll()
        isPlaying = false
        time = 0
        duration = 0
        lyricLines = []
        lineIndex = -1
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        NowPlayingActivity.shared.end()
        persist()
    }

    /// 记一次「这首结束了」。natural=true 是自然播完，false 是被切走。
    /// 记完立起标记，同一首不会因为「播完 + 紧接着 next()」记两笔。
    private func notePlayEnd(natural: Bool) {
        if pwEndNoted { return }
        guard let s = current else { return }
        pwEndNoted = true
        let total = duration > 0 ? duration : s.duration
        var played = time
        if natural, total > 0, played < total / 2 { played = total }
        PlayWeight.shared.onEnd(s, played: played, total: total, natural: natural)
    }

    private func handleTrackEnd() {
        notePlayEnd(natural: true)
        switch mode {
        case .single:
            seek(to: 0)
            resume()
        default:
            // 播完自动续播，不需要用户手势
            next(userInitiated: false)
        }
    }

    /// 换一个音源再取同一首歌。名字、歌手、时长都要对得上，
    /// 宁可跳过也不换到翻唱/live/串烧版本。
    @discardableResult
    private func switchToAlternate(for song: Song) async -> Bool {
        let key = cacheKey(song)
        guard !swappedKeys.contains(key),
              queue.indices.contains(index),
              queue[index].id == song.id else { return false }
        swappedKeys.insert(key)

        let sources = Library.shared.activeSources
        let q = song.artist.isEmpty ? song.name : "\(song.name) \(song.artist)"

        // 换源搜索给 3 秒上限：失败本来就慢，别让界面在“已跳过”之前干等十几秒
        let list = await withTaskGroup(of: [Song].self, returning: [Song].self) { group in
            group.addTask { await SourceRegistry.search(q, sources: sources, page: 1) }
            group.addTask {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                return []
            }
            let first = await group.next() ?? []
            group.cancelAll()
            return first
        }

        let want = Song.normalize(song.name)
        let wantArtist = Song.normalize(song.artist)
        let alt = list.first { cand in
            guard cand.source != song.source else { return false }
            let got = Song.normalize(cand.name)
            guard !want.isEmpty, got == want || got.contains(want) || want.contains(got) else { return false }
            if !wantArtist.isEmpty {
                let gotArtist = Song.normalize(cand.artist)
                guard !gotArtist.isEmpty, gotArtist.contains(wantArtist) || wantArtist.contains(gotArtist) else { return false }
            }
            if song.duration > 30, cand.duration > 30, abs(cand.duration - song.duration) > 20 { return false }
            return !VersionTag.hasExtraTag(candidate: cand.name, than: song.name)
        }

        guard let alt else { return false }
        queue[index] = alt
        errorText = nil
        Diag.shared.record(source: alt.source, op: "resolve.swap", ok: true, ms: 0, detail: "\(song.name) ← \(song.source)→\(alt.source)")
        loadCurrent(autoPlay: true)
        return true
    }

    /// 加载失败自动跳过，最多连续跳 5 首，避免坏队列无限打转
    private func advanceAfterFailure() {
        consecutiveFailures += 1
        guard consecutiveFailures <= 5, queue.count > 1 else {
            consecutiveFailures = 0
            pause()
            return
        }
        next(userInitiated: false)
    }

    private func handleInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }

        switch type {
        case .began:
            wasPlayingBeforeInterruption = isPlaying
            pause()
        case .ended:
            let optRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: optRaw)
            if wasPlayingBeforeInterruption, options.contains(.shouldResume) {
                resume()
            }
            wasPlayingBeforeInterruption = false
        @unknown default:
            break
        }
    }

    private static func shuffleArtist(_ s: Song) -> String {
        let first = s.artist.split(whereSeparator: { "&、,，/".contains($0) }).first.map(String.init) ?? ""
        return first.trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// 智能随机（对标 QQ/汽水）：最近听过的歌权重 0.05（一轮内不重复，全听过才重置）；同歌手 ×0.35、同专辑 ×0.55
    private func smartShuffleIndex() -> Int {
        let n = queue.count
        if n <= 1 { return 0 }
        guard queue.indices.contains(index) else { return Int.random(in: 0..<n) }
        let cur = queue[index]
        let ca = Self.shuffleArtist(cur)
        let cal = cur.album.trimmingCharacters(in: .whitespaces).lowercased()
        let window = min(n - 1, max(6, n / 2))
        var recent = Set<String>()
        for k in shuffleRecent.suffix(window) { recent.insert(k) }
        let others = (0..<n).filter { $0 != index }
        if others.allSatisfy({ recent.contains(queue[$0].dedupeKey) }) { recent.removeAll() }
        var weights: [(Int, Double)] = []
        var total = 0.0
        for i in others {
            let s = queue[i]
            var w = 1.0
            if recent.contains(s.dedupeKey) { w *= 0.05 }
            let sa = Self.shuffleArtist(s)
            if !ca.isEmpty && ca == sa { w *= 0.35 }
            let sal = s.album.trimmingCharacters(in: .whitespaces).lowercased()
            if !cal.isEmpty && cal == sal { w *= 0.55 }
            // 口味权重：常听完 / 收藏过的歌最多 2.05 倍，老被切走的降到 0.55 倍
            w *= PlayWeight.shared.factor(s)
            weights.append((i, w)); total += w
        }
        guard total > 0 else { return others.randomElement() ?? 0 }
        var r = Double.random(in: 0..<total)
        for (i, w) in weights {
            r -= w
            if r <= 0 { return i }
        }
        return weights.last?.0 ?? others[0]
    }

    private static func randomIndex(count: Int, avoiding current: Int) -> Int {
        guard count > 1 else { return 0 }
        var i = Int.random(in: 0..<count)
        if i == current { i = (i + 1) % count }
        return i
    }

    // MARK: - 落盘

    /// 切后台时由根视图兜底调用一次
    func saveStateNow() { persist() }

    private func persist() {
        let snap = Snapshot(queue: queue, index: index, time: time, mode: mode, rate: rate, volume: volume)
        Store.save(snap, stateFile)
    }

    private func restore() {
        guard let snap = Store.load(Snapshot.self, stateFile) else { return }
        queue = snap.queue
        index = snap.index
        mode = snap.mode
        rate = snap.rate
        volume = snap.volume
        time = snap.time
        duration = current?.duration ?? 0
        guard let song = current else { return }
        loadArtwork(song)
        loadLyrics(song)
        notifyNowPlaying()
    }

    /// 启动自动播放。
    ///
    /// 之前这个入口根本没被任何人调用（resumeFromRestore 搜遍全工程只有定义、没有调用），
    /// 所以「启动自动播放」一直在设置里亮着、实际冷启动后一声不出。
    /// 现在的规则：
    ///   1. 设置里选了「启动时播放」的目标 → 直接按它装队列从头放：
    ///      平台榜单（每日热歌榜）、我的收藏、最近播放、本地音乐、自己建的任意歌单；
    ///   2. 没选目标且「启动自动播放」开着 → 接着上次那首和进度；
    ///   3. 都没有 → 什么都不做，只是把界面恢复出来。
    func launchAutoPlay() async {
        let lib = Library.shared
        let prefs = lib.prefs
        let target = LaunchChart.source(prefs.launchPlaylist)

        switch target {
        case .chart(let chart):
            let songs = await Charts.songs(chart, offset: 0, limit: 40)
            if !songs.isEmpty {
                play(songs)
                return
            }
            // 榜单没取到（源挂了/超时）：退回到「接着上次」，别让用户打开就是空白
            errorText = "启动歌单「\(chart.name)」没取到歌，已退回到上次播放"

        case .favorites:
            if !lib.favorites.isEmpty { play(lib.favorites); return }
            errorText = "收藏还是空的，已退回到上次播放"

        case .recent:
            if !lib.recent.isEmpty { play(lib.recent); return }
            errorText = "还没有播放记录，已退回到上次播放"

        case .local:
            if !lib.localSongs.isEmpty { play(lib.localSongs); return }
            errorText = "本地还没导入歌，已退回到上次播放"

        case .playlist(let p):
            // 按 id 重新取一次，拿到的是落盘后的最新内容（可能在设置页停留期间被改过）
            if let fresh = lib.playlists.first(where: { $0.id == p.id }), !fresh.songs.isEmpty {
                play(fresh.songs)
                return
            }
            errorText = "启动歌单「\(p.name)」还是空的，已退回到上次播放"

        case .resume:
            break
        }

        guard prefs.autoplayOnLaunch else { return }
        resumeFromRestore()
    }

    /// 等界面铺好再放：冷启动一瞬间就抢音频会话，系统偶尔会吞掉播放请求
    func launchAutoPlaySoon() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            await launchAutoPlay()
        }
    }

    // MARK: - Siri / 快捷指令 / 主屏小组件

    /// 语音或小组件触发的动作。规则都收在这里，Intent 那边只负责转发。
    func performShortcut(_ action: PlayShortcutAction) {
        let lib = Library.shared
        switch action {
        case .favorites:
            guard !lib.favorites.isEmpty else { errorText = "收藏里还没有歌"; return }
            play(lib.favorites, startAt: 0)
        case .recent:
            guard !lib.recent.isEmpty else { errorText = "还没有最近播放记录"; return }
            play(lib.recent, startAt: 0)
        case .shuffleAll:
            // 收藏 + 最近播放 + 所有歌单去重凑一池，切随机模式从随机位置起播
            var seen = Set<String>()
            var pool: [Song] = []
            for list in [lib.favorites, lib.recent] + lib.playlists.map({ $0.songs }) {
                for s in list where seen.insert(s.dedupeKey).inserted { pool.append(s) }
            }
            guard !pool.isEmpty else { errorText = "收藏、最近播放和歌单里还没有歌"; return }
            mode = .shuffle
            play(pool, startAt: Int.random(in: 0..<pool.count))
        case .resume:
            if current != nil {
                // 冷启动只恢复了队列，播放器里还没装 item：按上次进度重新载入并起播
                if player.currentItem == nil {
                    let t = time
                    loadCurrent(autoPlay: true)
                    if t > 0 { seek(to: t) }
                } else if !isPlaying {
                    resume()
                }
            } else if !lib.recent.isEmpty {
                play(lib.recent, startAt: 0)
            } else if !lib.favorites.isEmpty {
                play(lib.favorites, startAt: 0)
            } else {
                errorText = "还没有可以接着放的歌"
            }
        case .pause:
            if isPlaying { pause() }
        case .next:
            if !queue.isEmpty { next() }
        case .previous:
            if !queue.isEmpty { previous() }
        }
    }

    /// 冷启动后点了播放：把恢复的队列从上次位置接上
    func resumeFromRestore() {
        guard current != nil, player.currentItem == nil else { return }
        let t = time
        // 「启动自动播放」关掉时只把歌和进度准备好，不出声
        let auto = Library.shared.prefs.autoplayOnLaunch
        loadCurrent(autoPlay: auto)
        if t > 0 { seek(to: t) }
        if auto { resume() }
    }
}
