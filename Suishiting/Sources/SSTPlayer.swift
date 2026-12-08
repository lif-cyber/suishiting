import Foundation
import AVFoundation
import MediaPlayer
import Combine

/// 播放核心：和 UI 完全解耦（Primuse 的 shared playback core 思路）
@MainActor
final class Player: ObservableObject {
    static let shared = Player()

    @Published private(set) var queue: [Song] = []
    @Published private(set) var index: Int = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published var status = ""
    @Published private(set) var quality = ""
    @Published private(set) var lyrics: [LyricLine] = []
    @Published var mode: PlayMode = .repeatAll

    enum PlayMode: Int, CaseIterable {
        case repeatAll = 0, shuffle = 1, repeatOne = 2
        var symbol: String {
            switch self {
            case .repeatAll: return "repeat"
            case .shuffle: return "shuffle"
            case .repeatOne: return "repeat.1"
            }
        }
        var label: String {
            switch self {
            case .repeatAll: return "列表循环"
            case .shuffle: return "随机播放"
            case .repeatOne: return "单曲循环"
            }
        }
    }

    var current: Song? { queue.indices.contains(index) ? queue[index] : nil }

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var cancellables = Set<AnyCancellable>()
    private let defaults = UserDefaults.standard
    private var failStreak = 0
    private var retried: Set<String> = []
    private var warmed: Set<String> = []
    private var lastPosSave: Date = .distantPast
    private var artwork: UIImage?
    private var lastNowPlaying: Date = .distantPast
    private var playbackRate: Float = 1
    private var extending = false
    var autoContinue: Bool {
        get { defaults.object(forKey: "sw_autoplay") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "sw_autoplay") }
    }

    private init() {
        configureRemoteCommands()
        observeInterruptions()
    }

    // MARK: - 播放
    func play(_ song: Song, in list: [Song]? = nil, at position: Int? = nil) async {
        let q = list ?? queue
        let idx = position ?? (q.firstIndex(of: song) ?? 0)
        queue = q
        index = max(0, min(idx, q.count - 1))
        saveState()
        await loadCurrent()
    }

    private func loadCurrent() async {
        guard let song = current else { return }
        status = "正在取链…"
        quality = ""
        lyrics = []
        do {
            let r = try await Sources.resolve(song)
            quality = r.quality
            if let l = r.lyric, l.count > 10 {
                lyrics = LRC.parse(l)
            } else {
                let pair = await Sources.lyricPair(song)
                lyrics = LRC.parse(pair.0, translation: pair.1)
            }
            attach(url: r.url, for: song)
            status = song.artist
            if let cover = r.cover, cover.count > 10, song.cover.isEmpty {
                await loadArtwork(cover)
            } else if !song.cover.isEmpty {
                await loadArtwork(song.cover)
            }
            await Library.shared.logPlay(song)
        } catch {
            isPlaying = false
            failStreak += 1
            if failStreak >= min(max(queue.count, 1), 5) {
                status = "这一队列都取不到链，停一下"
                failStreak = 0
                return
            }
            status = "取链失败，试下一首…"
            advance(auto: true)
        }
    }

    private func attach(url: URL, for song: Song) {
        detach()
        let item = AVPlayerItem(url: url)
        let p = AVPlayer(playerItem: item)
        p.automaticallyWaitsToMinimizeStalling = true
        player = p
        setSession()
        addObservers(p)
        touchNowPlaying(true)
        let saved = defaults.double(forKey: "sw_pos_" + song.id)
        if saved > 3, saved < max(1, song.duration - 2) {
            p.seek(to: CMTime(seconds: saved, preferredTimescale: 600))
            currentTime = saved
        }
        p.play()
        isPlaying = true
        failStreak = 0
        updateNowPlaying(song)
        Task { @MainActor in
            for _ in 0..<40 {
                let d = item.duration.seconds
                if d.isFinite, d > 0 { self.duration = d; break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
    }

    private func addObservers(_ p: AVPlayer) {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = p.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] t in
            guard let self else { return }
            self.currentTime = t.seconds
            if self.duration <= 0 {
                let d = p.currentItem?.duration.seconds ?? 0
                if d.isFinite, d > 0 { self.duration = d }
            }
            self.prefetchIfNeeded()
            self.savePositionIfNeeded()
            self.touchNowPlaying()
        }
        NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime, object: p.currentItem, queue: .main
        ) { [weak self] _ in
            self?.handlePlaybackFailure()
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: p.currentItem, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            if self.mode == .repeatOne {
                self.player?.seek(to: .zero)
                self.player?.play()
            } else {
                self.advance(auto: true)
            }
        }
    }

    /// 播到一半就把下一首的链取好；点「下一首」几乎不用等
    private func prefetchIfNeeded() {
        guard duration > 3, currentTime > duration * 0.5,
              let song = current else { return }
        guard let nextSong = nextSong(), nextSong != song else { return }
        if warmed.contains(nextSong.id) { return }
        warmed.insert(nextSong.id)
        Sources.warm(nextSong)
    }

    func nextSong() -> Song? {
        guard !queue.isEmpty else { return nil }
        if mode == .shuffle { return queue.randomElement() }
        return queue[(index + 1) % queue.count]
    }

    /// 每 5 秒记一次进度，杀进程后能接着放
    private func savePositionIfNeeded() {
        guard let song = current, currentTime > 1 else { return }
        if Date().timeIntervalSince(lastPosSave) < 5 { return }
        lastPosSave = Date()
        defaults.set(currentTime, forKey: "sw_pos_" + song.id)
    }

    /// 播放中出错（断流、链过期）：同一首允许强制重取一次，仍不行就跳下一首
    private func handlePlaybackFailure() {
        guard let song = current else { return }
        status = "播放中断，正在重连…"
        if !retried.contains(song.id) {
            retried.insert(song.id)
            Task { @MainActor in
                do {
                    let r = try await Sources.resolve(song, force: true)
                    self.quality = r.quality
                    self.attach(url: r.url, for: song)
                    self.status = song.artist
                } catch {
                    self.status = "重连失败，跳下一首"
                    self.advance(auto: true)
                }
            }
        } else {
            advance(auto: true)
        }
    }

    private func detach() {
        if let t = timeObserver { player?.removeTimeObserver(t); timeObserver = nil }
        if let e = endObserver { NotificationCenter.default.removeObserver(e); endObserver = nil }
        player?.pause()
        player = nil
    }

    // MARK: - 控制
    func toggle() {
        guard let p = player else { return }
        if p.timeControlStatus == .playing {
            p.pause(); isPlaying = false
        } else {
            p.play(); isPlaying = true
        }
        touchNowPlaying(true)
        updateNowPlayingRate()
    }

    func next() { advance(auto: false) }

    /// 插到当前歌曲后面（长按「下一首播放」）
    func enqueueNext(_ s: Song) {
        var q = queue
        let at = min(index + 1, q.count)
        q.insert(s, at: at)
        queue = q
        saveState()
    }

    private func advance(auto: Bool) {
        guard !queue.isEmpty else { return }
        if mode == .repeatAll, index + 1 >= queue.count, autoContinue {
            Task { await extendThenAdvance() }
            return
        }
        if mode == .shuffle, queue.count > 1 {
            var r = Int.random(in: 0..<queue.count)
            if r == index { r = (r + 1) % queue.count }
            index = r
        } else {
            index = (index + 1) % queue.count
        }
        saveState()
        Task { await loadCurrent() }
    }

    /// 队列到头：先补几首同歌手/同风格，再继续播
    private func extendThenAdvance() async {
        if let s = current {
            extending = true
            defer { extending = false }
            let src = Source(rawValue: s.src) ?? .ne
            let hits = await src.search(s.artist.isEmpty ? s.name : s.artist, limit: 8)
            let fresh = hits.filter { h in
                h.id != s.id && !queue.contains(where: { $0.id == h.id })
            }.prefix(4)
            if !fresh.isEmpty {
                queue.append(contentsOf: fresh)
                Trace.add("队列续播 \(fresh.count) 首（\(s.artist)）")
            }
        }
        guard !queue.isEmpty else { return }
        index = min(index + 1, queue.count - 1)
        saveState()
        await loadCurrent()
    }

    func prev() {
        guard !queue.isEmpty else { return }
        if currentTime > 3 {
            seek(0); return
        }
        index = (index - 1 + queue.count) % queue.count
        saveState()
        Task { await loadCurrent() }
    }

    func seek(_ seconds: Double) {
        let t = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        player?.seek(to: t)
        currentTime = seconds
    }

    func setRate(_ rate: Float) {
        playbackRate = rate
        player?.rate = rate
        player?.defaultRate = rate
        touchNowPlaying(true)
    }
    func clearQueue() { detach(); queue = []; index = 0; isPlaying = false; saveState() }

    func move(from: IndexSet, to: Int) {
        let currentID = current?.id
        queue.move(fromOffsets: from, toOffset: to)
        if let currentID, let i = queue.firstIndex(where: { $0.id == currentID }) { index = i }
        saveState()
    }

    func remove(at offsets: IndexSet) {
        let currentID = current?.id
        queue.remove(atOffsets: offsets)
        if let currentID, let i = queue.firstIndex(where: { $0.id == currentID }) { index = i }
        else { index = min(index, max(0, queue.count - 1)) }
        saveState()
    }

    // MARK: - 系统集成
    private func setSession() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .default)
        try? s.setActive(true)
    }

    private func observeInterruptions() {
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self,
                  let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            switch type {
            case .began:
                self.isPlaying = false
            case .ended:
                let opts = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt).map(AVAudioSession.InterruptionOptions.init(rawValue:))
                if opts?.contains(.shouldResume) ?? false { self.player?.play(); self.isPlaying = true }
            @unknown default: break
            }
        }
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let reasonRaw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw) else { return }
            if reason == .oldDeviceUnavailable {
                // 耳机被拔 → 暂停，避免外放
                self?.player?.pause()
                self?.isPlaying = false
                self?.updateNowPlayingRate()
            }
        }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in self?.player?.play(); self?.isPlaying = true; return .success }
        center.pauseCommand.addTarget { [weak self] _ in self?.player?.pause(); self?.isPlaying = false; return .success }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in self?.toggle(); return .success }
        center.nextTrackCommand.addTarget { [weak self] _ in self?.next(); return .success }
        center.previousTrackCommand.addTarget { [weak self] _ in self?.prev(); return .success }
        center.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let ev = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.seek(ev.positionTime)
            return .success
        }
    }

    // MARK: - 锁屏 / 控制中心
    func updateNowPlaying() {
        guard let song = current else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.name,
            MPMediaItemPropertyArtist: song.artist,
            MPMediaItemPropertyAlbumTitle: song.album,
            MPMediaItemPropertyPlaybackDuration: duration > 0 ? duration : song.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? playbackRate : 0
        ]
        if let art = artwork {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: art.size) { _ in art }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func touchNowPlaying(_ force: Bool = false) {
        let now = Date()
        guard force || now.timeIntervalSince(lastNowPlaying) > 1 else { return }
        lastNowPlaying = now
        updateNowPlaying()
    }

    private func updateNowPlaying(_ song: Song) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.name,
            MPMediaItemPropertyArtist: song.artist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: 0,
            MPNowPlayingInfoPropertyPlaybackRate: 1
        ]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        Task { @MainActor in
            if let img = await Sources.image(song.cover) {
                info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
                MPNowPlayingInfoCenter.default().nowPlayingInfo = info
            }
        }
    }

    private func loadArtwork(_ url: String) async {
        guard let img = await Sources.image(url) else { return }
        artwork = img
        updateNowPlaying()
    }

    private func updateNowPlayingRate() {
        guard var info = MPNowPlayingInfoCenter.default().nowPlayingInfo else { return }
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1 : 0
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    // MARK: - 持久化（杀进程重开还在）
    private enum K { static let queue = "sw_queue", index = "sw_index", mode = "sw_mode" }

    private func saveState() {
        if let d = try? JSONEncoder().encode(queue) { defaults.set(d, forKey: K.queue) }
        defaults.set(index, forKey: K.index)
        defaults.set(mode.rawValue, forKey: K.mode)
    }

    /// 没有在播时点播放条：从缓存榜单里随机起一首，缓存空再去拉一次热歌
    func startSomething() {
        guard current == nil else { return }
        Task {
            var pool: [Song] = []
            for (src, cid) in [("qq", "26"), ("ne", "3778678"), ("qq", "62")] {
                guard let s = Source(rawValue: src) else { continue }
                let cached = s.cachedChart(cid)
                if !cached.isEmpty { pool += cached }
            }
            if pool.isEmpty {
                let fresh = await Source.qq.chart("26")
                if !fresh.isEmpty { pool = fresh }
            }
            guard let first = pool.randomElement() else { return }
            await play(first, in: pool)
        }
    }

    func restore() {
        if let d = defaults.data(forKey: K.queue), let q = try? JSONDecoder().decode([Song].self, from: d) {
            queue = q
        }
        index = defaults.integer(forKey: K.index)
        mode = PlayMode(rawValue: defaults.integer(forKey: K.mode)) ?? .repeatAll
    }
}
