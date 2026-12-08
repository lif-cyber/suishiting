import Foundation
import UIKit

// MARK: - 网络
enum Net {
    static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: cfg)
    }()

    static func request(_ url: String, referer: String? = nil, timeout: TimeInterval = 15) -> URLRequest? {
        guard let u = URL(string: url) else { return nil }
        var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        r.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        if let referer { r.setValue(referer, forHTTPHeaderField: "Referer") }
        return r
    }

    private static func run(_ r: URLRequest) async throws -> (Data, URLResponse) {
        let t0 = Date()
        do {
            let out = try await session.data(for: r)
            NetLog.record(r.url?.absoluteString ?? "", status: (out.1 as? HTTPURLResponse)?.statusCode ?? 0,
                          ms: Int(Date().timeIntervalSince(t0) * 1000))
            return out
        } catch {
            NetLog.record(r.url?.absoluteString ?? "", status: 0,
                          ms: Int(Date().timeIntervalSince(t0) * 1000), err: error.localizedDescription)
            throw error
        }
    }

    static func text(_ url: String, referer: String? = nil, timeout: TimeInterval = 15) async -> String {
        guard let r = request(url, referer: referer, timeout: timeout) else { return "" }
        guard let (d, _) = try? await run(r) else { return "" }
        return String(data: d, encoding: .utf8) ?? ""
    }

    static func object(_ url: String, referer: String? = nil, timeout: TimeInterval = 15) async -> [String: Any]? {
        guard let r = request(url, referer: referer, timeout: timeout) else { return nil }
        guard let (d, _) = try? await run(r) else { return nil }
        return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
    }

    static func data(_ url: URL) async throws -> Data {
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        r.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        let (d, _) = try await run(r)
        return d
    }

    static func head(_ url: String) async -> (code: Int, bytes: Int64) {
        guard let r = request(url, timeout: 10) else { return (0, 0) }
        var req = r
        req.httpMethod = "HEAD"
        do {
            let (_, resp) = try await run(req)
            guard let http = resp as? HTTPURLResponse else { return (0, 0) }
            return (http.statusCode, http.expectedContentLength)
        } catch { return (0, 0) }
    }

    static func download(_ url: URL, to path: String) async throws {
        let (tmp, _) = try await session.download(from: url)
        let fm = FileManager.default
        if fm.fileExists(atPath: path) { try? fm.removeItem(atPath: path) }
        try fm.moveItem(at: tmp, to: URL(fileURLWithPath: path))
    }
}

// MARK: - 音源驱动（Primuse 那套：源是可注册的数据，不是 if-else 分支）
enum Source: String, CaseIterable, Codable {
    case qq, ne, kw, kg

    var name: String {
        switch self {
        case .qq: return "QQ 音乐"
        case .ne: return "网易云"
        case .kw: return "酷我"
        case .kg: return "酷狗"
        }
    }

    var supportsSearch: Bool { true }

    /// 搜索
    func search(_ keyword: String, limit: Int = 20) async -> [Song] {
        let e = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
        switch self {
        case .qq, .ne:
            let host = self == .qq ? "tencent" : "netease"
            let j = await Net.object("https://api.vkeys.cn/v2/music/\(host)?word=\(e)&num=\(limit)")
            guard let arr = j?["data"] as? [[String: Any]] else { return [] }
            return arr.compactMap { it in
                let sid = String(describing: it[self == .qq ? "mid" : "id"] ?? "")
                guard !sid.isEmpty, sid != "Optional(0)", let name = it["song"] as? String, !name.isEmpty else { return nil }
                return Song(sid: sid, src: self.rawValue, name: clean(name),
                            artist: clean(it["singer"] as? String ?? ""),
                            album: clean(it["album"] as? String ?? ""),
                            cover: clean(it["cover"] as? String ?? ""))
            }
        case .kw:
            let t = await Net.text("https://search.kuwo.cn/r.s?all=\(e)&ft=music&itemset=web_2013&client=kt&pn=0&rn=\(limit)&rformat=json&encoding=utf8",
                                   referer: "http://www.kuwo.cn/")
            guard let re = try? NSRegularExpression(pattern: "'MUSICRID':'MUSIC_([0-9]+)'") else { return [] }
            let ns = t as NSString
            return re.matches(in: t, range: NSRange(location: 0, length: ns.length)).compactMap { m in
                let loc = m.range.location
                let blob = ns.substring(with: NSRange(location: loc, length: min(1500, ns.length - loc)))
                let name = Self.field("SONGNAME", blob).isEmpty ? Self.field("NAME", blob) : Self.field("SONGNAME", blob)
                guard !name.isEmpty else { return nil }
                let pic = Self.field("web_albumpic_short", blob)
                return Song(sid: "MUSIC_" + ns.substring(with: m.range(at: 1)), src: "kw", name: name,
                            artist: Self.field("ARTIST", blob), album: Self.field("ALBUM", blob),
                            cover: pic.isEmpty ? "" : "https://img1.kuwo.cn/star/albumcover/\(pic)",
                            duration: Double(Self.field("DURATION", blob)) ?? 0)
            }
        case .kg:
            guard let j = await Net.object("https://msearchcdn.kugou.com/api/v3/search/song?keyword=\(e)&page=1&pagesize=\(limit)&showtype=1&format=json",
                                           referer: "https://m.kugou.com/") else { return [] }
            let info = ((j["data"] as? [String: Any])?["info"] as? [[String: Any]]) ?? []
            return info.compactMap { it -> Song? in
                guard let hash = it["hash"] as? String, hash.count > 8 else { return nil }
                let name = clean((it["songname"] as? String) ?? "")
                guard !name.isEmpty else { return nil }
                return Song(sid: hash, src: "kg", name: name,
                            artist: clean((it["singername"] as? String) ?? ""),
                            album: clean((it["album_name"] as? String) ?? ""),
                            cover: "",
                            duration: (it["duration"] as? NSNumber)?.doubleValue ?? 0)
            }
        }
    }

    /// QQ 榜单备用通道：musicu 的 GetDetail，设备上 c.y.qq.com 常被拦，这条更稳
    static func qqToplist(_ cid: String, offset: Int = 0, num: Int = 100) async -> [Song]? {
        guard let u = URL(string: "https://u.y.qq.com/cgi-bin/musicu.fcg") else { return nil }
        var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        r.httpMethod = "POST"
        r.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        let body: [String: Any] = [
            "comm": ["ct": 24, "cv": 0],
            "req_1": ["module": "musicToplist.ToplistInfoServer",
                      "method": "GetDetail",
                      "param": ["topId": Int(cid) ?? 26, "offset": offset, "num": num, "period": "", "ct": 24]]
        ]
        guard let d = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        r.httpBody = d
        guard let (data, _) = try? await URLSession.shared.data(for: r),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let req = root["req_1"] as? [String: Any],
              let dataObj = req["data"] as? [String: Any],
              let inner = dataObj["data"] as? [String: Any],
              let list = inner["song"] as? [[String: Any]] else { return nil }
        return list.compactMap { it -> Song? in
            let name = clean((it["title"] as? String) ?? "")
            guard !name.isEmpty else { return nil }
            let sid = String(describing: it["songId"] ?? "")
            guard !sid.isEmpty, sid != "Optional(0)" else { return nil }
            return Song(sid: sid, src: "qq", name: name,
                        artist: clean((it["singerName"] as? String) ?? ""),
                        album: "",
                        cover: clean((it["cover"] as? String) ?? ""))
        }
    }

    /// 榜单翻页（下一段）
    func chartMore(_ cid: String, offset: Int) async -> [Song] {
        switch self {
        case .qq:
            if let part = await Self.qqToplist(cid, offset: offset, num: 50), !part.isEmpty { return part }
            return Array(cachedChart(cid).dropFirst(offset).prefix(50))
        case .ne:
            return Array(cachedChart(cid).dropFirst(offset).prefix(50))
        case .kw:
            let j = await Net.object("https://kbangserver.kuwo.cn/ksong.s?from=pc&fmt=json&pn=\(offset)&rn=50&type=bang&data=content&id=\(cid)", timeout: 20)
            guard let list = j?["musiclist"] as? [[String: Any]] else { return [] }
            let rows = list.compactMap { it -> Song? in
                guard let name = it["name"] as? String else { return nil }
                let sid = String(describing: it["id"] ?? "")
                return Song(sid: "MUSIC_" + sid, src: "kw", name: clean(name),
                            artist: clean(it["artist"] as? String ?? ""),
                            album: clean(it["album"] as? String ?? ""))
            }
            return await Self.fillCovers(rows)
        case .kg:
            let page = offset / 30 + 1
            guard let j = await Net.object("https://mobilecdn.kugou.com/api/v3/rank/song?rankid=\(cid.isEmpty ? "8888" : cid)&page=\(page)&pagesize=30&format=json") else { return [] }
            let info = ((j["data"] as? [String: Any])?["info"] as? [[String: Any]]) ?? []
            return info.compactMap { it -> Song? in
                let hash = (it["hash"] as? String) ?? ""
                let name = clean((it["songname"] as? String) ?? "")
                guard !name.isEmpty else { return nil }
                return Song(sid: hash, src: "kg", name: name,
                            artist: clean((it["singername"] as? String) ?? ""),
                            album: "", cover: "", duration: 0)
            }
        }
    }

    // MARK: 榜单落盘缓存
    private static func chartFile(_ key: String) -> URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("charts", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(key + ".json")
    }

    func cachedChart(_ cid: String) -> [Song] {
        guard let d = try? Data(contentsOf: Self.chartFile(rawValue + "_" + cid)),
              let arr = try? JSONDecoder().decode([Song].self, from: d) else { return [] }
        return arr
    }

    func cacheChart(_ cid: String, _ songs: [Song]) {
        guard !songs.isEmpty, let d = try? JSONEncoder().encode(songs) else { return }
        try? d.write(to: Self.chartFile(rawValue + "_" + cid))
    }

    static func field(_ key: String, _ blob: String) -> String {
        guard let re = try? NSRegularExpression(pattern: "'\(key)':'([^']*)'") else { return "" }
        let ns = blob as NSString
        guard let m = re.firstMatch(in: blob, range: NSRange(location: 0, length: ns.length)) else { return "" }
        return clean(ns.substring(with: m.range(at: 1)))
    }

    /// 酷我/酷狗没有封面：按歌名+歌手去网易补
    static func fillCovers(_ songs: [Song], limit: Int = 10) async -> [Song] {
        let snapshot = songs
        var out = songs
        let targets = Array(out.indices.filter { out[$0].cover.isEmpty }.prefix(limit))
        guard !targets.isEmpty else { return out }
        await withTaskGroup(of: (Int, String).self) { group in
            for i in targets {
                group.addTask {
                    let hits = await Source.ne.search("\(snapshot[i].name) \(snapshot[i].artist)", limit: 3)
                    let cover = hits.first(where: {
                        $0.cover.count > 10 && ($0.name.contains(snapshot[i].name) || snapshot[i].name.contains($0.name))
                    })?.cover ?? ""
                    return (i, cover)
                }
            }
            for await (i, cover) in group where !cover.isEmpty {
                out[i].cover = cover
            }
        }
        return out
    }

    /// 榜单（带落盘缓存）
    func chart(_ cid: String) async -> [Song] {
        var songs = await chartRaw(cid)
        if (self == .kw || self == .kg), songs.first(where: { $0.cover.isEmpty }) != nil {
            songs = await Self.fillCovers(songs)
        }
        if !songs.isEmpty {
            cacheChart(cid, songs)
            Trace.add("榜单 \(rawValue)/\(cid) → \(songs.count) 首")
        } else {
            Trace.add("榜单 \(rawValue)/\(cid) 取到 0 首")
        }
        return songs
    }

    private func chartRaw(_ cid: String) async -> [Song] {
        switch self {
        case .qq:
            if let songs = await Self.qqToplist(cid), !songs.isEmpty { return songs }
            let t = await Net.text("https://c.y.qq.com/v8/fcg-bin/fcg_v8_toplist_cp.fcg?topid=\(cid)&format=json&inCharset=utf8&outCharset=utf-8&platform=yqq&needNewCode=1",
                                   referer: "https://y.qq.com/", timeout: 20)
            guard let d = t.data(using: .utf8),
                  let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let list = j["songlist"] as? [[String: Any]] else { return [] }
            return list.compactMap { it in
                guard let d0 = it["data"] as? [String: Any],
                      let mid = String(describing: d0["mid"] ?? "").nilIfEmpty,
                      let name = d0["songname"] as? String else { return nil }
                let alb = d0["albummid"] as? String ?? ""
                return Song(sid: mid, src: "qq", name: clean(name),
                            artist: clean(d0["singername"] as? String ?? ""),
                            album: clean(d0["albumname"] as? String ?? ""),
                            cover: alb.isEmpty ? "" : "https://y.qq.com/music/photo_new/T002R500x500M000\(alb).jpg",
                            duration: (d0["interval"] as? NSNumber)?.doubleValue ?? 0)
            }
        case .ne:
            let t = await Net.text("https://music.163.com/api/playlist/detail?id=\(cid)", referer: "https://music.163.com/", timeout: 20)
            guard let d = t.data(using: .utf8),
                  let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let res = j["result"] as? [String: Any],
                  let tracks = res["tracks"] as? [[String: Any]] else { return [] }
            return tracks.compactMap { it in
                guard let sid = idString(it["id"]),
                      let name = it["name"] as? String else { return nil }
                var artist = "", album = "", cover = ""
                if let ar = (it["ar"] as? [[String: Any]])?.first { artist = ar["name"] as? String ?? "" }
                if let al = it["al"] as? [String: Any] {
                    album = al["name"] as? String ?? ""
                    cover = al["picUrl"] as? String ?? ""
                }
                return Song(sid: sid, src: "ne", name: clean(name), artist: clean(artist),
                            album: clean(album), cover: clean(cover),
                            duration: ((it["dt"] as? NSNumber)?.doubleValue ?? 0) / 1000)
            }
        case .kw:
            let j = await Net.object("https://kbangserver.kuwo.cn/ksong.s?from=pc&fmt=json&pn=0&rn=50&type=bang&data=content&id=\(cid)", timeout: 20)
            guard let list = j?["musiclist"] as? [[String: Any]] else { return [] }
            return list.compactMap { it in
                guard let name = it["name"] as? String else { return nil }
                let sid = String(describing: it["id"] ?? "")
                return Song(sid: "MUSIC_" + sid, src: "kw", name: clean(name),
                            artist: clean(it["artist"] as? String ?? ""),
                            album: clean(it["album"] as? String ?? ""))
            }
        case .kg:
            let rid = cid.isEmpty ? "8888" : cid
            guard let j = await Net.object("https://mobilecdn.kugou.com/api/v3/rank/song?rankid=\(rid)&page=1&pagesize=30&format=json") else { return [] }
            let info = ((j["data"] as? [String: Any])?["info"] as? [[String: Any]]) ?? []
            return info.compactMap { it -> Song? in
                guard let hash = it["hash"] as? String, hash.count > 8 else { return nil }
                let file = (it["filename"] as? String) ?? ""
                let parts = file.components(separatedBy: " - ")
                let artist = parts.count >= 2 ? clean(parts[0]) : ""
                var title = parts.count >= 2 ? parts[1] : file
                if let dot = title.range(of: ".", options: .backwards) { title = String(title[..<dot.lowerBound]) }
                let name = clean(title)
                guard !name.isEmpty else { return nil }
                return Song(sid: hash, src: "kg", name: name, artist: artist, album: "",
                            cover: "", duration: (it["duration"] as? NSNumber)?.doubleValue ?? 0)
            }
        }
    }
}

func clean(_ s: String) -> String {
    var r = s
    for (a, b) in [("&nbsp;", " "), ("&amp;", "&"), ("&quot;", "\""), ("<em>", ""), ("</em>", ""), ("http://", "https://")] {
        r = r.replacingOccurrences(of: a, with: b)
    }
    return r.trimmingCharacters(in: .whitespacesAndNewlines)
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

func idString(_ v: Any?) -> String? {
    guard let v else { return nil }
    if let n = v as? NSNumber { return String(n.int64Value) }
    if let s = v as? String { return s.nilIfEmpty }
    return nil
}

// MARK: - 统一取链（源注册 + 失败缓存 + 体积换时长校验）
enum SourceError: LocalizedError {
    case empty, fragment, http(Int), notFound
    var errorDescription: String? {
        switch self {
        case .empty: return "取链失败"
        case .fragment: return "返回试听片段"
        case .http(let c): return "HTTP \(c)"
        case .notFound: return "没找到音频"
        }
    }
}

struct Resolved {
    var url: URL
    var quality: String
    var lyric: String?
    var cover: String?
}

enum Sources {
    /// 已确认无效的地址（key: src|sid），本进程内不再重试
    private static var failures: [String: TimeInterval] = [:]
    private static let lock = NSLock()

    static func cachedFailure(_ s: Song) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return failures[s.id] != nil
    }

    private static func markFailure(_ s: Song) {
        lock.lock(); failures[s.id] = Date().timeIntervalSince1970; lock.unlock()
    }

    /// 单源取链
    private static func rawURL(_ song: Song) async -> (String?, String?, String?) {
        switch song.src {
        case "qq":
            let j = await Net.object("https://api.xunhuisi.store/API/QQMusic/Song.php?mid=\(song.sid)&type=json", timeout: 20)
            if let mu = j?["music_url"] as? String, mu.count > 8 {
                return (mu.replacingOccurrences(of: "http://", with: "https://"),
                        j?["lyric"] as? String, j?["cover"] as? String)
            }
            return (nil, nil, nil)
        case "ne":
            return ("https://api.qijieya.cn/meting/?server=netease&type=url&id=\(song.sid)&br=320", nil, nil)
        case "kg":
            if let j = await Net.object("https://m.kugou.com/app/i/getSongInfo.php?cmd=playInfo&hash=\(song.sid)", timeout: 20),
               let mu = j["url"] as? String, mu.count > 8 {
                return (mu, nil, nil)
            }
            return (nil, nil, nil)
        case "kw":
            let t = await Net.text("https://antiserver.kuwo.cn/anti.s?type=convert_url&format=mp3&rid=\(song.sid)&response=url",
                                   referer: "http://www.kuwo.cn/", timeout: 20)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (t.hasPrefix("http") ? t.replacingOccurrences(of: "http://", with: "https://") : nil, nil, nil)
        default:
            return (nil, nil, nil)
        }
    }

    // MARK: 解析结果缓存（同一首歌 20 分钟内不重复取链）
    private static var cache: [String: (res: Resolved, at: Date)] = [:]
    private static let cacheLock = NSLock()

    static func cacheKey(_ song: Song) -> String { song.src + "|" + song.sid }

    static func cached(_ song: Song) -> Resolved? {
        cacheLock.lock(); defer { cacheLock.unlock() }
        guard let hit = cache[cacheKey(song)], Date().timeIntervalSince(hit.at) < 1200 else { return nil }
        return hit.res
    }

    private static func store(_ song: Song, _ res: Resolved) {
        cacheLock.lock(); defer { cacheLock.unlock() }
        if cache.count > 240 { cache.removeAll() }
        cache[cacheKey(song)] = (res, Date())
    }

    /// 预热下一首：播到一半时后台把链取好，点下一首几乎不用等
    static func warm(_ song: Song) {
        guard song.src != "local", cached(song) == nil else { return }
        Task.detached(priority: .utility) {
            _ = try? await resolve(song, force: false)
        }
    }

    /// 主入口
    static func resolve(_ song: Song, force: Bool = false) async throws -> Resolved {
        if !force, let hit = cached(song) { return hit }
        if song.src == "local", let u = URL(string: song.sid) { return Resolved(url: u, quality: "本机") }
        if !force && cachedFailure(song) { throw SourceError.empty }

        // 先让洛雪脚本取链：签名、加密这些脏活交给脚本，脚本失效时再退回原生接口
        var hit: String? = await ScriptEngine.shared.musicURL(source: song.src, song: song)
        var lyric: String?
        var cover: String?
        if hit == nil {
            let raw = await rawURL(song)
            hit = raw.0
            lyric = raw.1
            cover = raw.2
        }

        // 跨源兜底：QQ 用歌名 + 歌手再找一次
        if hit == nil, !song.name.isEmpty, let e = "\(song.name) \(song.artist)".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            if let j = await Net.object("https://api.vkeys.cn/v2/music/tencent?word=\(e)&num=5"),
               let arr = j["data"] as? [[String: Any]] {
                for it in arr {
                    guard let nm = it["song"] as? String else { continue }
                    if !nm.contains(song.name) && !song.name.contains(nm) { continue }
                    guard let mid = String(describing: it["mid"] ?? "").nilIfEmpty else { continue }
                    if let j2 = await Net.object("https://api.xunhuisi.store/API/QQMusic/Song.php?mid=\(mid)&type=json", timeout: 15),
                       let mu = j2["music_url"] as? String, mu.count > 8 {
                        hit = mu.replacingOccurrences(of: "http://", with: "https://")
                        if (lyric ?? "").isEmpty { lyric = j2["lyric"] as? String }
                        break
                    }
                }
            }
        }

        guard let urlString = hit, let url = URL(string: urlString) else {
            markFailure(song); throw SourceError.empty
        }

        // 实测：体积换时长，试听片段判无效
        let (code, bytes) = await Net.head(urlString)
        if code >= 400 { markFailure(song); throw SourceError.http(code) }
        if bytes > 0 && bytes < 110_000 { markFailure(song); throw SourceError.fragment }

        var quality = "流式"
        let lower = urlString.lowercased()
        if lower.contains(".flac") { quality = "FLAC 无损" }
        else if lower.contains(".m4a") { quality = "M4A 320k" }
        else if bytes > 0, song.duration > 5 {
            let kbps = Double(bytes) * 8 / song.duration / 1000
            quality = kbps >= 240 ? "MP3 320k" : (kbps >= 100 ? "MP3 128k" : "码率偏低")
        }
        let res = Resolved(url: url, quality: quality, lyric: lyric, cover: cover)
        store(song, res)
        return res
    }

    // MARK: 体检
    struct Probe {
        var verdict: String
        var host: String
        var bytes: Int64
        var secs: Double
        var code: Int
    }

    static func probe(_ song: Song) async -> Probe {
        guard let r = try? await resolve(song, force: true) else {
            return Probe(verdict: "取链失败", host: "-", bytes: 0, secs: 0, code: 0)
        }
        let (code, bytes) = await Net.head(r.url.absoluteString)
        let secs = bytes > 0 ? Double(bytes) * 8 / 320_000 : 0
        var verdict = "HTTP \(code)"
        if (200..<400).contains(code) && bytes > 0 {
            verdict = secs >= 120 ? "整首可用" : "片段（判无效）"
        } else if (200..<400).contains(code) {
            verdict = "已返回音频（体积未知）"
        }
        return Probe(verdict: verdict, host: r.url.host ?? "-", bytes: bytes, secs: secs, code: code)
    }

    // MARK: 歌词
    /// 歌词原文 + 翻译（网易走 tv 参数，其它源翻译留空）
    static func lyricPair(_ song: Song) async -> (String, String) {
        if song.src == "ne" {
            let t = await Net.text("https://music.163.com/api/song/lyric?id=\(song.sid)&lv=1&kv=1&tv=-1",
                                   referer: "https://music.163.com/", timeout: 15)
            if let d = t.data(using: .utf8),
               let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                let main = ((j["lrc"] as? [String: Any])?["lyric"] as? String) ?? ""
                let tr = ((j["tlyric"] as? [String: Any])?["lyric"] as? String) ?? ""
                if main.count > 10 { return (main, tr) }
            }
        }
        return (await lyric(song), "")
    }

    static func lyric(_ song: Song) async -> String {
        if song.lyric.count > 10 { return song.lyric }
        if song.src == "ne",
           let t = await Net.text("https://music.163.com/api/song/lyric?id=\(song.sid)&lv=1&kv=1&tv=-1", referer: "https://music.163.com/", timeout: 15).data(using: .utf8),
           let j = try? JSONSerialization.jsonObject(with: t) as? [String: Any],
           let lrc = j["lrc"] as? [String: Any], let l = lrc["lyric"] as? String, l.count > 10 { return l }
        // QQ 兜底：先按歌名+歌手找候选，只接受名字对得上的，避免张冠李戴
        guard !song.name.isEmpty,
              let e = "\(song.name) \(song.artist)".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let j = await Net.object("https://api.vkeys.cn/v2/music/tencent?word=\(e)&num=5"),
              let arr = j["data"] as? [[String: Any]] else { return "" }
        let target = norm(song.name)
        for it in arr {
            let nm = norm(String(describing: it["song"] ?? it["name"] ?? ""))
            guard !target.isEmpty, nm.contains(target) || target.contains(nm), !nm.isEmpty else { continue }
            let artist = norm(String(describing: it["singer"] ?? it["artist"] ?? ""))
            if !song.artist.isEmpty, !artist.isEmpty, !artist.contains(norm(song.artist)) { continue }
            guard let mid = String(describing: it["mid"] ?? "").nilIfEmpty,
                  let j2 = await Net.object("https://api.xunhuisi.store/API/QQMusic/Song.php?mid=\(mid)&type=json", timeout: 15),
                  let l = j2["lyric"] as? String, l.count > 10 else { continue }
            return l
        }
        return ""
    }

    /// 归一化：去标点、空格、大小写、常见装饰
    static func norm(_ s: String) -> String {
        let drop = CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines).union(.symbols)
        var t = s.lowercased().unicodeScalars.filter { !drop.contains($0) }.map(String.init).joined()
        for w in ["official", "版", "live", "伴奏", "cover", "remix", "现场"] {
            t = t.replacingOccurrences(of: w, with: "")
        }
        return t
    }

    // MARK: 封面（NSCache，解决列表滚动重复拉图）
    private static let imageCache = NSCache<NSString, UIImage>()

    private static func coverCacheFile(_ url: String) -> URL? {
        var hash: UInt64 = 1469598103934665603
        for ch in url.utf8 { hash = (hash ^ UInt64(ch)) &* 1099511628211 }
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("\(hash).img")
    }

    static func image(_ url: String) async -> UIImage? {
        guard !url.isEmpty else { return nil }
        if let hit = imageCache.object(forKey: url as NSString) { return hit }
        if let f = coverCacheFile(url), let d = try? Data(contentsOf: f), let img = UIImage(data: d) {
            imageCache.setObject(img, forKey: url as NSString)
            return img
        }
        guard let r = Net.request(url, timeout: 12) else { return nil }
        guard let (d, _) = try? await sessionData(r), let img = UIImage(data: d) else { return nil }
        imageCache.setObject(img, forKey: url as NSString)
        if let f = coverCacheFile(url), let small = img.downscaled(max: 900),
           let jpg = small.jpegData(compressionQuality: 0.8) {
            try? jpg.write(to: f)
        }
        return img
    }

    private static func sessionData(_ r: URLRequest) async throws -> (Data, URLResponse) {
        try await URLSession.shared.data(for: r)
    }
}

// MARK: - 榜单目录
struct ChartEntry: Identifiable, Hashable {
    var id: String { plat.rawValue + cid }
    var plat: Source
    var cid: String
    var name: String
    var subtitle: String
}

enum ChartCatalog {
    static let all: [ChartEntry] = [
        // 巅峰榜
        ChartEntry(plat: .qq, cid: "62", name: "飙升榜", subtitle: "巅峰榜 · 热度涨最快"),
        ChartEntry(plat: .qq, cid: "26", name: "热歌榜", subtitle: "巅峰榜 · 站内热度前 300"),
        ChartEntry(plat: .qq, cid: "27", name: "新歌榜", subtitle: "巅峰榜 · 新歌热度前 100"),
        ChartEntry(plat: .qq, cid: "4", name: "流行指数榜", subtitle: "巅峰榜 · 播放涨幅"),
        ChartEntry(plat: .qq, cid: "67", name: "听歌识曲榜", subtitle: "巅峰榜 · 大家搜得最多"),
        // 地区榜
        ChartEntry(plat: .qq, cid: "5", name: "内地榜", subtitle: "地区榜 · 内地热度"),
        ChartEntry(plat: .qq, cid: "59", name: "香港地区榜", subtitle: "地区榜 · 港乐"),
        ChartEntry(plat: .qq, cid: "61", name: "台湾地区榜", subtitle: "地区榜 · 台乐"),
        ChartEntry(plat: .qq, cid: "3", name: "欧美榜", subtitle: "地区榜 · 欧美流行"),
        ChartEntry(plat: .qq, cid: "16", name: "韩国榜", subtitle: "地区榜 · K-Pop"),
        ChartEntry(plat: .qq, cid: "17", name: "日本榜", subtitle: "地区榜 · 日系"),
        ChartEntry(plat: .qq, cid: "126", name: "JOOX 本地热播榜", subtitle: "地区榜 · 东南亚"),
        ChartEntry(plat: .qq, cid: "130", name: "香港 TVB 劲歌金榜", subtitle: "地区榜 · 港乐周榜"),
        ChartEntry(plat: .qq, cid: "127", name: "台湾 KKBOX 榜", subtitle: "地区榜 · 华语新歌周榜"),
        // 特色榜
        ChartEntry(plat: .qq, cid: "58", name: "说唱榜", subtitle: "特色榜 · 中文说唱"),
        ChartEntry(plat: .qq, cid: "57", name: "电音榜", subtitle: "特色榜 · 电子音乐"),
        ChartEntry(plat: .qq, cid: "73", name: "游戏音乐榜", subtitle: "特色榜 · 游戏原声"),
        ChartEntry(plat: .qq, cid: "72", name: "动漫音乐榜", subtitle: "特色榜 · 动漫 ACG"),
        ChartEntry(plat: .qq, cid: "29", name: "影视金曲榜", subtitle: "特色榜 · 剧集与电影"),
        ChartEntry(plat: .qq, cid: "64", name: "综艺新歌榜", subtitle: "特色榜 · 综艺现场"),
        ChartEntry(plat: .qq, cid: "65", name: "国风热歌榜", subtitle: "特色榜 · 国风古风"),
        ChartEntry(plat: .qq, cid: "36", name: "K 歌金曲榜", subtitle: "特色榜 · K 歌必点"),
        ChartEntry(plat: .qq, cid: "60", name: "抖音热歌榜", subtitle: "特色榜 · 短视频热歌"),
        ChartEntry(plat: .qq, cid: "63", name: "DJ 舞曲榜", subtitle: "特色榜 · 舞曲与 DJ"),
        ChartEntry(plat: .qq, cid: "28", name: "网络歌曲榜", subtitle: "特色榜 · 网络热播"),
        // 全球榜
        ChartEntry(plat: .qq, cid: "108", name: "美国公告牌榜", subtitle: "全球榜 · Billboard Hot 100"),
        ChartEntry(plat: .qq, cid: "107", name: "英国 UK 榜", subtitle: "全球榜 · UK Singles"),
        ChartEntry(plat: .qq, cid: "105", name: "日本公信榜", subtitle: "全球榜 · Oricon"),
        ChartEntry(plat: .qq, cid: "129", name: "韩国 Melon 榜", subtitle: "全球榜 · Melon 周榜"),
        // 其他平台
        ChartEntry(plat: .ne, cid: "3778678", name: "热歌榜", subtitle: "网易云"),
        ChartEntry(plat: .ne, cid: "3779629", name: "新歌榜", subtitle: "网易云"),
        ChartEntry(plat: .kw, cid: "93", name: "飙升榜", subtitle: "酷我"),
        ChartEntry(plat: .kg, cid: "8888", name: "TOP500", subtitle: "酷狗"),
        ChartEntry(plat: .kg, cid: "6666", name: "飙升榜", subtitle: "酷狗")
    ]
}
