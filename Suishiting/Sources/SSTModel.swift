import Foundation
import Combine
import UIKit

// MARK: - 歌曲
struct Song: Identifiable, Hashable, Codable {
    var sid: String
    var src: String            // qq / ne / kw / kg / local
    var name: String
    var artist: String = ""
    var album: String = ""
    var cover: String = ""
    var lyric: String = ""
    var quality: String = ""
    var duration: Double = 0

    var id: String { "\(src)|\(sid)" }

    var srcName: String {
        switch src {
        case "qq": return "QQ 音乐"
        case "ne": return "网易云"
        case "kw": return "酷我"
        case "kg": return "酷狗"
        case "local": return "本机"
        default: return src
        }
    }

    static func local(path: String, name: String) -> Song {
        Song(sid: "file://" + path, src: "local", name: name, artist: "本机")
    }
}

// MARK: - 歌单
struct Playlist: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var songs: [Song] = []
}

// MARK: - 设置
enum AppearanceMode: Int, Codable, CaseIterable {
    case system = 0, light = 1, dark = 2
    var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
    var style: UIUserInterfaceStyle {
        switch self {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
}

// MARK: - 数据层（Primuse 那条：一个统一 Library，上层视图只读它）
@MainActor
final class Library: ObservableObject {
    static let shared = Library()

    @Published var favorites: [Song] = []
    @Published var playlists: [Playlist] = []
    @Published var history: [Song] = []
    @Published var heat: [String: Int] = [:]        // yyyy-MM-dd -> 次数
    @Published var downloads: [DownloadItem] = []
    @Published var localFiles: [LocalFile] = []
    @Published var appearance: AppearanceMode = .system
    @Published var lyricColorHex: UInt32 = 0xFA2D48
    @Published var enabledSources: [String: Bool] = ["qq": true, "ne": true, "kw": true, "kg": true]
    @Published var sourceOrder: [String] = ["qq", "ne", "kw", "kg"]
    @Published var recentSearch: [String] = []

    struct DownloadItem: Codable, Hashable, Identifiable {
        var id: String { path }
        var name: String
        var artist: String
        var path: String
        var duration: Double
    }
    struct LocalFile: Codable, Hashable, Identifiable {
        var id: String { path }
        var name: String
        var path: String
    }

    private let defaults = UserDefaults.standard
    private var bag = Set<AnyCancellable>()

    private enum Key {
        static let favs = "sw_favs", lists = "sw_playlists", hist = "sw_history"
        static let heat = "sw_heat", dl = "sw_dl", local = "sw_local"
        static let appearance = "sw_appearance", lyric = "sw_lyric", srcs = "sw_srcs"
        static let order = "sw_order", recent = "sw_recent"
    }

    private init() { load(); observe() }

    // MARK: 收藏
    func isFavorite(_ s: Song) -> Bool { favorites.contains { $0.id == s.id } }

    func toggleFavorite(_ s: Song) {
        if let i = favorites.firstIndex(where: { $0.id == s.id }) {
            favorites.remove(at: i)
        } else {
            favorites.insert(s, at: 0)
        }
    }

    // MARK: 歌单
    func createPlaylist(_ name: String) {
        playlists.append(Playlist(name: name))
    }

    func add(_ s: Song, to listName: String) {
        guard let i = playlists.firstIndex(where: { $0.name == listName }) else { return }
        if !playlists[i].songs.contains(where: { $0.id == s.id }) {
            playlists[i].songs.append(s)
        }
    }

    func remove(at offsets: IndexSet, from listName: String) {
        guard let i = playlists.firstIndex(where: { $0.name == listName }) else { return }
        playlists[i].songs.remove(atOffsets: offsets)
    }

    // MARK: 历史 / 足迹
    func rememberSearch(_ word: String) {
        let w = word.trimmingCharacters(in: .whitespaces)
        guard w.count > 0 else { return }
        recentSearch.removeAll { $0 == w }
        recentSearch.insert(w, at: 0)
        if recentSearch.count > 12 { recentSearch = Array(recentSearch.prefix(12)) }
    }

    func clearRecentSearch() { recentSearch = [] }

    // MARK: 歌单编辑
    func renamePlaylist(_ old: String, to new: String) {
        guard let i = playlists.firstIndex(where: { $0.name == old }), !new.isEmpty else { return }
        playlists[i].name = new
    }

    func deletePlaylist(_ name: String) {
        playlists.removeAll { $0.name == name }
    }

    func moveSong(in listName: String, from: IndexSet, to: Int) {
        guard let i = playlists.firstIndex(where: { $0.name == listName }) else { return }
        playlists[i].songs.move(fromOffsets: from, toOffset: to)
    }

    func removeSong(in listName: String, at offsets: IndexSet) {
        guard let i = playlists.firstIndex(where: { $0.name == listName }) else { return }
        playlists[i].songs.remove(atOffsets: offsets)
    }

    /// 按用户排序返回已启用的音源（搜索、榜单都用这个顺序）
    var orderedSources: [Source] {
        sourceOrder.compactMap { Source(rawValue: $0) }.filter { isOn($0.rawValue) }
    }

    func orderIndex(of raw: String) -> Int {
        sourceOrder.firstIndex(of: raw) ?? 99
    }

    func logPlay(_ s: Song) {
        history.removeAll { $0.id == s.id }
        history.insert(s, at: 0)
        if history.count > 300 { history.removeLast(history.count - 300) }
        let day = Self.dayFormatter.string(from: Date())
        heat[day, default: 0] += 1
    }

    // MARK: 下载 / 本地
    func addDownload(_ item: DownloadItem) {
        downloads.removeAll { $0.path == item.path }
        downloads.insert(item, at: 0)
    }

    func removeDownload(_ path: String) {
        downloads.removeAll { $0.path == path }
        try? FileManager.default.removeItem(atPath: path)
    }

    func addLocal(_ f: LocalFile) {
        localFiles.removeAll { $0.path == f.path }
        localFiles.append(f)
    }

    // MARK: 音源开关
    func isOn(_ src: String) -> Bool { enabledSources[src] ?? true }
    func setSource(_ src: String, on: Bool) { enabledSources[src] = on }
    var activeSources: [String] { ["qq", "ne", "kw", "kg"].filter { isOn($0) } }

    // MARK: 足迹统计
    var totalPlays: Int { heat.values.reduce(0, +) }
    var activeDays: Int { heat.values.filter { $0 > 0 }.count }
    var busiestDay: (String, Int) {
        heat.max { $0.value < $1.value }.map { ($0.key, $0.value) } ?? ("—", 0)
    }

    static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    // MARK: 持久化
    private func observe() {
        $favorites.sink { [weak self] v in self?.save(v, Key.favs) }.store(in: &bag)
        $playlists.sink { [weak self] v in self?.save(v, Key.lists) }.store(in: &bag)
        $history.sink { [weak self] v in self?.save(v, Key.hist) }.store(in: &bag)
        $heat.sink { [weak self] v in self?.save(v, Key.heat) }.store(in: &bag)
        $downloads.sink { [weak self] v in self?.save(v, Key.dl) }.store(in: &bag)
        $localFiles.sink { [weak self] v in self?.save(v, Key.local) }.store(in: &bag)
        $appearance.sink { [weak self] v in self?.save(v.rawValue, Key.appearance) }.store(in: &bag)
        $lyricColorHex.sink { [weak self] v in self?.save(Int(v), Key.lyric) }.store(in: &bag)
        $enabledSources.sink { [weak self] v in self?.save(v, Key.srcs) }.store(in: &bag)
        $sourceOrder.sink { [weak self] v in self?.save(v, Key.order) }.store(in: &bag)
        $recentSearch.sink { [weak self] v in self?.save(v, Key.recent) }.store(in: &bag)
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }

    private func read<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func load() {
        favorites = read([Song].self, Key.favs) ?? []
        playlists = read([Playlist].self, Key.lists) ?? []
        history = read([Song].self, Key.hist) ?? []
        heat = read([String: Int].self, Key.heat) ?? [:]
        downloads = read([DownloadItem].self, Key.dl) ?? []
        localFiles = read([LocalFile].self, Key.local) ?? []
        if let raw = read(Int.self, Key.appearance) { appearance = AppearanceMode(rawValue: raw) ?? .system }
        if let raw = read(Int.self, Key.lyric) { lyricColorHex = UInt32(raw) }
        enabledSources = read([String: Bool].self, Key.srcs) ?? ["qq": true, "ne": true, "kw": true, "kg": true]
        let savedOrder = read([String].self, Key.order) ?? []
        let known = Source.allCases.map { $0.rawValue }
        sourceOrder = savedOrder.filter { known.contains($0) } + known.filter { !savedOrder.contains($0) }
        recentSearch = read([String].self, Key.recent) ?? []
    }

    func clearHistory() {
        history = []
        heat = [:]
    }

    func resetAll() {
        favorites = []; playlists = []; history = []; heat = [:]; downloads = []; localFiles = []
        appearance = .system; lyricColorHex = 0xFA2D48
        enabledSources = ["qq": true, "ne": true, "kw": true, "kg": true]
    }
}

// MARK: - 歌词
struct LyricLine: Identifiable, Hashable {
    var id = UUID()
    var time: Double
    var text: String
    var translation: String = ""
}

enum LRC {
    /// 原文 + 翻译对齐成一轨
    static func parse(_ raw: String, translation: String = "") -> [LyricLine] {
        var lines = parse(raw)
        guard !translation.isEmpty else { return lines }
        let tr = parse(translation)
        guard !tr.isEmpty else { return lines }
        var bucket: [Int: String] = [:]
        for t in tr { bucket[Int((t.time * 10).rounded())] = t.text }
        for i in lines.indices {
            if let hit = bucket[Int((lines[i].time * 10).rounded())] { lines[i].translation = hit }
        }
        return lines
    }

    static func parse(_ raw: String) -> [LyricLine] {
        guard !raw.isEmpty else { return [] }
        var lines: [LyricLine] = []
        let pattern = try? NSRegularExpression(pattern: "\\[(\\d{1,2}):(\\d{1,2})(?:\\.(\\d{1,3}))?\\]")
        for row in raw.components(separatedBy: .newlines) {
            let trimmed = row.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, let re = pattern else { continue }
            let ns = trimmed as NSString
            let matches = re.matches(in: trimmed, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { continue }
            let body = ns.substring(from: matches.last!.range.location + matches.last!.range.length)
                .trimmingCharacters(in: .whitespaces)
            guard !body.isEmpty else { continue }
            for m in matches {
                let mm = ns.substring(with: m.range(at: 1))
                let ss = ns.substring(with: m.range(at: 2))
                let frac = m.range(at: 3).location == NSNotFound ? "0" : ns.substring(with: m.range(at: 3))
                let time = Double(mm)! * 60 + Double(ss)! + Double("0." + frac)!
                lines.append(LyricLine(time: time, text: body))
            }
        }
        return lines.sorted { $0.time < $1.time }
    }
}
