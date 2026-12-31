import Foundation

// MARK: - 歌词行

struct LyricLine: Identifiable, Hashable, Codable {
    var time: TimeInterval
    var text: String
    /// 逐字时间轴（来自 TTML / YRC 一类）。没有就是普通行歌词
    var chars: [LyricChar]? = nil
    /// 译文（网易云 tlyric）。没有就是 nil，播放页不显示第二行
    var translation: String? = nil
    /// 时间戳天然唯一，直接拿来当 id，省掉 UUID 让 ForEach 稳定复用
    var id: TimeInterval { time }
}

struct LyricChar: Hashable, Codable {
    var text: String
    var start: TimeInterval
    var end: TimeInterval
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
    /// 访问顺序，用来做 LRU（原来只写不清，长时间用内存只增）
    private static var order: [String] = []
    private static let cacheLimit = 40
    private static let lock = NSLock()
    /// 已经尝试过取译文、但没取到的歌，避免每次加载都重复请求
    private static var triedTranslation: Set<String> = []

    static func cached(_ song: Song) -> [LyricLine]? {
        lock.lock(); defer { lock.unlock() }
        guard let hit = cache[song.dedupeKey] else { return nil }
        touch(song.dedupeKey)
        return hit
    }

    private static func touch(_ key: String) {
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > cacheLimit {
            let old = order.removeFirst()
            cache[old] = nil
        }
    }

    private static func remember(_ song: Song, _ lines: [LyricLine]) {
        lock.lock()
        cache[song.dedupeKey] = lines
        touch(song.dedupeKey)
        lock.unlock()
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

    /// 完整取词：行级 → 逐字（有就替换）
    static func fetch(_ song: Song) async -> [LyricLine] {
        if let hit = cached(song), !hit.isEmpty { return hit }
        let lines = await fetchLines(song)
        if let karaoke = await fetchKaraoke(song), karaoke.contains(where: { $0.chars != nil }) {
            remember(song, karaoke)
            return karaoke
        }
        return lines
    }

    /// 行级歌词：本地 .lrc / 聚合站 / 酷我 / 网易，够快够用，用来「秒开」
    static func fetchLines(_ song: Song) async -> [LyricLine] {
        if let hit = cached(song), !hit.isEmpty { return hit }

        // 本地歌：先看同名 .lrc
        if let p = song.lrcPath, !p.isEmpty, let text = readText(p) {
            let lines = parse(text)
            remember(song, lines)
            return lines
        }

        var lines: [LyricLine] = []
        if song.source == "suishiting_gateway" {
            // 网关源歌词优先走自建网关（并发匹配，~1s）；以前先按歌名搜 QQ，慢好几秒才轮到网关
            lines = await viaGateway(song)
        } else if song.id.hasPrefix(JBSou.mark) {
            lines = await viaJBSouPath(song)
        } else if song.source == SourceID.kuwo {
            lines = await viaKuwo(song)
        } else if song.source == SourceID.netease {
            lines = await viaNetease(song)
        } else if song.source == SourceID.qq {
            // QQ 官方歌词接口（~0.4s）：以前 QQ 源要走聚合站兜底，慢好几秒才出词
            lines = await viaQQ(song)
        }

        // 兜底 1：QQ 官方歌词（按「歌名 歌手」搜一次拿 mid，快）
        if lines.isEmpty {
            lines = await viaQQ(song)
        }
        // 兜底 1.5：自建网关歌词（LRCLIB/平台），仅在网关源且前两步没拿到时用；时长差 >3s 视为串词丢弃
        if lines.isEmpty {
            lines = await viaGateway(song)
        }
        // 兜底 2：按「歌名 歌手」问一次聚合站，拿它的 lrc 地址
        if lines.isEmpty {
            lines = await viaJBSouSearch(song)
        }

        // 有些 LRC 第一行就是「歌名-歌手」，也会被当歌词显示
        let wantName = Song.normalize(song.name)
        if wantName.count >= 2, let first = lines.first,
           Song.normalize(first.text).contains(wantName) {
            lines.removeFirst()
        }

        remember(song, lines)
        return lines
    }

    /// 给已有歌词补译文（网易云 tlyric）。只在有译文时返回新数组，
    /// 行时间对不上的（同名不同版）宁可不配也不硬塞。
    static func withTranslation(_ song: Song, _ lines: [LyricLine]) async -> [LyricLine] {
        guard !lines.isEmpty else { return lines }
        let on = await MainActor.run { Library.shared.prefs.showTranslation }
        guard on else { return lines }
        if lines.contains(where: { !($0.translation ?? "").isEmpty }) { return lines }

        let key = "tr:" + song.dedupeKey
        lock.lock()
        let tried = triedTranslation.contains(key)
        lock.unlock()
        if tried { return lines }

        let nid: String?
        if song.source == SourceID.netease {
            nid = song.id
        } else {
            nid = await neteaseID(song)
        }
        guard let nid, !nid.isEmpty else { return lines }

        let u = "https://music.163.com/api/song/lyric?id=\(HTTP.escape(nid))&lv=-1&kv=-1&tv=1"
        guard let root = try? await HTTP.json(u, referer: "https://music.163.com/"),
              let raw = J.value(root, "tlyric.lyric") as? String, !raw.isEmpty else { return lines }
        let tr = parse(raw).filter { !$0.text.isEmpty }
        guard !tr.isEmpty else { return lines }

        lock.lock()
        triedTranslation.insert(key)
        lock.unlock()

        var out = lines
        for i in out.indices {
            let t = out[i].time
            var best: (Double, String)?
            for x in tr {
                let d = abs(x.time - t)
                if best == nil || d < best!.0 { best = (d, x.text) }
            }
            if let b = best, b.0 <= 1.2, b.1 != out[i].text {
                out[i].translation = b.1
            }
        }
        return out
    }

    /// 逐字歌词。顺序就是「谁的时间轴跟音源同源」：
    /// 1. QQ 音乐 yrc —— 每个字带毫秒起止，跟酷我/QQ/网易那批母带是同一版，
    ///    网页版就是靠它准的（`[2250,2250]词(2250,450)：…`）。
    /// 2. 网易 yrc —— 同一套格式，换个方向。
    /// 3. AMLL TTML 兜底 —— 词库是 Apple Music 那一版，前奏常差一两秒，只当最后手段。
    static func fetchKaraoke(_ song: Song) async -> [LyricLine]? {
        guard song.source != "local" else { return nil }

        if let disk = loadKaraokeFromDisk(song), !disk.isEmpty { return disk }

        // 音源是哪家，就先问哪家的逐字词——同一版母带，时间轴天然对齐。
        // 剩下那家再兜一次，最后才用 AMLL。
        var got: [LyricLine]?
        func usable(_ lines: [LyricLine]?) -> Bool {
            lines?.contains(where: { $0.chars != nil }) == true
        }

        if song.source == SourceID.netease {
            got = await viaNeteaseYRC(song)
            if !usable(got) { got = await viaQQYRC(song) }
        } else {
            got = await viaQQYRC(song)
            if !usable(got) { got = await viaNeteaseYRC(song) }
        }
        if !usable(got), let lines = await viaAMLL(song), !lines.isEmpty {
            got = lines
        }

        guard let lines = got, !lines.isEmpty else { return nil }
        let cleaned = trimTitleLine(lines, song)
        saveKaraokeToDisk(song, cleaned)
        return cleaned
    }

    /// yrc 第一行常常是「晴天 - 周杰伦」这种标题行，别让它混进歌词
    private static func trimTitleLine(_ lines: [LyricLine], _ song: Song) -> [LyricLine] {
        guard let first = lines.first, first.time <= 1.2 else { return lines }
        let name = Song.normalize(song.name)
        guard name.count >= 2 else { return lines }
        if Song.normalize(first.text).contains(name) {
            return Array(lines.dropFirst())
        }
        return lines
    }

    // MARK: 逐字磁盘缓存（第三方 API 不能当命根子）
    //
    // 文件名后缀从 .ttml.json 换成 .yrc.json：老缓存里全是 AMLL 的时间轴，
    // 留着它就会一直读到那版偏移的词，换源等于白换。

    private static func karaokeURL(_ song: Song) -> URL {
        let raw = song.dedupeKey
        let safe = raw.map { $0.isLetter || $0.isNumber ? String($0) : "_" }.joined()
        let dir = Store.dir.appendingPathComponent("Lyrics", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir.appendingPathComponent("\(safe).yrc.json")
    }

    private static func saveKaraokeToDisk(_ song: Song, _ lines: [LyricLine]) {
        guard let data = try? JSONEncoder().encode(lines) else { return }
        try? data.write(to: karaokeURL(song))
    }

    private static func loadKaraokeFromDisk(_ song: Song) -> [LyricLine]? {
        let url = karaokeURL(song)
        guard let data = try? Data(contentsOf: url),
              let lines = try? JSONDecoder().decode([LyricLine].self, from: data),
              lines.contains(where: { $0.chars != nil }) else { return nil }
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

    /// 自建网关歌词兜底（声明式 lyrics 块）：只在网关源生效，带时长校验避免翻唱/Live 串词。
    private static func viaGateway(_ song: Song) async -> [LyricLine] {
        guard song.source == "suishiting_gateway" else { return [] }
        let spec = await MainActor.run { RemoteSources.shared.source(song.source)?.lyrics }
        guard let spec, !spec.url.isEmpty else { return [] }
        guard let r = await RemoteRunner.lyrics(song, spec: spec), !r.lrc.isEmpty else { return [] }
        if r.duration > 0, song.duration > 0, abs(r.duration - song.duration) > 3 { return [] }
        return parse(r.lrc)
    }

    /// QQ 官方行级歌词：QQ 源直接用 mid（song.id），别的源按歌名搜一次拿 mid。
    /// 实测 ~0.4s 返回，是 QQ 源「歌先响、歌词晚几秒」的根因修复。
    private static func viaQQ(_ song: Song) async -> [LyricLine] {
        guard let mid = await qqMID(song), !mid.isEmpty else { return [] }
        let u = "https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?songmid=\(HTTP.escape(mid))&format=json&nobase64=1&g_tk=5381"
        guard let root = try? await HTTP.json(u, referer: "https://y.qq.com/", timeout: 6) else { return [] }
        guard let raw = J.value(root, "lyric") as? String, !raw.isEmpty else { return [] }
        return parse(Entities.decode(raw))
    }

    // MARK: 逐字歌词（QQ / 网易 yrc）
    //
    // 网页版对得准的原因就是这一条：歌词不是「按歌名去词库猜一首同名歌」，
    // 而是拿到跟音源同一版母带的 yrc，每个字带自己的绝对毫秒时间。
    // 格式（QQ）：
    //   [2250,2250]词(2250,450)：(2700,450)周(3150,450)杰(3600,450)伦(4050,450)
    // 格式（网易）：
    //   [2250,2250](2250,450)词(2700,450)：(3150,450)周…
    // 前者「字在前、时间组在后」，后者「时间组在前」，解析器两种都吃。

    private static let vkeysBase = "https://api.vkeys.cn/v2/music"

    /// vkeys 挂了以后别让逐字歌词每一首都在它身上干等 15 秒：
    /// 一旦超时/网络失败，10 分钟内直接跳过；行级歌词先秒出，AMLL 逐字回来再替换。
    private static var vkeysDeadUntil: Date = .distantPast
    private static func vkeysOK() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return Date() >= vkeysDeadUntil
    }
    private static func vkeysFailed(_ err: Error) {
        let t = String(describing: err)
        if t.contains("timeout") || t.contains("Timeout") || t.contains("-1001") || t.contains("Timed") || t.contains("empty") {
            lock.lock(); vkeysDeadUntil = Date().addingTimeInterval(600); lock.unlock()
        }
    }

    private static func viaQQYRC(_ song: Song) async -> [LyricLine]? {
        guard vkeysOK() else { return nil }
        guard let mid = await qqMID(song), !mid.isEmpty else { return nil }
        let u = "\(vkeysBase)/tencent/lyric?mid=\(HTTP.escape(mid))"
        let root: Any
        do { root = try await HTTP.json(u, timeout: 3) } catch { vkeysFailed(error); return nil }
        guard let data = J.dict(J.value(root, "data")),
              let yrc = data["yrc"] as? String, !yrc.isEmpty else { return nil }
        let lines = parseYRC(yrc)
        return lines.count >= 3 ? lines : nil
    }

    private static func viaNeteaseYRC(_ song: Song) async -> [LyricLine]? {
        guard vkeysOK() else { return nil }
        guard let nid = await neteaseID(song), !nid.isEmpty else { return nil }
        let u = "\(vkeysBase)/netease/lyric?id=\(HTTP.escape(nid))"
        let root: Any
        do { root = try await HTTP.json(u, timeout: 3) } catch { vkeysFailed(error); return nil }
        guard let data = J.dict(J.value(root, "data")),
              let yrc = data["yrc"] as? String, !yrc.isEmpty else { return nil }
        let lines = parseYRC(yrc)
        return lines.count >= 3 ? lines : nil
    }

    /// QQ mid：本来就是 QQ 源就直接用 id，否则按「歌名 歌手」搜一次
    private static func qqMID(_ song: Song) async -> String? {
        if song.source == SourceID.qq, !song.id.hasPrefix(JBSou.mark), song.id.count >= 10 {
            return song.id
        }
        let kw = song.artist.isEmpty ? song.name : "\(song.name) \(song.artist)"
        guard let hits = try? await QQClient.search(kw), !hits.isEmpty else { return nil }
        return pick(hits, for: song)?.id
    }

    /// 网易 id：同上
    private static func neteaseID(_ song: Song) async -> String? {
        if song.source == SourceID.netease, !song.id.hasPrefix(JBSou.mark) { return song.id }
        guard vkeysOK() else { return nil }
        let u = "\(vkeysBase)/netease?word=\(HTTP.escape(song.name))&num=20"
        guard let root = try? await HTTP.json(u, timeout: 3),
              let list = J.arr(J.value(root, "data")) else { return nil }

        let wantName = Song.normalize(song.name)
        let wantArtist = Song.normalize(firstSinger(song.artist))

        var best: (id: String, score: Int)?
        for item in list {
            guard let d = J.dict(item) else { continue }
            let id = J.string(d["id"])
            let name = Song.normalize(Entities.decode(J.string(d["song"])))
            guard !id.isEmpty, !name.isEmpty else { continue }
            if isJunkTitle(name) { continue }

            var score = 0
            if name == wantName { score += 100 }
            else if name.hasPrefix(wantName), !wantName.isEmpty { score += 65 }
            else { continue }

            let artist = Song.normalize(Entities.decode(J.string(d["singer"])))
            if wantArtist.isEmpty || artist.contains(wantArtist) || wantArtist.contains(artist) {
                score += 25
            } else {
                score -= 60        // 同名不同人 = 十有八九翻唱，不要
            }
            if score > (best?.score ?? Int.min) { best = (id, score) }
        }
        guard let b = best, b.score >= 65 else { return nil }
        return b.id
    }

    /// 从一批搜索结果里挑「真同一首」：歌名要等、歌手要沾、时长要接近
    private static func pick(_ hits: [Song], for song: Song) -> Song? {
        let wantName = Song.normalize(song.name)
        let wantArtist = Song.normalize(firstSinger(song.artist))
        var best: (Song, Int)?

        for h in hits {
            let name = Song.normalize(h.name)
            guard !name.isEmpty, !isJunkTitle(name) else { continue }
            var score = 0
            if name == wantName { score += 100 }
            else if name.hasPrefix(wantName), !wantName.isEmpty { score += 65 }
            else { continue }

            let artist = Song.normalize(firstSinger(h.artist))
            if wantArtist.isEmpty || artist.contains(wantArtist) || wantArtist.contains(artist) {
                score += 25
            } else {
                score -= 60
            }
            // 时长差太多说明是另一个版本（现场/片段），逐字会整套错位
            if song.duration > 5, h.duration > 5 {
                if abs(h.duration - song.duration) <= 4 { score += 15 }
                else if abs(h.duration - song.duration) > 12 { score -= 45 }
            }
            if score > (best?.1 ?? Int.min) { best = (h, score) }
        }
        guard let b = best, b.1 >= 65 else { return nil }
        return b.0
    }

    private static func firstSinger(_ raw: String) -> String {
        raw.split(whereSeparator: { $0 == "/" || $0 == "&" || $0 == "、" || $0 == "," || $0 == "，" })
            .first.map(String.init) ?? raw
    }

    // MARK: yrc 解析

    /// `[行起ms,行时长ms]` 开头，后面是「文本(起ms,时ms)」的重复。
    /// 一个字的时间是绝对值；某些行（伴奏、间奏）没有字，只有行时间，照样保留。
    static func parseYRC(_ raw: String) -> [LyricLine] {
        let timeGroup = #"\((\d+),(\d+)(?:,\d+)?\)"#
        guard let re = try? NSRegularExpression(pattern: timeGroup) else { return [] }

        var out: [LyricLine] = []
        for rawLine in raw.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            guard line.hasPrefix("[") else { continue }

            // 头部 [ti:] [ar:] [offset:] 一律跳过
            guard let close = line.firstIndex(of: "]") else { continue }
            let head = String(line[line.index(after: line.startIndex)..<close])
            let hp = head.split(separator: ",")
            guard hp.count == 2,
                  let lsMs = Double(hp[0]), let ldMs = Double(hp[1]),
                  lsMs.isFinite, ldMs.isFinite else { continue }

            let lineStart = lsMs / 1000
            let lineDur = ldMs / 1000
            let body = String(line[line.index(after: close)...])
            let bns = body as NSString
            let matches = re.matches(in: body, range: NSRange(location: 0, length: bns.length))
            guard !matches.isEmpty else { continue }

            func ms(_ m: NSTextCheckingResult, _ idx: Int) -> Double {
                Double(bns.substring(with: m.range(at: idx))) ?? 0
            }

            var chars: [LyricChar] = []
            // 第一个时间组就在开头 → 网易写法（时间在前、字在后）
            let timeFirst = matches[0].range.location == 0

            if timeFirst {
                for (i, m) in matches.enumerated() {
                    let textStart = m.range.location + m.range.length
                    let textEnd = i + 1 < matches.count ? matches[i + 1].range.location : bns.length
                    guard textEnd >= textStart else { continue }
                    let text = bns.substring(with: NSRange(location: textStart, length: textEnd - textStart))
                    guard !text.isEmpty else { continue }
                    let s = ms(m, 1) / 1000
                    let d = ms(m, 2) / 1000
                    chars.append(LyricChar(text: text, start: s, end: s + max(0, d)))
                }
            } else {
                var prev = 0
                for m in matches {
                    let text = prev < m.range.location
                        ? bns.substring(with: NSRange(location: prev, length: m.range.location - prev))
                        : ""
                    prev = m.range.location + m.range.length
                    guard !text.isEmpty else { continue }
                    let s = ms(m, 1) / 1000
                    let d = ms(m, 2) / 1000
                    chars.append(LyricChar(text: text, start: s, end: s + max(0, d)))
                }
                // 结尾还有没跟上时间组的字，按行末补齐，别丢
                if prev < bns.length {
                    let tail = bns.substring(from: prev)
                    if !tail.isEmpty {
                        let s = lineStart + max(0.2, lineDur - 0.2)
                        chars.append(LyricChar(text: tail, start: s, end: s + 0.2))
                    }
                }
            }

            guard !chars.isEmpty else { continue }

            // 英文/数字按「词」并起来：yrc 给的是逐字母时间，
            // 逐字母涂色在英文句子上像跳蚤，而且会把单词拦腰换行
            var merged: [LyricChar] = []
            for c in chars {
                if let last = merged.last,
                   isLatin(last.text.last), isLatin(c.text.first),
                   abs(c.start - last.end) < 0.06 {
                    merged[merged.count - 1].text += c.text
                    merged[merged.count - 1].end = c.end
                } else {
                    merged.append(c)
                }
            }
            chars = merged

            // 时长为 0 的字会退化成瞬时点亮，用「下一个字的起点」或 0.25s 兜一下
            for i in chars.indices {
                if chars[i].end - chars[i].start < 0.05 {
                    let next = i + 1 < chars.count ? chars[i + 1].start : chars[i].start + 0.25
                    chars[i].end = max(next, chars[i].start + 0.12)
                }
            }

            let text = chars.map { $0.text }.joined()
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty, !isJunkLyr(text) else { continue }

            out.append(LyricLine(time: max(0, lineStart), text: text, chars: chars))
        }

        guard out.count >= 3 else { return [] }
        return out.sorted { $0.time < $1.time }
    }

    /// 拉丁字母/数字（含撇号）：这些字符按词合并，中文按字保留
    private static func isLatin(_ ch: Character?) -> Bool {
        guard let ch else { return false }
        return ch.isASCII && (ch.isLetter || ch.isNumber || ch == "'" || ch == "’")
    }

    /// 「作词：」「编曲：」「录音工程：」这一批制作人员名单，yrc 里也算正经行，
    /// 但没人想在播放页看滚动字幕。
    ///
    /// 判断的是**冒号左边那一小段**：只看开头几个字里有没有出现这些词。
    /// 不能写成「前缀完全等于关键词」，否则「录音助理」「混音工程」这种
    /// 带后缀的全漏，一首歌前 30 秒全是字幕组名单。
    static func isJunkLyr(_ raw: String) -> Bool {
        let t = raw.trimmingCharacters(in: .whitespaces)
        guard t.count <= 60 else { return false }
        guard let colon = t.firstIndex(where: { $0 == "：" || $0 == ":" }) else { return false }

        let head = t[..<colon].trimmingCharacters(in: .whitespaces)
        guard !head.isEmpty, head.count <= 8 else { return false }

        let keys = ["作词", "作曲", "词曲", "编曲", "制作", "出品", "监制", "统筹", "策划",
                    "企划", "发行", "录音", "混音", "母带", "吉他", "贝斯", "鼓手", "钢琴",
                    "弦乐", "和声", "合声", "和音", "配唱", "演唱", "原唱", "翻唱", "改编",
                    "导演", "文案", "封面", "版权", "未经许可", "人声", "后期", "混音师",
                    "录音师", "词", "曲", "鼓"]
        for k in keys where head.contains(k) { return true }
        return false
    }

    private static func isJunkTitle(_ name: String) -> Bool {
        var t = name
        for w in ["伴奏", "纯音乐", "karaoke", "instrumental", "remix", "dj"] {
            t = t.replacingOccurrences(of: w, with: "", options: .caseInsensitive)
        }
        return t.trimmingCharacters(in: .whitespaces).isEmpty
    }



    // MARK: 逐字歌词兜底（AMLL TTML 词库）
    //
    // 社区词库，覆盖比大厂接口全，但时间轴跟的是 Apple Music 那一版母带，
    // 换到酷我/QQ 直链上整首常差一两秒。yrc 拿不到时的最后手段。

    private static let amllBase = "https://api.amll.dev/v1"

    private static func viaAMLL(_ song: Song) async -> [LyricLine]? {
        guard !song.name.isEmpty else { return nil }

        var q = "musicName=\(HTTP.escape(song.name))"
        if !song.artist.isEmpty { q += "&artistName=\(HTTP.escape(song.artist))" }

        guard let root = try? await HTTP.json("\(amllBase)/lyrics/search?\(q)&pageSize=5"),
              let items = J.arr(J.value(root, "data.items")), !items.isEmpty
        else { return nil }

        let wantName = Song.normalize(song.name)
        let wantArtist = Song.normalize(song.artist)

        var bestID = ""
        var bestScore = 0
        for it in items {
            guard let d = J.dict(it) else { continue }
            let id = J.string(d["id"])
            guard !id.isEmpty else { continue }

            let names = (J.arr(d["musicNames"]) ?? []).map { Song.normalize(J.string($0)) }
            let artists = (J.arr(d["artistNames"]) ?? []).map { Song.normalize(J.string($0)) }

            var score = 0
            if names.contains(wantName) {
                score += 4
            } else if names.contains(where: { !$0.isEmpty && ($0.contains(wantName) || wantName.contains($0)) }) {
                score += 1
            } else {
                continue
            }
            if !wantArtist.isEmpty,
               artists.contains(where: { !$0.isEmpty && ($0.contains(wantArtist) || wantArtist.contains($0)) }) {
                score += 3
            }
            if score > bestScore { bestScore = score; bestID = id }
        }
        guard !bestID.isEmpty, bestScore >= 2 else { return nil }

        guard let detail = try? await HTTP.json("\(amllBase)/lyrics/get?id=\(bestID)"),
              let xml = J.value(detail, "data.lyrics") as? String, !xml.isEmpty
        else { return nil }

        let lines = TTML.parse(xml)
        return lines.isEmpty ? nil : lines
    }

    // MARK: LRC 解析
    //
    // 手写而不是正则：LRC 里一行可能有多个时间标签（[00:12.3][01:20.5]副歌），
    // 还有 [ti:] [ar:] [by:] 这类元信息，用正则反而要写两遍。

    static func parse(_ raw: String) -> [LyricLine] {
        var out: [LyricLine] = []

        // [offset:±毫秒] 是整体平移量，以前完全没处理，导致部分歌整首偏早/偏晚
        var shift: TimeInterval = 0
        if let r = raw.range(of: #"\[offset:\s*([+-]?\d+)\s*\]"#, options: .regularExpression) {
            let tag = String(raw[r])
            let digits = tag.filter { $0.isNumber || $0 == "-" || $0 == "+" }
            shift = (Double(digits) ?? 0) / 1000.0
        }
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
                out.append(LyricLine(time: max(0, t + shift), text: text))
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

// MARK: - TTML 解析
//
// 只取两样东西：段落 `<p begin end>` 和字级 `<span begin end>字</span>`。
// 别的标注（agent / itunes:key / 翻译）先不管，把逐字时间拿准就够了。

enum TTML {
    static func parse(_ xml: String) -> [LyricLine] {
        guard let pRe = try? NSRegularExpression(
            pattern: #"<p\b([^>]*)>(.*?)</p>"#,
            options: [.dotMatchesLineSeparators]
        ) else { return [] }

        let ns = xml as NSString
        let pMatches = pRe.matches(in: xml, range: NSRange(location: 0, length: ns.length))

        var out: [LyricLine] = []
        for pm in pMatches {
            let attrs = ns.substring(with: pm.range(at: 1))
            let body = ns.substring(with: pm.range(at: 2))
            guard let start = attrTime(attrs, "begin") else { continue }

            var chars: [LyricChar] = []
            if let sRe = try? NSRegularExpression(
                pattern: #"<span\b([^>]*)>(.*?)</span>"#,
                options: [.dotMatchesLineSeparators]
            ) {
                let bns = body as NSString
                for sm in sRe.matches(in: body, range: NSRange(location: 0, length: bns.length)) {
                    let sa = bns.substring(with: sm.range(at: 1))
                    let st = plain(bns.substring(with: sm.range(at: 2)))
                    guard !st.isEmpty, let sb = attrTime(sa, "begin") else { continue }
                    let se = attrTime(sa, "end") ?? (sb + 0.3)
                    chars.append(LyricChar(text: st, start: sb, end: se))
                }
            }

            let text = chars.isEmpty ? plain(body) : chars.map { $0.text }.joined()
            guard !text.isEmpty || !chars.isEmpty else { continue }
            out.append(LyricLine(time: start, text: text, chars: chars.isEmpty ? nil : chars))
        }
        return out.sorted { $0.time < $1.time }
    }

    /// 从属性串里取 begin="00:29.231"
    private static func attrTime(_ attrs: String, _ key: String) -> TimeInterval? {
        guard let re = try? NSRegularExpression(pattern: key + #"\s*=\s*"([^"]+)""#) else { return nil }
        let ns = attrs as NSString
        guard let m = re.firstMatch(in: attrs, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return seconds(ns.substring(with: m.range(at: 1)))
    }

    /// "00:29.231" / "1:02:03.456" / "29.231" -> 秒
    private static func seconds(_ raw: String) -> TimeInterval? {
        let parts = raw.trimmingCharacters(in: .whitespaces).split(separator: ":")
        guard !parts.isEmpty else { return nil }
        var total: TimeInterval = 0
        for p in parts {
            guard let v = Double(p.replacingOccurrences(of: ",", with: ".")) else { return nil }
            total = total * 60 + v
        }
        return total.isFinite && total >= 0 ? total : nil
    }

    /// 去掉标签、还原实体、压掉多余空白
    private static func plain(_ s: String) -> String {
        var t = s
        if let re = try? NSRegularExpression(pattern: #"<[^>]+>"#) {
            t = re.stringByReplacingMatches(in: t, range: NSRange(location: 0, length: (t as NSString).length), withTemplate: " ")
        }
        return Entities.decode(t)
            .replacingOccurrences(of: "\u{200B}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
