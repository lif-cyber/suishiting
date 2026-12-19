import Foundation
import Network
import Combine

/// 离线缓存里的一首歌
struct OfflineEntry: Codable, Hashable {
    var song: Song
    var fileName: String
    var bytes: Int64
    var savedAt: Date
}

/// 离线音频缓存。
///
/// 设计目标：
/// 1. 听到好听的歌不用手动管，Wi‑Fi 下播放过的歌自动存一份，下次没网也能放；
/// 2. 也可以手动点下载，马上存到本机；
/// 3. 播放时优先用本地文件，切歌零等待，顺带省流量。
///
/// 文件放在 Documents/Offline，索引写 offline.json（只记文件名 + 字节数 + 歌曲信息）。
/// 不写 Caches：Caches 会被系统在内存紧张时清掉，离线歌就被悄悄删了。
@MainActor
final class AudioCache: ObservableObject {
    static let shared = AudioCache()

    /// dedupeKey → 条目
    @Published private(set) var entries: [String: OfflineEntry] = [:]
    /// dedupeKey → 0…1
    @Published private(set) var progress: [String: Double] = [:]
    /// 这次运行里下载失败过的（不自动重试，手动点下载会清掉）
    @Published private(set) var failed: Set<String> = []
    /// 正在后台缓存的歌（设置›离线音乐里显示进度用）
    @Published private(set) var pendingList: [Song] = []
    @Published private(set) var totalBytes: Int64 = 0
    /// 当前网络是不是不计流量的 Wi‑Fi（手机热点/蜂窝算昂贵网络）
    @Published private(set) var isWiFi: Bool = true

    private var tasks: [String: Task<Void, Never>] = [:]
    private var monitor: NWPathMonitor?
    private let indexFile = "offline.json"
    /// 自动缓存总上限 1.5GB：超了按保存时间从旧到新清，不碰正在下载的
    private let maxBytes: Int64 = 1_500_000_000

    var dir: URL {
        let u = Store.dir.appendingPathComponent("Offline", isDirectory: true)
        if !FileManager.default.fileExists(atPath: u.path) {
            try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        }
        return u
    }

    private init() {
        if let list = Store.load([OfflineEntry].self, indexFile) {
            entries = Dictionary(uniqueKeysWithValues: list.map { ($0.song.dedupeKey, $0) })
        }
        // 索引里有、文件已经不在的条目清掉（比如用户从「文件」App 删了）
        entries = entries.filter { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0.value.fileName).path) }
        totalBytes = entries.values.reduce(0) { $0 + $1.bytes }
        startMonitor()
    }

    private func startMonitor() {
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] path in
            // isExpensive：蜂窝 / 个人热点都是 true；只有普通 Wi‑Fi 才自动缓存
            let wifi = path.status == .satisfied && !path.isExpensive
            Task { @MainActor in
                guard let self else { return }
                if self.isWiFi != wifi { self.isWiFi = wifi }
            }
        }
        m.start(queue: DispatchQueue(label: "suishiting.audio.cache.net"))
        monitor = m
    }

    func key(_ song: Song) -> String { song.dedupeKey }

    func localURL(for song: Song) -> URL? {
        guard let e = entries[key(song)] else { return nil }
        let u = dir.appendingPathComponent(e.fileName)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    func isCached(_ song: Song) -> Bool { localURL(for: song) != nil }

    func isDownloading(_ song: Song) -> Bool { tasks[key(song)] != nil }

    func fraction(_ song: Song) -> Double? { progress[key(song)] }

    /// 按保存时间倒序的条目（我的 › 离线音乐 用）
    var sortedEntries: [OfflineEntry] {
        entries.values.sorted { $0.savedAt > $1.savedAt }
    }

    /// 手动下载（强制重新解析地址，清掉失败标记）
    func download(_ song: Song) {
        guard song.source != "local" else { return }
        let k = key(song)
        guard tasks[k] == nil, localURL(for: song) == nil else { return }
        failed.remove(k)
        begin(song: song, remote: nil)
    }

    /// 自动缓存：只在 Wi‑Fi、开了「自动缓存」、没缓存过、没在下载时触发。
    /// remote 是调用方刚解析出来的直链，能省一次取址。
    /// isCurrent=true 表示这是正在听的那首：蜂窝/热点下只要开了「蜂窝也自动缓存」也存；
    /// 预取的下一首（isCurrent=false）仍然只在 Wi‑Fi 下自动存，省流量。
    func cacheIfNeeded(_ song: Song, remote: String?, isCurrent: Bool = false) {
        let prefs = Library.shared.prefs
        guard prefs.autoCache else { return }
        let allow = isWiFi || (isCurrent && prefs.autoCacheCellular)
        guard allow else { return }
        guard song.source != "local" else { return }
        let k = key(song)
        guard localURL(for: song) == nil, tasks[k] == nil, !failed.contains(k) else { return }
        begin(song: song, remote: remote)
    }

    private func begin(song: Song, remote: String?) {
        let k = key(song)
        progress[k] = 0
        if !pendingList.contains(where: { key($0) == k }) { pendingList.append(song) }
        tasks[k] = Task { [weak self] in
            guard let self else { return }
            do {
                var raw = remote
                if raw == nil {
                    raw = try await SourceRegistry.resolve(song)
                }
                guard let direct = raw, let url = URLSafe.url(direct) else { throw HTTPError.badURL }
                guard await HTTP.looksLikeAudio(direct) else { throw HTTPError.notAudio }
                try await self.fetchToDisk(song: song, url: url, direct: direct)
            } catch {
                if !Task.isCancelled, !(error is CancellationError) {
                    let kk = k
                    let name = song.name
                    let artist = song.artist
                    let desc = "\(error)"
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        // 失败不弹窗，记到 failed 里，界面图标会变回可重试状态；日志留现场
                        if !self.entries.keys.contains(kk) { self.failed.insert(kk) }
                        Log.add("offline failed: \(name) - \(artist) · \(desc)")
                    }
                }
            }
            await MainActor.run { [weak self] in
                self?.tasks[k] = nil
                self?.progress[k] = nil
                self?.pendingList.removeAll { self?.key($0) == k }
            }
        }
    }

    /// 流式下载到文件。边下边写，进度按 Content-Length 汇报；
    /// 下完校验大小（太小基本是试听片段或错误页，直接丢弃）。
    private func fetchToDisk(song: Song, url: URL, direct: String) async throws {
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        let headers = MusicEngine.playHeaders(for: song, url: url)
        for (hk, hv) in headers { req.setValue(hv, forHTTPHeaderField: hk) }

        let (bytes, resp) = try await URLSession.shared.bytes(for: req)
        guard let http = resp as? HTTPURLResponse else { throw HTTPError.empty }
        guard (200...299).contains(http.statusCode) else { throw HTTPError.status(http.statusCode) }

        let ct = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if ct.contains("text/html") || ct.contains("application/json") { throw HTTPError.notAudio }
        if ct.contains("audio/mpegurl") || ct.contains("application/vnd.apple.mpegurl") { throw HTTPError.notAudio }

        let expect = http.expectedContentLength
        let ext = Self.ext(for: direct, ct: ct)
        let fileName = Self.fileName(for: song, ext: ext)
        let dest = dir.appendingPathComponent(fileName)
        _ = FileManager.default.createFile(atPath: dest.path, contents: nil)
        let handle = try FileHandle(forWritingTo: dest)
        defer { try? handle.close() }

        var written: Int64 = 0
        var lastPush: Double = 0
        var buf = Data()
        buf.reserveCapacity(64 * 1024)
        let k = key(song)

        do {
            for try await b in bytes {
                buf.append(b)
                if buf.count >= 64 * 1024 {
                    try handle.write(contentsOf: buf)
                    written += Int64(buf.count)
                    buf.removeAll(keepingCapacity: true)
                    if expect > 0 {
                        let f = Double(written) / Double(expect)
                        if f - lastPush >= 0.03 {
                            lastPush = f
                            progress[k] = min(0.99, f)
                        }
                    }
                }
            }
            if !buf.isEmpty {
                try handle.write(contentsOf: buf)
                written += Int64(buf.count)
            }
        } catch {
            // 关文件句柄交给 defer，这里只删半截文件
            try? FileManager.default.removeItem(at: dest)
            throw error
        }

        // 100KB 以下：30~45 秒试听片段或错误占位，不当成完整音频
        guard written > 100_000 else {
            try? FileManager.default.removeItem(at: dest)
            throw HTTPError.empty
        }

        let entry = OfflineEntry(song: song, fileName: fileName, bytes: written, savedAt: Date())
        entries[k] = entry
        progress[k] = 1
        trimIfNeeded(keeping: k)
        saveIndex()
        totalBytes = entries.values.reduce(0) { $0 + $1.bytes }
        Log.add("offline saved: \(song.name) - \(song.artist) · \(written)B")
    }

    /// 超出上限时从最旧的开始删，刚刚存进来的这首保留
    private func trimIfNeeded(keeping key: String) {
        var total = entries.values.reduce(0) { $0 + $1.bytes }
        guard total > maxBytes else { return }
        let olds = entries.values
            .filter { $0.song.dedupeKey != key }
            .sorted { $0.savedAt < $1.savedAt }
        for e in olds {
            guard total > maxBytes else { break }
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(e.fileName))
            entries[e.song.dedupeKey] = nil
            total -= e.bytes
            Log.add("offline evicted (over limit): \(e.song.name) · \(e.bytes)B")
        }
    }

    func cancel(_ song: Song) {
        let k = key(song)
        tasks[k]?.cancel()
        tasks[k] = nil
        progress[k] = nil
        pendingList.removeAll { key($0) == k }
    }

    /// 取消下载 + 删除本地文件
    func remove(_ song: Song) {
        let k = key(song)
        cancel(song)
        failed.remove(k)
        if let e = entries[k] {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(e.fileName))
            entries[k] = nil
            saveIndex()
            totalBytes = entries.values.reduce(0) { $0 + $1.bytes }
        }
    }

    func clearAll() {
        for (_, t) in tasks { t.cancel() }
        tasks.removeAll()
        progress.removeAll()
        failed.removeAll()
        pendingList.removeAll()
        entries.removeAll()
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        saveIndex()
        totalBytes = 0
    }

    private func saveIndex() {
        let list = entries.values.sorted { $0.savedAt < $1.savedAt }
        Store.save(list, indexFile)
    }

    private static func ext(for raw: String, ct: String) -> String {
        let s = raw.lowercased()
        if ct.contains("flac") || s.contains(".flac") { return "flac" }
        if ct.contains("mpeg") || ct.contains("mp3") || s.contains(".mp3") { return "mp3" }
        if ct.contains("mp4") || ct.contains("m4a") || s.contains(".m4a") { return "m4a" }
        if ct.contains("ogg") || s.contains(".ogg") { return "ogg" }
        if ct.contains("wav") || s.contains(".wav") { return "wav" }
        return "mp3"
    }

    /// 稳定文件名：dedupeKey 的 FNV-1a 哈希（Swift 的 hashValue 每次启动都变，不能用）
    private static func fileName(for song: Song, ext: String) -> String {
        var h: UInt64 = 1469598103934665603
        for b in song.dedupeKey.utf8 {
            h ^= UInt64(b)
            h = h &* 1099511628211
        }
        return String(h, radix: 16) + "." + ext
    }
}