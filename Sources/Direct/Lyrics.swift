import Foundation

// MARK: - 歌词行

struct LyricLine: Identifiable, Hashable {
    var time: TimeInterval
    var text: String
    /// 时间戳天然唯一，直接拿来当 id，省掉 UUID 让 ForEach 稳定复用
    var id: TimeInterval { time }
}

// MARK: - 歌词
//
// 三条取词路径，按「最可能有」排序：
// 1. 聚合站结果自带 lrc 地址 —— 把 url 里的 get=url 改成 get=lrc 就是歌词，sign 通用，
//    而且实测不需要 mk_visit cookie，最省事。
// 2. 酷我 m.kuwo.cn/newh5/singles/songinfoandlrc —— 直接回逐行时间，不用解析 LRC。
// 3. 网易 /api/song/lyric —— 回原始 LRC 文本。
// 都没有就回空数组，播放页自动退回封面视图，不弹任何错误。

enum Lyrics {
    private static var cache: [String: [LyricLine]] = [:]
    private static let lock = NSLock()

    static func cached(_ song: Song) -> [LyricLine]? {
        lock.lock(); defer { lock.unlock() }
        return cache[song.dedupeKey]
    }

    private static func remember(_ song: Song, _ lines: [LyricLine]) {
        lock.lock(); cache[song.dedupeKey] = lines; lock.unlock()
    }

    /// 本地 .lrc 可能是 UTF-8，也可能是 Windows 下存的 GB18030，两种都试
    private static func readText(_ path: String) -> String? {
        if let s = try? String(contentsOfFile: path, encoding: .utf8), !s.isEmpty { return s }
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        let gb = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
        )
        return String(data: data, encoding: gb)
    }

    static func fetch(_ song: Song) async -> [LyricLine] {
        if let hit = cached(song) { return hit }

        // 本地歌：先看同名 .lrc
        if let p = song.lrcPath, !p.isEmpty, let text = readText(p) {
            let lines = parse(text)
            remember(song, lines)
            return lines
        }

        var lines: [LyricLine] = []
        if song.id.hasPrefix(JBSou.mark) {
            lines = await viaJBSouPath(song)
        } else if song.source == SourceID.kuwo {
            lines = await viaKuwo(song)
        } else if song.source == SourceID.netease {
            lines = await viaNetease(song)
        }

        // 兜底：按「歌名 歌手」问一次聚合站，拿它的 lrc 地址
        if lines.isEmpty {
            lines = await viaJBSouSearch(song)
        }

        // 有些 LRC 第一行就是「歌名-歌手」，也会被当歌词显示
        let wantName = Song.normalize(song.name)
        if wantName.count >= 2, let first = lines.first,
           Song.normalize(first.text).contains(wantName) {
            lines.removeFirst()
        }

        lock.lock()
        cache[song.dedupeKey] = lines
        lock.unlock()
        return lines
    }

    // MARK: 取词

    private static func viaJBSouPath(_ song: Song) async -> [LyricLine] {
        var path = song.id
        if path.hasPrefix(JBSou.mark) { path = String(path.dropFirst(JBSou.mark.count)) }
        guard path.contains("get=url") else { return [] }
        let lrcPath = path.replacingOccurrences(of: "get=url", with: "get=lrc")
        guard let text = try? await HTTP.text(JBSou.base + lrcPath, headers: ["Referer": JBSou.base]) else { return [] }
        return parse(text)
    }

    private static func viaJBSouSearch(_ song: Song) async -> [LyricLine] {
        let q = song.artist.isEmpty ? song.name : "\(song.name) \(song.artist)"
        let wantName = Song.normalize(song.name)
        let wantArtist = Song.normalize(song.artist)

        for kind in [JBSou.Kind.kuwo, .netease, .qq] {
            guard let hits = try? await JBSou.search(q, kind: kind) else { continue }
            let best = hits.first { hit in
                let n = Song.normalize(hit.name)
                let a = Song.normalize(hit.artist)
                guard n == wantName || n.contains(wantName) else { return false }
                return wantArtist.isEmpty || a.isEmpty || a.contains(wantArtist) || wantArtist.contains(a)
            }
            guard let best, best.id.hasPrefix(JBSou.mark) else { continue }
            var path = String(best.id.dropFirst(JBSou.mark.count))
            path = path.replacingOccurrences(of: "get=url", with: "get=lrc")
            if let text = try? await HTTP.text(JBSou.base + path, headers: ["Referer": JBSou.base]) {
                let lines = parse(text)
                if !lines.isEmpty { return lines }
            }
        }
        return []
    }

    private static func viaKuwo(_ song: Song) async -> [LyricLine] {
        let u = "https://m.kuwo.cn/newh5/singles/songinfoandlrc?httpsStatus=1&musicId=\(HTTP.escape(song.id))"
        guard let root = try? await HTTP.json(u, referer: "https://m.kuwo.cn/") else { return [] }
        guard let list = J.arr(J.value(root, "data.lrclist")) else { return [] }

        var out: [LyricLine] = []
        for item in list {
            guard let d = J.dict(item) else { continue }
            // 酷我这里的 time 是「秒」的字符串（12.34），不是 mm:ss
            let sec = J.double(d["time"])
            let text = Entities.decode(J.string(d["lineLyric"]))
            guard sec.isFinite, sec >= 0 else { continue }
            out.append(LyricLine(time: sec, text: clean(text)))
        }
        return normalize(out)
    }

    private static func viaNetease(_ song: Song) async -> [LyricLine] {
        let u = "https://music.163.com/api/song/lyric?id=\(HTTP.escape(song.id))&lv=1&kv=1&tv=-1"
        guard let root = try? await HTTP.json(u, referer: "https://music.163.com/") else { return [] }
        guard let raw = J.value(root, "lrc.lyric") as? String else { return [] }
        return parse(raw)
    }

    // MARK: LRC 解析
    //
    // 手写而不是正则：LRC 里一行可能有多个时间标签（[00:12.3][01:20.5]副歌），
    // 还有 [ti:] [ar:] [by:] 这类元信息，用正则反而要写两遍。

    static func parse(_ raw: String) -> [LyricLine] {
        var out: [LyricLine] = []
        for line in raw.split(separator: "\n", omittingEmptySubsequences: false) {
            var rest = Substring(line).trimmingCharacters(in: .whitespaces)
            var stamps: [TimeInterval] = []

            // 连续吃掉行首的 [..] 标签，遇到非时间标签就停
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = String(rest[rest.index(after: rest.startIndex)..<close])
                if let t = parseStamp(tag) {
                    stamps.append(t)
                    rest = Substring(rest[rest.index(after: close)...]).trimmingCharacters(in: .whitespaces)
                } else {
                    break
                }
            }
            guard !stamps.isEmpty else { continue }

            let text = clean(String(rest))
            // 词:xxx / 曲:xxx / 【版权声明】这类不是歌词，丢掉
            guard !isCredit(text) else { continue }
            for t in stamps {
                out.append(LyricLine(time: t, text: text))
            }
        }
        return normalize(out)
    }

    /// "01:23.45" / "1:23" / "00:12:34" -> 秒
    private static func parseStamp(_ tag: String) -> TimeInterval? {
        let parts = tag.split(separator: ":").map { String($0) }
        guard parts.count == 2 || parts.count == 3 else { return nil }
        var total: TimeInterval = 0
        for p in parts {
            // 最后一段允许带毫秒/百分秒，Double 直接吃得下
            guard let v = Double(p) else { return nil }
            total = total * 60 + v
        }
        return total.isFinite && total >= 0 ? total : nil
    }

    private static func clean(_ s: String) -> String {
        var t = Entities.decode(s)
        t = t.replacingOccurrences(of: "\r", with: "")
        t = t.trimmingCharacters(in: .whitespaces)
        return t
    }

    /// 判断是不是「制作信息」而不是歌词。
    /// 国内平台的 LRC 几乎都会在头部塞 作词/作曲/编曲/【未经许可不得翻唱】这些东西，
    /// 不过滤的话播放页会一本正经地把它们当歌词滚给你看。
    private static let creditKeys = [
        "作词", "作曲", "编曲", "制作人", "制作", "混音", "母带", "录音", "和声",
        "监制", "出品", "发行", "统筹", "企划", "配唱", "吉他", "贝斯", "鼓",
        "键盘", "弦乐", "演唱", "原唱", "词", "曲", "OP", "SP"
    ]

    static func isCredit(_ raw: String) -> Bool {
        let t = raw.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return false }
        if t.hasPrefix("【") && t.hasSuffix("】") { return true }
        if t.hasPrefix("[") && t.hasSuffix("]") { return true }
        if t.contains("未经") && (t.contains("许可") || t.contains("授权")) { return true }
        for k in creditKeys where t.hasPrefix(k + ":") || t.hasPrefix(k + "：") {
            return true
        }
        return false
    }

    /// 排序 + 同一时间戳去重（酷我常回重复行）
    private static func normalize(_ lines: [LyricLine]) -> [LyricLine] {
        let sorted = lines.sorted { $0.time < $1.time }
        var out: [LyricLine] = []
        var lastTime: TimeInterval = -1
        for l in sorted {
            if abs(l.time - lastTime) < 0.01 {
                // 同一时刻有多条时保留有字的
                if let i = out.indices.last, out[i].text.isEmpty, !l.text.isEmpty {
                    out[i] = l
                }
                continue
            }
            out.append(l)
            lastTime = l.time
        }
        return out
    }

    // MARK: 当前行

    /// 二分找「最后一个时间 <= t」的行；还没开始唱返回 -1
    static func index(at time: TimeInterval, in lines: [LyricLine]) -> Int {
        guard !lines.isEmpty else { return -1 }
        var lo = 0, hi = lines.count - 1, ans = -1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if lines[mid].time <= time + 0.15 {
                ans = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return ans
    }

    /// 取当前 + 下一句（下一句用于锁屏「预预告」，空行会往前找一句有字的）
    static func pair(at index: Int, in lines: [LyricLine]) -> (current: String, next: String) {
        guard lines.indices.contains(index) else { return ("", "") }
        var cur = lines[index].text
        if cur.isEmpty, index > 0 { cur = lines[max(0, index - 1)].text }

        var next = ""
        var i = index + 1
        while i < lines.count {
            if !lines[i].text.isEmpty { next = lines[i].text; break }
            i += 1
        }
        return (cur, next)
    }
}
