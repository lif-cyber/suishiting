import Foundation

/// 播放权重（口味模型）：和安卓 PlayWeight.java、网页版 st_pw 用同一套常量与公式。
///
/// 信号与分值：
///   - 自然播完（听够 85%）          +3.0
///   - 听了一半以上（35%~85%）       +1.0
///   - 没听到 35% 就被切走           -2.0
///   - 收藏 / 取消收藏               +5.0 / -5.0
///   - 同一首连着再播（单曲循环）     +1.5
///   - 半衰期 7 天，单曲上限 ±12，最多记 600 首
///
/// 随机播放倍率 = 0.55 + 1.5 * sigmoid(w / 2.2) ∈ [0.55, 2.05]
final class PlayWeight {

    static let shared = PlayWeight()

    struct Entry: Codable {
        var w: Double = 0
        var at: Double = 0
        var n: Int = 0
        var done: Int = 0
        var skip: Int = 0
        var artist: String = ""
    }

    static let halfLife: Double = 7 * 24 * 3600
    static let gComplete: Double = 3.0
    static let gMid: Double = 1.0
    static let gSkip: Double = -2.0
    static let gFav: Double = 5.0
    static let gRepeat: Double = 1.5
    static let wMax: Double = 12.0
    static let wMin: Double = -12.0
    static let completeAt: Double = 0.85
    static let midAt: Double = 0.35
    private let maxItems = 600

    private var items: [String: Entry] = [:]
    private var lastKey: String = ""
    private let file = "playweights.json"

    private init() {
        if let saved = Store.load([String: Entry].self, file) {
            items = saved
            lastKey = UserDefaults.standard.string(forKey: "st_pw_last") ?? ""
        }
    }

    // MARK: - 键与持久化

    private func key(_ s: Song) -> String {
        let k = s.dedupeKey
        return k.isEmpty ? "\(s.source)|\(s.id)" : k
    }

    private static func normArtist(_ artist: String) -> String {
        let first = artist.split(whereSeparator: { "&、,，/".contains($0) }).first.map(String.init) ?? ""
        var s = first.trimmingCharacters(in: .whitespaces).lowercased()
        s = s.replacingOccurrences(of: " ", with: "")
        return s
    }

    private func decay(_ w: Double, age: Double) -> Double {
        guard age > 0 else { return w }
        return w * pow(0.5, age / Self.halfLife)
    }

    private func clamp(_ w: Double) -> Double {
        return min(Self.wMax, max(Self.wMin, w))
    }

    private func now() -> Double { Date().timeIntervalSince1970 }

    private func save() {
        _ = Store.save(items, file)
        UserDefaults.standard.set(lastKey, forKey: "st_pw_last")
    }

    private func trim() {
        guard items.count > maxItems else { return }
        let sorted = items.sorted { a, b in
            abs(a.value.w) + a.value.at / Self.halfLife * 0.001 > abs(b.value.w) + b.value.at / Self.halfLife * 0.001
        }
        items = Dictionary(uniqueKeysWithValues: sorted.prefix(maxItems).map { ($0.key, $0.value) })
    }

    private func bump(_ k: String, _ delta: Double, _ kind: String) {
        guard !k.isEmpty else { return }
        let t = now()
        var e = items[k] ?? Entry()
        // 先把旧分按半衰期折到此刻，再加这次的分：隔一周的老分数不会还那么重
        let base = clamp(decay(clamp(e.w), age: t - e.at))
        e.w = clamp(base + delta)
        e.at = t
        e.n += 1
        if kind == "complete" { e.done += 1 }
        if kind == "skip" { e.skip += 1 }
        items[k] = e
        trim()
        save()
    }

    // MARK: - 事件入口

    /// 开始播一首：连着重复播同一首算「单曲循环」加分，顺便记住歌手
    func onStart(_ song: Song) {
        let k = key(song)
        guard !k.isEmpty else { return }
        if k == lastKey { bump(k, Self.gRepeat, "repeat") }
        lastKey = k
        let a = Self.normArtist(song.artist)
        if !a.isEmpty, var e = items[k], e.artist != a {
            e.artist = a
            items[k] = e
            save()
        } else if !a.isEmpty, items[k] == nil {
            var e = Entry()
            e.artist = a
            items[k] = e
            save()
        }
    }

    /// 一首结束：natural=true 是自然播完（含自动续播），false 是被切走
    func onEnd(_ song: Song?, played: Double, total: Double, natural: Bool) {
        guard let song else { return }
        let k = key(song)
        guard !k.isEmpty else { return }
        let d = total > 0 ? total : song.duration
        var ratio = d > 0 ? max(0, min(1.2, played / d)) : (natural ? 1 : 0)
        // 播完那一下 AVPlayer 可能已经归零，别误判成「刚开头就切走」
        if natural, d > 0, played < d / 2 { ratio = 1 }
        if natural, ratio >= Self.completeAt {
            bump(k, Self.gComplete, "complete")
        } else if ratio >= Self.midAt {
            bump(k, Self.gMid, "mid")
        } else {
            bump(k, Self.gSkip, "skip")
        }
    }

    /// 收藏 / 取消收藏
    func setFav(_ song: Song, fav: Bool) {
        let k = key(song)
        guard !k.isEmpty else { return }
        bump(k, fav ? Self.gFav : -Self.gFav, "fav")
    }

    // MARK: - 读

    private func currentWeight(_ k: String, _ t: Double) -> Double {
        guard let e = items[k] else { return 0 }
        return clamp(decay(e.w, age: t - e.at))
    }

    static func sigmoid(_ w: Double) -> Double {
        return 1.0 / (1.0 + exp(-w / 2.2))
    }

    /// 单曲口味 0~1，没听过 = 0.5
    func pref(_ song: Song) -> Double {
        let k = key(song)
        guard !k.isEmpty else { return 0.5 }
        return Self.sigmoid(currentWeight(k, now()))
    }

    /// 随机播放倍率 0.55~2.05
    func factor(_ song: Song) -> Double {
        return 0.55 + 1.5 * pref(song)
    }

    /// 歌手口味：这个歌手权重最高的两首平均
    func artistPref(_ artist: String) -> Double {
        let a = Self.normArtist(artist)
        guard !a.isEmpty else { return 0.5 }
        let t = now()
        var ws: [Double] = []
        for (k, e) in items where e.artist == a {
            ws.append(currentWeight(k, t))
        }
        guard !ws.isEmpty else { return 0.5 }
        ws.sort(by: >)
        let top = ws.prefix(2)
        return Self.sigmoid(top.reduce(0, +) / Double(top.count))
    }

    /// 带权重的洗牌：口味重的容易排在前面，但保留随机性（weight^1.6 轮盘抽样）
    func weightedShuffle(_ songs: [Song], limit: Int = 0) -> [Song] {
        var pool = songs
        var out: [Song] = []
        let cap = limit > 0 ? min(limit, pool.count) : pool.count
        while out.count < cap, !pool.isEmpty {
            var ws: [Double] = []
            var total = 0.0
            for s in pool {
                let w = pow(factor(s), 1.6)
                ws.append(w)
                total += w
            }
            var r = Double.random(in: 0..<max(total, 0.0001))
            var pick = pool.count - 1
            for i in 0..<ws.count {
                r -= ws[i]
                if r <= 0 { pick = i; break }
            }
            out.append(pool.remove(at: pick))
        }
        return out
    }

    /// 口味最重的几个歌手
    func topArtists(_ n: Int) -> [String] {
        let t = now()
        var agg: [String: Double] = [:]
        for (k, e) in items where !e.artist.isEmpty {
            let w = currentWeight(k, t)
            guard w > 0.5 else { continue }
            agg[e.artist, default: 0] += w
        }
        return agg.sorted { $0.value > $1.value }.prefix(n).map { $0.key }
    }

    func summary() -> String {
        let t = now()
        let top = items.map { ($0.key, currentWeight($0.key, t)) }.sorted { $0.1 > $1.1 }.prefix(5)
        let body = top.map { "\($0.0)=\(String(format: "%.1f", $0.1))" }.joined(separator: " · ")
        return "\(items.count) 首" + (body.isEmpty ? "" : " · " + body)
    }

    func clear() {
        items.removeAll()
        lastKey = ""
        save()
    }
}
