import Foundation
import Combine

// MARK: - 音源标识
// 用 String 而不是 enum：网页版有 20+ 源，后续还要能动态增加脚本源，枚举会锁死扩展
enum SourceID {
    static let kuwo = "kuwo"
    static let netease = "netease"
    static let qq = "qq"
    static let kugou = "kugou"
    static let migu = "migu"
    static let apple = "apple"
    static let script = "script"
}

/// 云端 sources.json 的 order 排序：
/// 只调整已启用音源的展示/搜索/换源优先级，不改变用户的开关选择；
/// 未列出的音源保持原相对顺序，配置为空时完全沿用旧顺序。
enum SourceOrder {
    /// 由 RemoteSources 加载/刷新配置时同步，供非主线程搜索路径直接读取
    static var current: [String] = []

    static func apply(_ ids: [String]) -> [String] {
        apply(ids, order: current)
    }

    static func apply(_ ids: [String], order: [String]) -> [String] {
        guard !order.isEmpty, ids.count > 1 else { return ids }
        var rank: [String: Int] = [:]
        for (i, id) in order.enumerated() where rank[id] == nil {
            rank[id] = i
        }
        return ids.enumerated().sorted { a, b in
            let ra = rank[a.element] ?? Int.max
            let rb = rank[b.element] ?? Int.max
            if ra != rb { return ra < rb }
            return a.offset < b.offset
        }.map { $0.element }
    }

    static func rank(_ id: String) -> Int {
        current.firstIndex(of: id) ?? Int.max
    }

    static func rank(_ id: String, in order: [String]) -> Int {
        order.firstIndex(of: id) ?? Int.max
    }
}

// MARK: - 歌曲
struct Song: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var artist: String
    var album: String
    var cover: String
    var duration: TimeInterval
    var source: String
    var url: String
    /// 本地歌同名 .lrc 的绝对路径（可选：老数据没有这个键也能解码）
    var lrcPath: String?

    enum CodingKeys: String, CodingKey {
        case id, name, artist, album, cover, duration, source, url, lrcPath
    }

    /// 自己写一遍解码，只为一件事：解出来的字面量先过 unescape 再进界面。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        name = Song.unescape(try c.decodeIfPresent(String.self, forKey: .name) ?? "")
        artist = Song.unescape(try c.decodeIfPresent(String.self, forKey: .artist) ?? "")
        album = Song.unescape(try c.decodeIfPresent(String.self, forKey: .album) ?? "")
        cover = try c.decodeIfPresent(String.self, forKey: .cover) ?? ""
        duration = try c.decodeIfPresent(TimeInterval.self, forKey: .duration) ?? 0
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? ""
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        lrcPath = try c.decodeIfPresent(String.self, forKey: .lrcPath)
    }

    init(
        id: String = "",
        name: String,
        artist: String = "",
        album: String = "",
        cover: String = "",
        duration: TimeInterval = 0,
        source: String,
        url: String = ""
    ) {
        self.id = id
        self.name = Song.unescape(name)
        self.artist = Song.unescape(artist)
        self.album = Song.unescape(album)
        self.cover = cover
        self.duration = duration
        self.source = source
        self.url = url
    }

    /// 有些源（QQ 搜索最常见）把「&」这类字符原样吐成 `\u0026` 文本，
    /// 不转义就直接显示成「队长\u0026 黄礼格」。这里统一还原成字符。
    static func unescape(_ rawIn: String) -> String {
        // 2027-01-01：酷我会把 & 双重转义成 \\u0026（两个反斜杠），旧实现只解最后一个，
        // 歌手名会留下「周杰伦\&五月天」的残渣。先折叠连续反斜杠再解码，最后清掉残留的「\&」。
        var raw = rawIn
        while raw.contains("\\\\u") {
            raw = raw.replacingOccurrences(of: "\\\\u", with: "\\u")
        }
        guard raw.contains("\\u") else { return raw.replacingOccurrences(of: "\\&", with: "&") }
        var out = String()
        var i = raw.startIndex
        while i < raw.endIndex {
            let ch = raw[i]
            if ch == "\\" {
                let u = raw.index(after: i)
                if u < raw.endIndex, raw[u] == "u" {
                    let start = raw.index(after: u)
                    if let end = raw.index(start, offsetBy: 4, limitedBy: raw.endIndex),
                       let code = UInt32(raw[start..<end], radix: 16) {
                        var value = code
                        var next = end
                        // 代理对（emoji 之类）：\uD83C\uDFA7 → 一个字符
                        if code >= 0xD800, code <= 0xDBFF, end < raw.endIndex, raw[end] == "\\" {
                            let u2 = raw.index(after: end)
                            if u2 < raw.endIndex, raw[u2] == "u" {
                                let s2 = raw.index(after: u2)
                                if let e2 = raw.index(s2, offsetBy: 4, limitedBy: raw.endIndex),
                                   let low = UInt32(raw[s2..<e2], radix: 16),
                                   low >= 0xDC00, low <= 0xDFFF {
                                    value = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
                                    next = e2
                                }
                            }
                        }
                        if let scalar = Unicode.Scalar(value) {
                            out.unicodeScalars.append(scalar)
                            i = next
                            continue
                        }
                    }
                }
            }
            out.append(ch)
            i = raw.index(after: i)
        }
        return out.replacingOccurrences(of: "\\&", with: "&")
    }

    /// 跨源去重键：不同平台的 raw id 不可比，只能靠「规范化歌名 + 歌手」
    var dedupeKey: String {
        let n = Song.normalize(name)
        let a = Song.normalize(artist)
        return a.isEmpty ? n : n + "|" + a
    }

    /// 去掉括号补充信息、标点、空白，再小写，用于跨源比对
    static func normalize(_ raw: String) -> String {
        var t = raw
        for pair in [("(", ")"), ("（", "）"), ("[", "]"), ("【", "】")] {
            guard let open = pair.0.first, let close = pair.1.first else { continue }
            // 反复删，处理嵌套/多个括号段
            var guardCount = 0
            while guardCount < 8,
                  let i = t.firstIndex(of: open),
                  let j = t[i...].firstIndex(of: close) {
                t.removeSubrange(i...j)
                guardCount += 1
            }
        }
        let drop = CharacterSet(charactersIn: " \t\n·—–-_,，.。!！?？'\"“”‘’、/\\")
        t = t.components(separatedBy: drop).joined()
        return t.lowercased()
    }
}

// MARK: - 歌单
struct Playlist: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var songs: [Song]
    var createdAt: Date

    init(id: String = UUID().uuidString, name: String, songs: [Song] = [], createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.songs = songs
        self.createdAt = createdAt
    }
}

// MARK: - 偏好
enum Appearance: String, Codable, CaseIterable {
    case system, light, dark
}

enum PlayMode: String, Codable, CaseIterable {
    case sequential, loop, single, shuffle

    var label: String {
        switch self {
        case .sequential: return "顺序"
        case .loop: return "列表循环"
        case .single: return "单曲循环"
        case .shuffle: return "随机"
        }
    }

    var icon: String {
        switch self {
        case .sequential: return "arrow.right"
        case .loop: return "repeat"
        case .single: return "repeat.1"
        case .shuffle: return "shuffle"
        }
    }
}

// onChange(of: prefs) 需要 Equatable
struct Prefs: Codable, Equatable {
    var appearance: Appearance = .system
    var theme: String = "default"
    var lyricColor: String = ""
    var glass: Double = 1.0
    var enabledSources: [String] = [SourceID.kuwo, SourceID.netease, SourceID.qq, SourceID.kugou]
    var playMode: PlayMode = .sequential
    var rate: Double = 1.0
    var volume: Double = 1.0

    // MARK: 锁屏 / 灵动岛
    /// 总开关：关闭后立刻收掉锁屏卡片
    var liveActivity: Bool = true
    /// 锁屏卡片上显示当前歌词行
    var lockLyrics: Bool = true
    /// 灵动岛里的律动条
    var islandBars: Bool = true
    /// 用封面主色做界面强调色
    var dynamicAccent: Bool = true
    /// 播放页点封面切歌词
    var lyricsOnTap: Bool = true
    /// 触感反馈总开关（3.11.x）：关闭后所有 Haptics 调用静音
    var hapticFeedback: Bool = true

    // MARK: 照网页版「设置 › 播放」补的开关
    /// 打开就接着上次那首继续
    var autoplayOnLaunch: Bool = false
    /// 启动时播放哪个歌单/榜单：空串 = 接着上次那首，其余形如 "chart:qq:26"
    var launchPlaylist: String = ""
    /// 优先音质，取不到就降级
    /// 界面字号缩放（0.85~1.20），设置 › 外观 里调
    var uiScale: Double = 1.0
    var quality: String = "320"
    /// 跟着当前封面缓慢流动的模糊底图
    var dynamicBackground: Bool = true
    /// 底部播放条上滚动当前歌词
    var lyricInBar: Bool = true
    /// 蓝牙歌词：连上蓝牙耳机/车机时把当前歌词行写进媒体信息副标题（会占用歌手那一行），默认关
    var btLyric: Bool = false
    /// 提前把下一首的地址解析好
    var prefetchNext: Bool = true
    /// 切歌时音量渐入，避免爆音
    var fadeIn: Bool = true
    /// 可选音质增强（DSP 链，默认关）
    var enhance: Bool = false
    /// Wi‑Fi 下把听过的歌自动存到本机，离线也能听
    var autoCache: Bool = true
    /// 蜂窝网络（流量/热点）下也自动缓存「当前正在听的那首」
    var autoCacheCellular: Bool = true
    /// 歌词显示翻译（网易云译文，有就显示）
    var showTranslation: Bool = true

    /// 播放页歌词大小（0.8…1.6 倍）。当前行以 23pt 为基准，这个系数直接乘上去
    var lyricScale: Double = 1.0
    /// 歌词整体延迟（秒）。逐字词已经跟音源同源，这里只兜
    /// 「换到另一个版本母带」那一类偏得多的歌，范围留够 5 秒
    var lyricOffset: Double = 0

    init() {}

    /// 显式列出来，别依赖合成的 CodingKeys：
    /// 下面自己写了 init(from:)，键名必须和 encode 用的完全一致
    enum CodingKeys: String, CodingKey {
        case appearance, theme, lyricColor, glass, enabledSources, playMode, rate, volume
        case liveActivity, lockLyrics, islandBars, dynamicAccent, lyricsOnTap, hapticFeedback
        case autoplayOnLaunch, launchPlaylist, quality, dynamicBackground, lyricInBar, prefetchNext, fadeIn, autoCache, autoCacheCellular, showTranslation, enhance
        case lyricScale, lyricOffset, btLyric
    }

    /// 逐键 decodeIfPresent。
    /// 合成的 Decodable 少一个键就整份失败，而 Store.load 失败会**静默退回默认值**——
    /// 也就是说每次加一个新开关，老用户的收藏/歌单还在，设置却被悄悄重置了。
    /// 这里自己解，缺键就用默认值，旧版本写的 prefs.json 也能升级上来。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)

        func str(_ k: CodingKeys, _ d: String) -> String {
            (try? c.decodeIfPresent(String.self, forKey: k)) ?? d
        }
        func dbl(_ k: CodingKeys, _ d: Double) -> Double {
            (try? c.decodeIfPresent(Double.self, forKey: k)) ?? d
        }
        func bool(_ k: CodingKeys, _ d: Bool) -> Bool {
            (try? c.decodeIfPresent(Bool.self, forKey: k)) ?? d
        }

        appearance = (try? c.decodeIfPresent(Appearance.self, forKey: .appearance)) ?? .system
        theme = str(.theme, "default")
        lyricColor = str(.lyricColor, "")
        glass = dbl(.glass, 1.0)
        enabledSources = (try? c.decodeIfPresent([String].self, forKey: .enabledSources))
            ?? [SourceID.kuwo, SourceID.netease, SourceID.qq, SourceID.kugou]
        playMode = (try? c.decodeIfPresent(PlayMode.self, forKey: .playMode)) ?? .sequential
        rate = dbl(.rate, 1.0)
        volume = dbl(.volume, 1.0)

        liveActivity = bool(.liveActivity, true)
        lockLyrics = bool(.lockLyrics, true)
        islandBars = bool(.islandBars, true)
        dynamicAccent = bool(.dynamicAccent, true)
        lyricsOnTap = bool(.lyricsOnTap, true)
        hapticFeedback = bool(.hapticFeedback, true)

        autoplayOnLaunch = bool(.autoplayOnLaunch, false)
        launchPlaylist = str(.launchPlaylist, "")
        quality = str(.quality, "320")
        dynamicBackground = bool(.dynamicBackground, true)
        lyricInBar = bool(.lyricInBar, true)
        btLyric = bool(.btLyric, false)
        prefetchNext = bool(.prefetchNext, true)
        fadeIn = bool(.fadeIn, true)
        enhance = bool(.enhance, false)
        autoCache = bool(.autoCache, true)
        autoCacheCellular = bool(.autoCacheCellular, true)
        showTranslation = bool(.showTranslation, true)

        lyricScale = min(1.6, max(0.8, dbl(.lyricScale, 1.0)))
        lyricOffset = min(5.0, max(-5.0, dbl(.lyricOffset, 0)))
    }
}

// MARK: - 落盘
enum Store {
    static var dir: URL {
        let u = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        if !FileManager.default.fileExists(atPath: u.path) {
            try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        }
        return u
    }

    /// 读盘：主文件不在或解不出来时，退回最近一次成功保存时留的 .bak 备份，
    /// 避免某次写坏/被系统清掉就整份收藏、歌单归零。
    static func load<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        let url = dir.appendingPathComponent(name)
        if let data = try? Data(contentsOf: url), let v = try? JSONDecoder().decode(T.self, from: data) { return v }
        let bak = dir.appendingPathComponent(name + ".bak")
        if let data = try? Data(contentsOf: bak), let v = try? JSONDecoder().decode(T.self, from: data) {
            Log.add("store \(name): 主文件缺失或损坏，已从 .bak 恢复")
            try? data.write(to: url, options: .atomic)
            return v
        }
        return nil
    }

    @discardableResult
    static func save<T: Encodable>(_ value: T, _ name: String) -> Bool {
        let url = dir.appendingPathComponent(name)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let data: Data
        do {
            data = try encoder.encode(value)
        } catch {
            Log.add("store save encode fail \(name): \(error)")
            return false
        }
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            // atomic 失败时退回直接写，至少别静默丢数据
            Log.add("store save atomic fail \(name): \(error)")
            do { try data.write(to: url) } catch {
                Log.add("store save fail \(name): \(error)")
                return false
            }
        }
        // 留一份备份，主文件丢了/坏了还能找回
        let bak = dir.appendingPathComponent(name + ".bak")
        try? data.write(to: bak, options: .atomic)
        return true
    }
}

// MARK: - 曲库（全局单一实例，UI 直接观察）
final class Library: ObservableObject {
    static let shared = Library()

    @Published var favorites: [Song] = []
    @Published var playlists: [Playlist] = []
    @Published var recent: [Song] = []
    @Published var prefs: Prefs = Prefs()
    /// 当前生效音源：保留用户的开关范围，仅按云端 order 排优先级
    var activeSources: [String] { SourceOrder.apply(prefs.enabledSources) }
    /// 搜过的词按次数记，用来支撑「熟悉」那张卡（网页版就是这套加权）
    @Published var searchWords: [String: Int] = [:]
    /// 从手机里导入的本地歌
    @Published var localSongs: [Song] = []
    /// 最近搜索点开过的歌。系统「最近搜索」列表要显示封面和「歌曲 · 歌手」，
    /// 光有词是不够的，所以把实体也记下来。
    @Published var recentSearchSongs: [Song] = []

    private let favoritesFile = "favorites.json"
    private let playlistsFile = "playlists.json"
    private let recentFile = "recent.json"
    private let prefsFile = "prefs.json"
    private let searchFile = "searchwords.json"
    private let localFile = "localsongs.json"
    private let recentSearchFile = "recentsearchsongs.json"

    private init() {
        favorites = Store.load([Song].self, favoritesFile) ?? []
        playlists = Store.load([Playlist].self, playlistsFile) ?? []
        recent = Store.load([Song].self, recentFile) ?? []
        prefs = Store.load(Prefs.self, prefsFile) ?? Prefs()
        searchWords = Store.load([String: Int].self, searchFile) ?? [:]
        localSongs = Store.load([Song].self, localFile) ?? []
        recentSearchSongs = Store.load([Song].self, recentSearchFile) ?? []
    }

    func flush() {
        Store.save(favorites, favoritesFile)
        Store.save(playlists, playlistsFile)
        Store.save(recent, recentFile)
        Store.save(prefs, prefsFile)
        Store.save(searchWords, searchFile)
        Store.save(localSongs, localFile)
        Store.save(recentSearchSongs, recentSearchFile)
    }

    // MARK: 搜索词加权
    func recordSearch(_ word: String) {
        let w = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !w.isEmpty else { return }
        searchWords[w, default: 0] += 1
        if searchWords.count > 120 {
            // 只留用得最多的 60 个，避免无限膨胀
            let kept = searchWords.sorted { $0.value > $1.value }.prefix(60)
            searchWords = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        }
        Store.save(searchWords, searchFile)
    }

    /// 搜索页「最近搜过 › 清空」
    func clearSearchWords() {
        searchWords.removeAll()
        Store.save(searchWords, searchFile)
    }

    /// 记一条「最近搜索」实体（歌曲）
    func recordSearchSong(_ song: Song) {
        recentSearchSongs.removeAll { $0.dedupeKey == song.dedupeKey }
        recentSearchSongs.insert(song, at: 0)
        if recentSearchSongs.count > 10 {
            recentSearchSongs.removeLast(recentSearchSongs.count - 10)
        }
        Store.save(recentSearchSongs, recentSearchFile)
    }

    /// 清空「最近搜索」（词和实体一起清，苹果那个红色「清除」就是这行为）
    func clearRecentSearches() {
        searchWords.removeAll()
        recentSearchSongs.removeAll()
        Store.save(searchWords, searchFile)
        Store.save(recentSearchSongs, recentSearchFile)
    }

    /// 「熟悉」用：按次数从高到低取几个词
    func topSearchWords(_ n: Int) -> [String] {
        searchWords.sorted { $0.value > $1.value }.prefix(n).map { $0.key }
    }

    // MARK: 本地音乐
    func addLocal(_ song: Song) {
        guard !localSongs.contains(where: { $0.url == song.url }) else { return }
        localSongs.insert(song, at: 0)
        flush()
    }

    func removeLocal(_ song: Song) {
        localSongs.removeAll { $0.url == song.url }
        flush()
    }

    // MARK: 收藏
    func isFavorite(_ song: Song) -> Bool {
        favorites.contains { $0.dedupeKey == song.dedupeKey }
    }

    @discardableResult
    func toggleFavorite(_ song: Song) -> Bool {
        if let i = favorites.firstIndex(where: { $0.dedupeKey == song.dedupeKey }) {
            favorites.remove(at: i)
            flush()
            PlayWeight.shared.setFav(song, fav: false)
            return false
        }
        favorites.insert(song, at: 0)
        flush()
        PlayWeight.shared.setFav(song, fav: true)
        return true
    }

    /// 批量收藏：一次写盘，返回真正新增的首数（已在收藏里的跳过）
    @discardableResult
    func addFavorites(_ songs: [Song]) -> Int {
        var known = Set(favorites.map { $0.dedupeKey })
        var added: [Song] = []
        for s in songs where known.insert(s.dedupeKey).inserted { added.append(s) }
        guard !added.isEmpty else { return 0 }
        favorites.insert(contentsOf: added, at: 0)
        flush()
        return added.count
    }

    /// 批量取消收藏：一次写盘，返回真正移除的首数
    @discardableResult
    func removeFavorites(_ songs: [Song]) -> Int {
        let gone = Set(songs.map { $0.dedupeKey })
        let before = favorites.count
        favorites.removeAll { gone.contains($0.dedupeKey) }
        let removed = before - favorites.count
        if removed > 0 { flush() }
        return removed
    }

    // MARK: 最近播放
    func pushRecent(_ song: Song) {
        recent.removeAll { $0.dedupeKey == song.dedupeKey }
        recent.insert(song, at: 0)
        if recent.count > 200 { recent.removeLast(recent.count - 200) }
        Store.save(recent, recentFile)
    }

    func clearRecent() {
        guard !recent.isEmpty else { return }
        recent = []
        Store.save(recent, recentFile)
    }

    // MARK: 歌单
    func createPlaylist(named name: String) -> Playlist {
        createPlaylist(named: name, songs: [])
    }

    /// 一键建歌单：直接把一批歌塞进新歌单，省掉「先建、再一首首加」两步
    @discardableResult
    func createPlaylist(named name: String, songs: [Song]) -> Playlist {
        var seen = Set<String>()
        var picked: [Song] = []
        for s in songs where seen.insert(s.dedupeKey).inserted { picked.append(s) }
        let p = Playlist(name: name, songs: picked)
        playlists.insert(p, at: 0)
        flush()
        return p
    }

    func deletePlaylist(_ id: String) {
        playlists.removeAll { $0.id == id }
        flush()
    }

    func add(_ song: Song, toPlaylist id: String) {
        add([song], toPlaylist: id)
    }

    /// 批量加入：同一批里重复的歌、歌单里已有的歌都跳过，返回真正新增的首数
    @discardableResult
    func add(_ songs: [Song], toPlaylist id: String) -> Int {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return 0 }
        var known = Set(playlists[i].songs.map { $0.dedupeKey })
        var added = 0
        for s in songs where known.insert(s.dedupeKey).inserted {
            playlists[i].songs.append(s)
            added += 1
        }
        if added > 0 { flush() }
        return added
    }

    func remove(_ song: Song, fromPlaylist id: String) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].songs.removeAll { $0.dedupeKey == song.dedupeKey }
        flush()
    }

    /// 批量移出歌单：一次写盘，返回真正移除的首数
    @discardableResult
    func remove(_ songs: [Song], fromPlaylist id: String) -> Int {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return 0 }
        let gone = Set(songs.map { $0.dedupeKey })
        let before = playlists[i].songs.count
        playlists[i].songs.removeAll { gone.contains($0.dedupeKey) }
        let removed = before - playlists[i].songs.count
        if removed > 0 { flush() }
        return removed
    }

    /// 歌单改名：空名直接忽略，返回是否改成功
    @discardableResult
    func renamePlaylist(_ id: String, to name: String) -> Bool {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, let i = playlists.firstIndex(where: { $0.id == id }) else { return false }
        playlists[i].name = n
        flush()
        return true
    }
}
